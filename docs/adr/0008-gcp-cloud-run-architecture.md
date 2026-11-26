# 0008. GCP Serverless Container Architecture with Cloud Run and Cloud SQL

Date: 2026-11-26  
Status: Accepted

## Context

**SuccessfulSuccess (Spry)** currently runs its primary cloud environment on AWS (managed via Terraform in `infra/`, as documented in [ADR 0007](0007-terraform.md)). The core backend is a containerized **Python 3.12 + FastAPI** application (`backend/app/main.py`) served by Uvicorn with a `/health` endpoint, **Alembic** schema migrations, and **SQLAlchemy 2 (`psycopg2`)** connected to **PostgreSQL 16** (`DATABASE_URL`).

For Lab 9 (multi-cloud portability to Google Cloud Platform), we need a clean, declarative GCP architecture in `gcp/` that delivers feature parity with the AWS container deployment while keeping the existing AWS infrastructure (`infra/`) untouched:

1. **Container-native portability without cloud adapters**: Unlike AWS Lambda containers (which require `awslambdaric` / Mangum or the Lambda Web Adapter), our FastAPI service is already a standard HTTP container that listens on a configurable `PORT` (`8080` in GCP).
2. **Managed relational storage**: The application relies on relational models, Alembic migrations, and `postgresql+psycopg2://` (`pool_pre_ping=True` in `backend/app/db.py`), requiring managed PostgreSQL 16.
3. **Low idle cost and minimal operational overhead**: As a student/coursework workload with bursty, low average traffic, running always-on Kubernetes nodes or a Serverless VPC Access Connector adds unnecessary fixed hourly costs.
4. **Secure, keyless credential handling**: Database credentials must never be hardcoded in Terraform HCL or container images, and the runtime container should authenticate to the database via IAM rather than open firewall rules.

## Decision

We target **Google Cloud Run (v2)** paired with **Cloud SQL for PostgreSQL 16**, provisioned declaratively with **Terraform (`>= 1.10`, `hashicorp/google ~> 6.0`)** in `gcp/`:

| Layer | Existing AWS Deployment | Equivalent GCP Architecture (`gcp/`) |
|---|---|---|
| **Backend Compute** | ECS Fargate / Lambda container | **Cloud Run v2** (`google_cloud_run_v2_service.backend`), port `8080`, `1 vCPU / 512 MiB`, `min=0 / max=3` |
| **Container Registry** | Amazon ECR (`successfulsuccess-backend`) | **Artifact Registry** (`google_artifact_registry_repository.app`, Docker format, 5-version retention) |
| **Relational Database** | PostgreSQL / RDS | **Cloud SQL for PostgreSQL 16** (`db-f1-micro`, zonal, 10 GB PD-SSD, daily backups) |
| **Secrets Management** | AWS Secrets Manager / HCP Sensitive Vars | **GCP Secret Manager** (`google_secret_manager_secret.database_url`) holding `DATABASE_URL` |
| **Runtime Identity** | IAM Task / Execution Role | Dedicated Service Account (`successfulsuccess-backend-sa`) with `roles/cloudsql.client` and per-secret `roles/secretmanager.secretAccessor` |
| **API Activation** | Implicit in AWS | Explicit `google_project_service` resources (`run`, `sqladmin`, `artifactregistry`, `secretmanager`, `iam`) |

Key architectural choices inside `gcp/`:

1. **Cloud SQL Auth Proxy via Unix Domain Socket**: Cloud Run mounts the Cloud SQL instance at `/cloudsql/<connection_name>` via the built-in `cloud_sql_instance` volume. `DATABASE_URL` is stored in Secret Manager as `postgresql://<user>:<password>@/<db>?host=/cloudsql/<connection_name>`, which `backend/app/db.py` automatically normalizes to `postgresql+psycopg2://`. All traffic between Cloud Run and Cloud SQL is mutually authenticated via IAM (`roles/cloudsql.client`) and encrypted (`ssl_mode = "ENCRYPTED_ONLY"`), without requiring a Serverless VPC Access Connector (~$15/month) or manual IP allowlists.
2. **Region Selection (`europe-central2`)**: All resources are co-located in Warsaw (`europe-central2`) for low latency to users in Ukraine and zero cross-region egress fees between Artifact Registry, Cloud Run, and Cloud SQL.
3. **Health Probes & Startup Boost**: Cloud Run monitors `GET /health` on port `8080` with `startup_cpu_boost = true` to accelerate Python/FastAPI initialization and `alembic upgrade head`.
4. **No Hardcoded Secrets or Credentials**: The database password is generated via `random_password` and written directly into Secret Manager; Terraform authenticates via Application Default Credentials (ADC) or Workload Identity Federation so `terraform init -backend=false` and `terraform validate` succeed without live GCP credentials.

## Alternatives Considered

### 1. Google Kubernetes Engine (GKE Standard / Autopilot)
- **Pros**: Full Kubernetes portability, fine-grained networking, sidecar flexibility, and multi-service orchestration.
- **Cons**: High operational complexity and fixed cluster management/control-plane/minimum-node overhead (~$70+/month even at idle), disproportionate for a single FastAPI backend service.

### 2. Compute Engine VM with Docker Compose
- **Pros**: Mirrors local `docker-compose.yml` directly; predictable flat pricing on `e2-micro`/`e2-small`.
- **Cons**: Requires manual OS patching, TLS certificate management, reverse proxy setup, manual database backups, and provides no automatic horizontal scaling or scale-to-zero.

### 3. Cloud Run Functions (2nd Gen) + Firestore
- **Pros**: Pure function-level serverless billing.
- **Cons**: Requires rewriting the SQLAlchemy/Alembic relational data layer for a NoSQL document store and splitting FastAPI routes into individual functions, breaking parity with the existing PostgreSQL backend.

## Trade-offs & Operational Considerations

- **Cold Starts**: Setting `min_instance_count = 0` eliminates idle compute billing, but the first request after an idle period incurs a cold start (~2–4 seconds for Python + FastAPI + Alembic migration check). `startup_cpu_boost = true` mitigates this; for latency-sensitive production workloads, setting `min_instance_count = 1` keeps one warm instance (~$10–$15/month) and Alembic migrations should be extracted into a dedicated **Cloud Run Job** executed during CI/CD before routing traffic.
- **Connection Pooling & Cloud SQL Limits**: Shared-core `db-f1-micro` supports a modest number of concurrent PostgreSQL connections (~25–100). Each Cloud Run instance runs SQLAlchemy's default connection pool (`pool_size=5`, `max_overflow=10`, `pool_pre_ping=True`). Capping `max_instance_count = 3` keeps worst-case concurrent connections well within instance limits. At higher scale, production deployments should upgrade the Cloud SQL tier and/or add PgBouncer / Cloud SQL Enterprise connection pooling.
- **Cost & Scaling Profile**:
  - **Cloud Run**: Scale-to-zero with `cpu_idle = true` keeps light dev/lab usage within GCP's Free Tier (2M requests, 180k vCPU-s, 360k GiB-s/month) and scales automatically under load.
  - **Cloud SQL (`db-f1-micro`, zonal, 10 GB PD-SSD)**: Primary fixed cost (~$9–$11/month), since Cloud SQL does not scale to zero; can be stopped manually outside lab sessions.
  - **Artifact Registry & Secret Manager**: Negligible (~$0.00–$0.20/month) with the 5-version cleanup policy and single secret.

## Consequences

- **Positive**:
  - Clean, modular multi-cloud Terraform configuration in `gcp/` (`providers.tf`, `variables.tf`, `main.tf`, `outputs.tf`) that validates offline without GCP credentials.
  - Zero vendor-specific runtime adapters needed in the FastAPI container—only standard HTTP on port `8080`.
  - Automated HTTPS ingress, IAM-authenticated encrypted database connectivity via Cloud SQL Auth Proxy, and least-privilege Secret Manager injection.
  - Existing AWS infrastructure in `infra/` remains completely unaffected.
- **Negative / Trade-offs**:
  - `db-f1-micro` with `availability_type = "ZONAL"` and `deletion_protection = false` is optimized for dev/lab cost efficiency; production requires `REGIONAL` HA, `deletion_protection = true`, and a larger dedicated-core tier.
  - Running `alembic upgrade head` inside container startup can race when multiple Cloud Run revisions start simultaneously; a pre-deploy Cloud Run Job is recommended before scaling `max_instance_count` further.
