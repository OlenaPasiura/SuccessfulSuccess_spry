# -------------------------------------------------------------------------
# Input Variables for SuccessfulSuccess (Spry) GCP Infrastructure
# -------------------------------------------------------------------------

variable "project_id" {
  description = "Google Cloud project ID where resources will be provisioned."
  type        = string
  default     = "successfulsuccess-gcp-dev"
}

variable "project_name" {
  description = "Short lowercase prefix used to name GCP resources."
  type        = string
  default     = "successfulsuccess"
}

variable "environment" {
  description = "Deployment environment label (e.g., dev, staging, prod)."
  type        = string
  default     = "dev"
}

variable "region" {
  description = "GCP region for Cloud Run, Cloud SQL, and Artifact Registry."
  type        = string
  default     = "europe-central2"
}

variable "image_tag" {
  description = "Docker image tag for the FastAPI backend container in Artifact Registry."
  type        = string
  default     = "latest"
}

variable "backend_image" {
  description = "Optional full container image URI override. Defaults to the Artifact Registry image created by this module."
  type        = string
  default     = ""
}

variable "db_name" {
  description = "PostgreSQL database name for the Spry backend."
  type        = string
  default     = "spry"
}

variable "db_user" {
  description = "PostgreSQL application user name."
  type        = string
  default     = "spry"
}

variable "db_tier" {
  description = "Cloud SQL machine tier (db-f1-micro for low-cost dev/lab workloads)."
  type        = string
  default     = "db-f1-micro"
}

variable "db_version" {
  description = "Cloud SQL PostgreSQL engine version (matches postgres:16-alpine in docker-compose.yml)."
  type        = string
  default     = "POSTGRES_16"
}

variable "min_instance_count" {
  description = "Minimum number of warm Cloud Run instances (0 enables scale-to-zero)."
  type        = number
  default     = 0
}

variable "max_instance_count" {
  description = "Maximum number of Cloud Run instances to bound Cloud SQL connection count."
  type        = number
  default     = 3
}

variable "cors_allowed_origins" {
  description = "Allowed CORS origins passed to the FastAPI backend via CORS_ALLOWED_ORIGINS."
  type        = list(string)
  default = [
    "http://localhost:5173",
    "http://localhost:3000",
  ]
}

variable "allow_unauthenticated" {
  description = "Grant roles/run.invoker to allUsers so browsers can reach the API (JWT auth is enforced by the app)."
  type        = bool
  default     = true
}
