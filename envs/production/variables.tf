variable "region" {
  type    = string
  default = "eu-west-2"
}

variable "app_repository" {
  description = "The app's GitHub repository (owner/name): its production environment may deploy."
  type        = string
  default     = "fabulousseven/airframe-services"
}

variable "app_repository_ids" {
  description = "The app repo's owner and repository IDs, for GitHub's immutable OIDC subject format (gh api repos/<owner>/<repo>/actions/oidc/customization/sub)."
  type = object({
    owner_id      = number
    repository_id = number
  })
  default = {
    owner_id      = 20842162
    repository_id = 1506320617
  }
}

variable "certificate_domain" {
  description = "The domain of the ACM certificate the HTTPS listener uses."
  type        = string
  default     = "*.tracktribe.co.uk"
}

variable "admin_host" {
  type    = string
  default = "admin.tracktribe.co.uk"
}

variable "services_host" {
  type    = string
  default = "services.tracktribe.co.uk"
}

variable "media_host" {
  type    = string
  default = "media.tracktribe.co.uk"
}

variable "admin_allowed_cidrs" {
  description = "Addresses (CIDRs) allowed to open the admin consoles. Empty: nobody."
  type        = list(string)

  validation {
    condition     = alltrue([for c in var.admin_allowed_cidrs : can(cidrnetmask(c))])
    error_message = "Each entry must be an IPv4 CIDR such as 203.0.113.10/32."
  }
}

variable "task_cpu" {
  description = "Fargate CPU units (1024 = 1 vCPU)."
  type        = number
  default     = 1024
}

variable "task_memory" {
  description = "Fargate memory in MiB (sharp and the rules sandbox need about 2 GB)."
  type        = number
  default     = 2048
}

variable "app_environment" {
  description = "Extra environment variables for the container (DATA_ROOT and TRUST_PROXY are set by the module)."
  type        = map(string)
  default     = {}
}
