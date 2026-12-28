# Shared S3 backend settings for envs/*: terraform init -backend-config=../../backend.hcl
# The bucket is created by bootstrap/ (terraform -chdir=bootstrap output state_bucket).
bucket = "airframe-services-tfstate-879601755640"
region = "eu-west-2"
