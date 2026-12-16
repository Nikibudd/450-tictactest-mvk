# Gemeinsam für alle Umgebungen, per Symlink in infra/envs/<umgebung>/ eingebunden.
# Was eine Umgebung ausmacht, steht in deren main.tf (local.environment und der Aufruf des Moduls).
terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    awscc = {
      source  = "hashicorp/awscc"
      version = "~> 1.0"
    }
  }
}

# Eigenes Profil statt "default", damit nie versehentlich gegen ein anderes AWS-Konto gearbeitet wird.
provider "aws" {
  region  = var.region
  profile = var.aws_profile

  # an jeder Ressource des aws-Providers: welche Umgebung, welches Projekt
  default_tags {
    tags = {
      Project     = "tictactest"
      Environment = local.environment
    }
  }
}

provider "awscc" {
  region  = var.region
  profile = var.aws_profile
}
