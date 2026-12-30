# The role the app repo's deploy workflow assumes (GitHub OIDC): push images to the one repository, register task
# definitions of the app's family, update the one service. Only jobs in the repo's GitHub environment can assume it.

variable "name" {
  type = string
}

variable "github_repository" {
  description = "owner/name of the app repo"
  type        = string
}

variable "github_repository_ids" {
  description = "The repo's owner and repository IDs, for the immutable OIDC subject format (repo:<owner>@<owner id>/<repo>@<repo id>:...). Null: names only."
  type = object({
    owner_id      = number
    repository_id = number
  })
  default = null
}

variable "github_environment" {
  type = string
}

variable "ecr_repository_arn" {
  type = string
}

variable "cluster_name" {
  type = string
}

variable "service_name" {
  type = string
}

variable "pass_role_arns" {
  description = "The task's execution and task roles (a new task definition revision names them)."
  type        = list(string)
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  oidc_host = "token.actions.githubusercontent.com"
  account   = data.aws_caller_identity.current.account_id
  region    = data.aws_region.current.region
  owner     = split("/", var.github_repository)[0]
  repo      = split("/", var.github_repository)[1]
  # the OIDC subject in both formats: names only, and immutable (with the owner and repo IDs)
  subjects = concat(
    ["repo:${var.github_repository}:environment:${var.github_environment}"],
    var.github_repository_ids == null ? [] : ["repo:${local.owner}@${var.github_repository_ids.owner_id}/${local.repo}@${var.github_repository_ids.repository_id}:environment:${var.github_environment}"],
  )
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = ["arn:aws:iam::${local.account}:oidc-provider/${local.oidc_host}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = local.subjects
    }
  }
}

resource "aws_iam_role" "deploy" {
  name                 = var.name
  description          = "Deploys from ${var.github_repository} (environment ${var.github_environment})"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "deploy" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "EcrPush"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload", "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [var.ecr_repository_arn]
  }
  statement {
    sid       = "TaskDefinitions"
    actions   = ["ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition", "ecs:TagResource"]
    resources = ["*"] # these actions take no resource-level permissions for new revisions
  }
  statement {
    sid       = "Service"
    actions   = ["ecs:UpdateService", "ecs:DescribeServices"]
    resources = ["arn:aws:ecs:${local.region}:${local.account}:service/${var.cluster_name}/${var.service_name}"]
  }
  statement {
    sid       = "PassTaskRoles"
    actions   = ["iam:PassRole"]
    resources = var.pass_role_arns
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "deploy"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}

output "role_arn" {
  value = aws_iam_role.deploy.arn
}
