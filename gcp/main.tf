# -------------------------------------------------------------------------
# GCP Architecture for SuccessfulSuccess (Spry)
# Equivalent to the AWS ECS/Lambda + ECR + PostgreSQL deployment:
#   - Required GCP APIs
#   - Artifact Registry (Docker image repository)
#   - Dedicated least-privilege Service Account for Cloud Run
#   - Cloud SQL for PostgreSQL 16 (instance, database, user)
#   - Secret Manager (DATABASE_URL with Cloud SQL Unix socket path)
#   - Cloud Run v2 backend service (port 8080, /health probes, scale-to-zero)
# -------------------------------------------------------------------------

locals {
  name_prefix = "${var.project_name}-${var.environment}"

  required_apis = toset([
    "run.googleapis.com",
    "sqladmin.googleapis.com",
    "artifactregistry.googleapis.com",
    "secretmanager.googleapis.com",
    "iam.googleapis.com",
  ])

  backend_image = var.backend_image != "" ? var.backend_image : (
    "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.app.repository_id}/${var.project_name}-backend:${var.image_tag}"
  )
}

# -------------------------------------------------------------------------
# 1. Enable Required Google Cloud APIs
# -------------------------------------------------------------------------

resource "google_project_service" "apis" {
  for_each = local.required_apis

  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

# -------------------------------------------------------------------------
# 2. Artifact Registry (GCP equivalent of Amazon ECR)
# -------------------------------------------------------------------------

resource "google_artifact_registry_repository" "app" {
  location      = var.region
  repository_id = local.name_prefix
  description   = "Docker images for ${var.project_name} (${var.environment})"
  format        = "DOCKER"

  cleanup_policies {
    id     = "keep-recent-versions"
    action = "KEEP"

    most_recent_versions {
      keep_count = 5
    }
  }

  depends_on = [google_project_service.apis]
}

# -------------------------------------------------------------------------
# 3. Runtime Service Account & IAM (Least-Privilege Identity)
# -------------------------------------------------------------------------

resource "google_service_account" "backend_run" {
  account_id   = "${var.project_name}-backend-sa"
  display_name = "Cloud Run runtime service account for ${var.project_name} backend"

  depends_on = [google_project_service.apis]
}

resource "google_project_iam_member" "backend_cloudsql_client" {
  project = var.project_id
  role    = "roles/cloudsql.client"
  member  = "serviceAccount:${google_service_account.backend_run.email}"
}

# -------------------------------------------------------------------------
# 4. Cloud SQL for PostgreSQL 16 (GCP equivalent of Amazon RDS)
# -------------------------------------------------------------------------

resource "random_password" "db_password" {
  length           = 24
  special          = true
  override_special = "-_."
}

resource "google_sql_database_instance" "postgres" {
  name                = "${local.name_prefix}-pg"
  region              = var.region
  database_version    = var.db_version
  deletion_protection = false

  settings {
    tier              = var.db_tier
    availability_type = "ZONAL"
    disk_type         = "PD_SSD"
    disk_size         = 10
    disk_autoresize   = true

    backup_configuration {
      enabled    = true
      start_time = "03:00"
    }

    ip_configuration {
      ipv4_enabled = true
      ssl_mode     = "ENCRYPTED_ONLY"
    }
  }

  depends_on = [google_project_service.apis]
}

resource "google_sql_database" "spry" {
  name     = var.db_name
  instance = google_sql_database_instance.postgres.name
}

resource "google_sql_user" "spry" {
  name     = var.db_user
  instance = google_sql_database_instance.postgres.name
  password = random_password.db_password.result
}

# -------------------------------------------------------------------------
# 5. Secret Manager (DATABASE_URL for SQLAlchemy + psycopg2 via Cloud SQL)
# -------------------------------------------------------------------------

resource "google_secret_manager_secret" "database_url" {
  secret_id = "${local.name_prefix}-database-url"

  replication {
    auto {}
  }

  depends_on = [google_project_service.apis]
}

resource "google_secret_manager_secret_version" "database_url" {
  secret = google_secret_manager_secret.database_url.id
  secret_data = format(
    "postgresql://%s:%s@/%s?host=/cloudsql/%s",
    var.db_user,
    random_password.db_password.result,
    var.db_name,
    google_sql_database_instance.postgres.connection_name,
  )
}

resource "google_secret_manager_secret_iam_member" "backend_secret_accessor" {
  secret_id = google_secret_manager_secret.database_url.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.backend_run.email}"
}

# -------------------------------------------------------------------------
# 6. Cloud Run v2 Service (FastAPI Backend Container on Port 8080)
# -------------------------------------------------------------------------

resource "google_cloud_run_v2_service" "backend" {
  name                = "${local.name_prefix}-backend"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = false

  template {
    service_account                  = google_service_account.backend_run.email
    max_instance_request_concurrency = 80
    timeout                          = "60s"

    scaling {
      min_instance_count = var.min_instance_count
      max_instance_count = var.max_instance_count
    }

    volumes {
      name = "cloudsql"
      cloud_sql_instance {
        instances = [google_sql_database_instance.postgres.connection_name]
      }
    }

    containers {
      image = local.backend_image

      ports {
        container_port = 8080
      }

      resources {
        limits = {
          cpu    = "1"
          memory = "512Mi"
        }
        cpu_idle          = true
        startup_cpu_boost = true
      }

      env {
        name = "DATABASE_URL"
        value_source {
          secret_key_ref {
            secret  = google_secret_manager_secret.database_url.secret_id
            version = "latest"
          }
        }
      }

      env {
        name  = "DB_HOST"
        value = "/cloudsql/${google_sql_database_instance.postgres.connection_name}"
      }

      env {
        name  = "DB_NAME"
        value = google_sql_database.spry.name
      }

      env {
        name  = "DB_USER"
        value = google_sql_user.spry.name
      }

      env {
        name  = "CORS_ALLOWED_ORIGINS"
        value = join(",", var.cors_allowed_origins)
      }

      env {
        name  = "PROJECT_NAME"
        value = var.project_name
      }

      env {
        name  = "LOG_LEVEL"
        value = "INFO"
      }

      volume_mounts {
        name       = "cloudsql"
        mount_path = "/cloudsql"
      }

      startup_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        initial_delay_seconds = 5
        timeout_seconds       = 3
        period_seconds        = 5
        failure_threshold     = 12
      }

      liveness_probe {
        http_get {
          path = "/health"
          port = 8080
        }
        timeout_seconds   = 3
        period_seconds    = 30
        failure_threshold = 3
      }
    }
  }

  depends_on = [
    google_project_service.apis,
    google_project_iam_member.backend_cloudsql_client,
    google_secret_manager_secret_version.database_url,
    google_secret_manager_secret_iam_member.backend_secret_accessor,
    google_sql_database.spry,
    google_sql_user.spry,
  ]
}

resource "google_cloud_run_v2_service_iam_member" "public_invoker" {
  count = var.allow_unauthenticated ? 1 : 0

  project  = google_cloud_run_v2_service.backend.project
  location = google_cloud_run_v2_service.backend.location
  name     = google_cloud_run_v2_service.backend.name
  role     = "roles/run.invoker"
  member   = "allUsers"
}
