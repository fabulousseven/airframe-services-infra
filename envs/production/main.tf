terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # bucket and region come from ../../backend.hcl:
  #   terraform init -backend-config=../../backend.hcl
  backend "s3" {
    key          = "airframe-services/production.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "airframe-services"
      Environment = "production"
      ManagedBy   = "terraform"
    }
  }
}

locals {
  name = "afservices"
}

# The wildcard certificate, imported into ACM in this region by hand (README: "The certificate"). The private key never
# goes through Terraform, so it is not in the state.
data "aws_acm_certificate" "wildcard" {
  domain      = var.certificate_domain
  statuses    = ["ISSUED"]
  most_recent = true
}

module "network" {
  source = "../../modules/network"
  name   = local.name
}

module "ecr" {
  source = "../../modules/ecr"
  name   = "airframe-services"
}

module "alb" {
  source = "../../modules/alb"

  name                = local.name
  vpc_id              = module.network.vpc_id
  subnet_ids          = module.network.public_subnet_ids
  certificate_arn     = data.aws_acm_certificate.wildcard.arn
  admin_host          = var.admin_host
  services_host       = var.services_host
  media_host          = var.media_host
  admin_allowed_cidrs = var.admin_allowed_cidrs
}

module "efs" {
  source = "../../modules/efs"

  name                     = local.name
  vpc_id                   = module.network.vpc_id
  subnet_ids               = module.network.public_subnet_ids
  client_security_group_id = module.app.task_security_group_id
}

module "app" {
  source = "../../modules/app"

  name                  = local.name
  region                = var.region
  vpc_id                = module.network.vpc_id
  subnet_ids            = module.network.public_subnet_ids
  alb_security_group_id = module.alb.security_group_id
  target_group_arn      = module.alb.target_group_arn
  repository_url        = module.ecr.repository_url
  efs_file_system_id    = module.efs.file_system_id
  efs_file_system_arn   = module.efs.file_system_arn
  efs_access_point_id   = module.efs.access_point_id
  efs_access_point_arn  = module.efs.access_point_arn
  cpu                   = var.task_cpu
  memory                = var.task_memory
  environment           = var.app_environment

  # the service can only attach to the target group once a listener rule uses it
  depends_on = [module.alb]
}

module "deploy_role" {
  source = "../../modules/github-deploy-role"

  name                  = "airframe-services-deploy"
  github_repository     = var.app_repository
  github_repository_ids = var.app_repository_ids
  github_environment    = "production"
  ecr_repository_arn    = module.ecr.repository_arn
  cluster_name          = module.app.cluster_name
  service_name          = module.app.service_name
  pass_role_arns        = [module.app.execution_role_arn, module.app.task_role_arn]
}
