# -------------------------------------------------------------------------
# Terraform Settings and Google Cloud Provider Configuration
# -------------------------------------------------------------------------

terraform {
  required_version = ">= 1.10"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

# Google Cloud provider configured via Application Default Credentials (ADC)
# or Workload Identity Federation in CI/CD — no static credentials in HCL.
provider "google" {
  project = var.project_id
  region  = var.region

  default_labels = {
    project     = var.project_name
    environment = var.environment
    managed_by  = "terraform"
  }
}
