terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
  # Local state on purpose: this creates the state bucket. Keep bootstrap/terraform.tfstate somewhere safe (it is
  # git-ignored).
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "airframe-services"
      ManagedBy = "terraform"
      Stack     = "bootstrap"
    }
  }
}
