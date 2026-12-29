# The public load balancer: HTTP redirects to HTTPS; HTTPS routes by host name to the one app target group.
#
#   admin.<domain>     the consoles (/, *.html, /admin/*) and everything else - only from admin_allowed_cidrs, else 403
#   services.<domain>  the app's API only: /t/* (Cognito, data API, feeds, pages, media, calendar), /manifests/*
#                      (the version check), /healthz and /readyz - open to everyone
#   media.<domain>     /t/*/media/* only - open to everyone
#   anything else      404
#
# The consoles' own login (the app's admin sign-in) still applies behind the allow list.

variable "name" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "certificate_arn" {
  description = "ACM certificate (in this region) covering the three host names, e.g. *.tracktribe.co.uk."
  type        = string
}

variable "admin_host" {
  type = string
}

variable "services_host" {
  type = string
}

variable "media_host" {
  type = string
}

variable "admin_allowed_cidrs" {
  description = "Source addresses allowed to reach the admin host (CIDRs). Empty: the admin host answers 403 to everyone."
  type        = list(string)
}

variable "app_port" {
  type    = number
  default = 8000
}

variable "health_check_path" {
  type    = string
  default = "/readyz"
}

resource "aws_security_group" "alb" {
  name        = "${var.name}-alb"
  description = "HTTP and HTTPS from the internet"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP (redirected to HTTPS)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "to the tasks"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_lb" "this" {
  name                       = var.name
  load_balancer_type         = "application"
  internal                   = false
  security_groups            = [aws_security_group.alb.id]
  subnets                    = var.subnet_ids
  idle_timeout               = 300 # the traffic console's server-sent events stream, video ranges
  drop_invalid_header_fields = true
}

resource "aws_lb_target_group" "app" {
  name                 = "${var.name}-app"
  port                 = var.app_port
  protocol             = "HTTP"
  target_type          = "ip"
  vpc_id               = var.vpc_id
  deregistration_delay = 30

  health_check {
    path                = var.health_check_path
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = var.certificate_arn

  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Not found"
      status_code  = "404"
    }
  }
}

# A rule matches at most 5 values in all: the host name plus up to 4 source addresses, so the allow list is split
locals {
  admin_cidr_chunks = chunklist(var.admin_allowed_cidrs, 4)
}

resource "aws_lb_listener_rule" "admin_allowed" {
  count        = length(local.admin_cidr_chunks)
  listener_arn = aws_lb_listener.https.arn
  priority     = 10 + count.index

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }

  condition {
    host_header {
      values = [var.admin_host]
    }
  }

  condition {
    source_ip {
      values = local.admin_cidr_chunks[count.index]
    }
  }
}

resource "aws_lb_listener_rule" "admin_denied" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 90

  action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Forbidden"
      status_code  = "403"
    }
  }

  condition {
    host_header {
      values = [var.admin_host]
    }
  }
}

resource "aws_lb_listener_rule" "services" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }

  condition {
    host_header {
      values = [var.services_host]
    }
  }

  condition {
    path_pattern {
      values = ["/t/*", "/manifests/*", "/healthz", "/readyz"]
    }
  }
}

resource "aws_lb_listener_rule" "media" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 110

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }

  condition {
    host_header {
      values = [var.media_host]
    }
  }

  condition {
    path_pattern {
      values = ["/t/*/media/*"]
    }
  }
}

output "dns_name" {
  description = "Point the three host names at this (CNAME)."
  value       = aws_lb.this.dns_name
}

output "zone_id" {
  value = aws_lb.this.zone_id
}

output "arn_suffix" {
  value = aws_lb.this.arn_suffix
}

output "target_group_arn" {
  value = aws_lb_target_group.app.arn
}

output "target_group_arn_suffix" {
  value = aws_lb_target_group.app.arn_suffix
}

output "security_group_id" {
  value = aws_security_group.alb.id
}
