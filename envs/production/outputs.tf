output "load_balancer_dns_name" {
  description = "Create CNAME records for the three host names pointing here (at LCN, where tracktribe.co.uk's DNS is)."
  value       = module.alb.dns_name
}

output "dns_records" {
  description = "The DNS records to create."
  value = {
    for h in [var.admin_host, var.services_host, var.media_host] : h => "CNAME ${module.alb.dns_name}"
  }
}

output "urls" {
  value = {
    console  = "https://${var.admin_host}/"
    services = "https://${var.services_host}/healthz"
    media    = "https://${var.media_host}/t/tt/media/v1/"
  }
}

output "admin_password_command" {
  description = "Prints the first console admin's password (user admin)."
  value       = "aws secretsmanager get-secret-value --secret-id ${module.app.admin_password_secret_name} --query SecretString --output text"
}

output "log_group" {
  value = module.app.log_group_name
}

output "github_environment_variables" {
  description = "Variables for the app repo's production environment (Settings -> Environments -> production)."
  value = {
    AWS_ROLE_ARN   = module.deploy_role.role_arn
    AWS_REGION     = var.region
    ECR_REPOSITORY = module.ecr.repository_name
    ECS_CLUSTER    = module.app.cluster_name
    ECS_SERVICE    = module.app.service_name
    TASK_FAMILY    = module.app.task_family
    CONTAINER_NAME = module.app.container_name
    SITE_URL       = "https://${var.services_host}"
  }
}
