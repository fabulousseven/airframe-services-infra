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

# GitHub repositories can send the OIDC subject in the immutable format, with the owner and repo IDs
# (repo:<owner>@<owner id>/<repo>@<repo id>:...) instead of only the names: see
#   gh api repos/<owner>/<repo>/actions/oidc/customization/sub   (sub_claim_prefix)
# The roles accept both. The IDs stay the same if the repo is renamed, and a new repo with the same name gets new IDs.
variable "infra_repository_ids" {
  description = "The infra repo's owner and repository IDs, for the immutable OIDC subject format."
  type = object({
    owner_id      = number
    repository_id = number
  })
  default = {
    owner_id      = 20842162
    repository_id = 1514911599
  }
}

variable "apply_environment" {
  description = "The GitHub environment of the infra repo whose jobs may apply (assume the apply role)."
  type        = string
  default     = "production"
}
