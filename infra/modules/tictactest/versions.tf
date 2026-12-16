# Das Modul beschreibt eine ganze Umgebung. Die Provider (Profil, Region, Standard-Tags) konfiguriert das
# Root-Modul der Umgebung in infra/envs/<umgebung>/.
terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    # nur für S3-Buckets, siehe frontend.tf
    awscc = {
      source  = "hashicorp/awscc"
      version = "~> 1.0"
    }
  }
}

locals {
  # Präfix für Namen und Tag "Name", z. B. tictactest-staging
  name = "tictactest-${var.environment}"
  # Tags für die awscc-Buckets; der aws-Provider setzt sie über default_tags selbst
  awscc_tags = [
    { key = "Project", value = "tictactest" },
    { key = "Environment", value = var.environment },
    { key = "Name", value = local.name },
  ]
  ssh_enabled = var.ssh_allowed_cidr != null
}
