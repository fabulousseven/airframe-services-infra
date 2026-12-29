# airframe-services-infra

Terraform for the AWS hosting of [airframe-services](https://github.com/fabulousseven/airframe-services) (the Airframe
manifest server, consoles, mock Cognito, data API, calendar and media), in AWS account `879601755640`, `eu-west-2`.

```
bootstrap/                    one-off, local state: Terraform state bucket, GitHub OIDC provider, plan/apply roles
modules/network/              VPC, two public subnets (no NAT gateway)
modules/ecr/                  image repository (immutable sha-<commit> tags, scan on push, last 20 kept)
modules/alb/                  load balancer: HTTPS, host routing, admin IP allow list
modules/efs/                  the app's data folder (Phase 1), encrypted, backed up
modules/app/                  ECS cluster, service, task definition, roles, logs, first admin password secret
modules/github-deploy-role/   the role the app repo's deploy workflow assumes
envs/production/              the stack -> state key airframe-services/production.tfstate
backend.hcl                   state bucket + region for envs/*
.github/workflows/terraform.yml  plan on pull requests, apply on main
```

## What it builds (Phase 1)

```
admin.tracktribe.co.uk     ─┐  (only admin_allowed_cidrs; everyone else 403)
services.tracktribe.co.uk  ─┼─ CNAME → ALB :443 (*.tracktribe.co.uk certificate; :80 → :443)
media.tracktribe.co.uk     ─┘           │  services: /t/*, /manifests/*, /healthz, /readyz   media: /t/*/media/*
                                        ▼
                         ECS Fargate service "afservices": 1 task, 1 vCPU / 2 GB, port 8000
                                        │  DATA_ROOT=/data (seeded from the image on the first start)
                                        ▼
                         EFS (encrypted, daily backups)         logs: CloudWatch /ecs/afservices (30 days)
```

- One task. A deploy stops it and then starts the new one (about a minute of downtime), so two tasks never write
  the same files. Phase 2 moves the data to DynamoDB and S3, and Phase 3 adds blue/green
  (`AirframeServices-AWS-Deployment-Plan.md`).
- The tasks run in public subnets with a public IP, and only the load balancer can reach them. That avoids a NAT
  gateway's cost.
- Rough cost: load balancer about $20/month, the Fargate task about $36, EFS and logs a few dollars, Secrets Manager
  $0.40. That's roughly $60/month.

## Prerequisites

- Terraform 1.10 or later (S3 native state locking), and the AWS CLI signed in as an administrator:
  `aws sso login --profile airframe && export AWS_PROFILE=airframe`.
- The wildcard certificate for `*.tracktribe.co.uk`: the certificate, its private key and the CA chain, as PEM files.

## First-time setup

**1. Bootstrap** (once). This creates the state bucket, the GitHub OIDC provider and the two infra roles.

```bash
terraform -chdir=bootstrap init
terraform -chdir=bootstrap apply
terraform -chdir=bootstrap output
```

`backend.hcl` already names the bucket (`airframe-services-tfstate-879601755640`). Bootstrap state stays in
`bootstrap/terraform.tfstate`, which is git-ignored. Keep a copy somewhere safe.

**2. The certificate.** Import the wildcard certificate into ACM in `eu-west-2`. The key goes straight to ACM, never
into Terraform or git:

```bash
aws acm import-certificate --region eu-west-2 \
  --certificate fileb://tracktribe.co.uk.crt \
  --private-key fileb://tracktribe.co.uk.key \
  --certificate-chain fileb://tracktribe.co.uk.ca-bundle \
  --tags Key=Project,Value=airframe-services
aws acm list-certificates --region eu-west-2 --query "CertificateSummaryList[].[DomainName,Status]" --output table
```

Imported certificates don't renew. Re-import (`--certificate-arn <arn>`) before it expires. The alternative is a
free ACM certificate that renews itself: `aws acm request-certificate --domain-name '*.tracktribe.co.uk'
--validation-method DNS`, then add the CNAME it gives you at LCN.

**3. The admin allow list.** Put your fixed addresses in `envs/production/terraform.tfvars`
(`admin_allowed_cidrs`, as `x.x.x.x/32`). Find your address with `curl https://checkip.amazonaws.com` from that
network. Behind Zscaler that shows Zscaler's address, not yours. Empty means the admin host answers 403 to everyone.

**4. Apply the stack.**

```bash
cd envs/production
terraform init -backend-config=../../backend.hcl
terraform plan
terraform apply
terraform output
```

The ECS service starts with 0 tasks. The app's first deploy (step 7) starts it.

**5. DNS at LCN** (tracktribe.co.uk's DNS is there; Route 53 isn't used). Create three CNAME records pointing to
`terraform output -raw load_balancer_dns_name`:

| Name | Type | Value |
|---|---|---|
| `admin` | CNAME | `afservices-….eu-west-2.elb.amazonaws.com` |
| `services` | CNAME | (the same) |
| `media` | CNAME | (the same) |

**6. GitHub.**

The infra repo (`fabulousseven/airframe-services-infra`) needs a `production` environment (add yourself as a
required reviewer if you want to approve each apply) and these variables:

```bash
R=fabulousseven/airframe-services-infra
gh api -X PUT repos/$R/environments/production >/dev/null
gh variable set AWS_REGION        --repo $R --body eu-west-2
gh variable set AWS_PLAN_ROLE_ARN --repo $R --body "$(terraform -chdir=bootstrap output -json github_repository_variables | jq -r .AWS_PLAN_ROLE_ARN)"
gh variable set AWS_ROLE_ARN --env production --repo $R --body "$(terraform -chdir=bootstrap output -json github_environment_variables | jq -r .AWS_ROLE_ARN)"
```

The app repo (`fabulousseven/airframe-services`) needs a `production` environment with the stack's outputs:

```bash
R=fabulousseven/airframe-services
gh api -X PUT repos/$R/environments/production >/dev/null
cd envs/production
for k in AWS_ROLE_ARN AWS_REGION ECR_REPOSITORY ECS_CLUSTER ECS_SERVICE TASK_FAMILY CONTAINER_NAME SITE_URL; do
  gh variable set "$k" --env production --repo "$R" \
    --body "$(terraform output -json github_environment_variables | jq -r ".$k")"
done
```

**7. Deploy the app.** In the app repo, run **Actions → deploy → Run workflow** on `main`. After that, every
successful CI run on `main` deploys. The workflow builds the image, pushes `sha-<commit>`, registers a new task
definition revision with that image, sets the service to 1 task and waits until it's stable, then checks that
`https://services.tracktribe.co.uk/healthz` reports the commit.

The first start copies `tenants/` and `platform/` from the image to EFS. Later deploys keep the EFS data.

**8. Sign in to the console** at `https://admin.tracktribe.co.uk/` as `admin`, with the password from
`terraform output -raw admin_password_command | sh`. The password only applies on the first start (when EFS has no
admins yet). Change it in the console afterwards.

## Day to day

- **Infra changes:** open a pull request (the plan is posted as a comment), then merge to apply. Changes to the
  task's settings (environment, size) take effect at the next app deploy.
- **Logs:** `aws logs tail /ecs/afservices --follow`.
- **Restart without a deploy:** `aws ecs update-service --cluster afservices --service afservices --force-new-deployment`.
- **Stop it** (to save the Fargate cost): `aws ecs update-service --cluster afservices --service afservices --desired-count 0`.
  The next deploy sets it back to 1.
- **The data** lives on EFS (`/afservices` on the file system), with daily backups in AWS Backup. Deploys never
  overwrite it. To start again from the image's seed data, empty it. The EFS file system and the state bucket have
  `prevent_destroy`.

## Notes

- The deploy role trusts only `repo:fabulousseven/airframe-services:environment:production`. It can push to the one
  ECR repository, register task definitions, update the one service, and pass the task's two roles.
- The infra apply role trusts only the infra repo's `production` environment. The plan role (read only) trusts any job
  of the infra repo.
- Mock Cognito and the data API build their token issuer from the host name. Use `services.tracktribe.co.uk` for the
  app; a token issued through `admin.` names `admin.` as its issuer.
