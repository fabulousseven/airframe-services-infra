output "state_bucket" {
  description = "Put this in backend.hcl as the bucket value."
  value       = aws_s3_bucket.state.bucket
}

output "region" {
  description = "Put this in backend.hcl as the region value."
  value       = var.region
}

output "github_oidc_provider_arn" {
  value = local.oidc_provider
}

output "github_repository_variables" {
  description = "Variables for the infra repo (Settings -> Secrets and variables -> Actions -> Variables)."
  value = {
    AWS_REGION        = var.region
    AWS_PLAN_ROLE_ARN = aws_iam_role.plan.arn
  }
}

output "github_environment_variables" {
  description = "Variables for the infra repo's production environment."
  value = {
    AWS_ROLE_ARN = aws_iam_role.apply.arn
  }
}
