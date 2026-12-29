# The app: an ECS Fargate cluster and service running the AirframeServices container, its task definition, roles,
# logs and the first console admin's password.
#
# Phase 1 deploys stop the old task before starting the new one (min 0% / max 100%), so two tasks never write the
# same EFS files at once. That means about a minute of downtime per deploy.
#
# Terraform owns the service and the task definition's settings (size, environment, secrets, EFS). The app repo's
# deploy workflow owns the image: it copies the latest task definition revision, swaps in the new image and
# updates the service. Terraform ignores the service's task definition and desired count so the two never fight.
# A change made here (an environment variable, the size) takes effect at the next app deploy.
#
# The service starts with 0 tasks: the first app deploy sets 1, once there is an image to run.

variable "name" {
  type = string
}

variable "region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "alb_security_group_id" {
  type = string
}

variable "target_group_arn" {
  type = string
}

variable "repository_url" {
  type = string
}

variable "efs_file_system_id" {
  type = string
}

variable "efs_file_system_arn" {
  type = string
}

variable "efs_access_point_id" {
  type = string
}

variable "efs_access_point_arn" {
  type = string
}

variable "cpu" {
  type    = number
  default = 1024
}

variable "memory" {
  type    = number
  default = 2048
}

variable "app_port" {
  type    = number
  default = 8000
}

variable "environment" {
  description = "Extra environment variables for the container."
  type        = map(string)
  default     = {}
}

variable "log_retention_days" {
  type    = number
  default = 30
}

locals {
  container_name = "app"
  data_root      = "/data"
  environment = merge({
    DATA_ROOT   = local.data_root
    TRUST_PROXY = "1"
  }, var.environment)
}

# ---------------------------------------------------------------------------
# Logs and the first admin's password
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${var.name}"
  retention_in_days = var.log_retention_days
}

resource "random_password" "admin" {
  length  = 24
  special = false
}

# AF_ADMIN_PASSWORD: the password of the first global admin ("admin"), used only when the data folder has no admins
# yet (the first start). Read it with:
#   aws secretsmanager get-secret-value --secret-id <name>-admin-password --query SecretString --output text
resource "aws_secretsmanager_secret" "admin_password" {
  name                    = "${var.name}-admin-password"
  description             = "AirframeServices: the first console admin's password (AF_ADMIN_PASSWORD)"
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "admin_password" {
  secret_id     = aws_secretsmanager_secret.admin_password.id
  secret_string = random_password.admin.result
}

# ---------------------------------------------------------------------------
# Roles: execution (pull the image, write logs, read the secret) and task (the app itself: mount EFS)
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "ecs_tasks_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "execution" {
  name               = "${var.name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "execution_secrets" {
  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.admin_password.arn]
  }
}

resource "aws_iam_role_policy" "execution_secrets" {
  name   = "read-secrets"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution_secrets.json
}

resource "aws_iam_role" "task" {
  name               = "${var.name}-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_trust.json
}

data "aws_iam_policy_document" "task_efs" {
  statement {
    actions   = ["elasticfilesystem:ClientMount", "elasticfilesystem:ClientWrite"]
    resources = [var.efs_file_system_arn]
    condition {
      test     = "StringEquals"
      variable = "elasticfilesystem:AccessPointArn"
      values   = [var.efs_access_point_arn]
    }
  }
}

resource "aws_iam_role_policy" "task_efs" {
  name   = "efs-data"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task_efs.json
}

# ---------------------------------------------------------------------------
# Task definition (the image is replaced by the app's deploy workflow)
# ---------------------------------------------------------------------------
resource "aws_ecs_task_definition" "app" {
  family                   = var.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.cpu
  memory                   = var.memory
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64" # GitHub's ubuntu-latest runners build amd64 images
  }

  volume {
    name = "data"
    efs_volume_configuration {
      file_system_id     = var.efs_file_system_id
      transit_encryption = "ENABLED"
      authorization_config {
        access_point_id = var.efs_access_point_id
        iam             = "ENABLED"
      }
    }
  }

  container_definitions = jsonencode([{
    name      = local.container_name
    image     = "${var.repository_url}:bootstrap" # never run: the first deploy brings the real image
    essential = true
    portMappings = [{
      containerPort = var.app_port
      protocol      = "tcp"
    }]
    environment = [for k, v in local.environment : { name = k, value = v }]
    secrets = [{
      name      = "AF_ADMIN_PASSWORD"
      valueFrom = aws_secretsmanager_secret.admin_password.arn
    }]
    mountPoints = [{
      sourceVolume  = "data"
      containerPath = local.data_root
      readOnly      = false
    }]
    healthCheck = {
      command     = ["CMD-SHELL", "node -e \"fetch('http://127.0.0.1:${var.app_port}/healthz').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))\""]
      interval    = 30
      timeout     = 5
      retries     = 3
      startPeriod = 30
    }
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        awslogs-group         = aws_cloudwatch_log_group.app.name
        awslogs-region        = var.region
        awslogs-stream-prefix = "app"
      }
    }
    stopTimeout = 30
  }])
}

# ---------------------------------------------------------------------------
# Cluster and service
# ---------------------------------------------------------------------------
resource "aws_ecs_cluster" "this" {
  name = var.name

  setting {
    name  = "containerInsights"
    value = "disabled"
  }
}

resource "aws_security_group" "task" {
  name        = "${var.name}-task"
  description = "The app tasks: the port from the load balancer only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "the app port from the load balancer"
    from_port       = var.app_port
    to_port         = var.app_port
    protocol        = "tcp"
    security_groups = [var.alb_security_group_id]
  }

  egress {
    description = "ECR, Secrets Manager, CloudWatch, EFS and the organiser feeds"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_ecs_service" "app" {
  name                               = var.name
  cluster                            = aws_ecs_cluster.this.id
  task_definition                    = aws_ecs_task_definition.app.arn
  desired_count                      = 0
  launch_type                        = "FARGATE"
  platform_version                   = "LATEST"
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100
  health_check_grace_period_seconds  = 60
  enable_execute_command             = false

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  load_balancer {
    target_group_arn = var.target_group_arn
    container_name   = local.container_name
    container_port   = var.app_port
  }

  network_configuration {
    subnets          = var.subnet_ids
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = true # no NAT gateway: see modules/network
  }

  lifecycle {
    ignore_changes = [task_definition, desired_count]
  }
}

output "cluster_name" {
  value = aws_ecs_cluster.this.name
}

output "service_name" {
  value = aws_ecs_service.app.name
}

output "task_family" {
  value = aws_ecs_task_definition.app.family
}

output "container_name" {
  value = local.container_name
}

output "execution_role_arn" {
  value = aws_iam_role.execution.arn
}

output "task_role_arn" {
  value = aws_iam_role.task.arn
}

output "task_security_group_id" {
  value = aws_security_group.task.id
}

output "log_group_name" {
  value = aws_cloudwatch_log_group.app.name
}

output "admin_password_secret_name" {
  value = aws_secretsmanager_secret.admin_password.name
}
