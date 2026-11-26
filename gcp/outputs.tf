# -------------------------------------------------------------------------
# Outputs for SuccessfulSuccess (Spry) GCP Deployment
# -------------------------------------------------------------------------

output "cloud_run_service_url" {
  description = "Public HTTPS URL of the Cloud Run backend service."
  value       = google_cloud_run_v2_service.backend.uri
}

output "cloud_run_service_name" {
  description = "Name of the Cloud Run v2 service."
  value       = google_cloud_run_v2_service.backend.name
}

output "cloud_sql_instance_name" {
  description = "Name of the Cloud SQL PostgreSQL instance."
  value       = google_sql_database_instance.postgres.name
}

output "cloud_sql_connection_name" {
  description = "Cloud SQL connection name (project:region:instance) mounted under /cloudsql/."
  value       = google_sql_database_instance.postgres.connection_name
}

output "artifact_registry_repository_url" {
  description = "Docker repository path in Artifact Registry for pushing backend images."
  value       = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.app.repository_id}"
}

output "backend_service_account_email" {
  description = "Least-privilege IAM service account attached to the Cloud Run service."
  value       = google_service_account.backend_run.email
}

output "database_url_secret_id" {
  description = "Secret Manager secret ID storing the backend DATABASE_URL."
  value       = google_secret_manager_secret.database_url.secret_id
}
