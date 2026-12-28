variable "region" {
  description = "AWS region for the state bucket (and the stack)."
  type        = string
  default     = "eu-west-2"
}

variable "create_github_oidc_provider" {
  description = "Create the GitHub Actions OIDC provider. Set false if the account already has one (only one is allowed per account)."
  type        = bool
  default     = true
}

variable "infra_repository" {
  description = "The GitHub repository whose workflows run Terraform (owner/name)."
  type        = string
  default     = "fabulousseven/airframe-services-infra"
}

variable "apply_environment" {
  description = "The GitHub environment of the infra repo whose jobs may apply (assume the apply role)."
  type        = string
  default     = "production"
}
