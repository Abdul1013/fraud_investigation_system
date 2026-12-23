# ============================================================================
# FILE: infra/terraform/versions.tf
# PURPOSE: Pin Terraform and AWS provider inputs and external remote state.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: ADR-004, docs/week34-implementation-plan.md
# NOTES: Prepared only. Apply creates billable resources and requires account/domain confirmation and explicit approval.
# ============================================================================
terraform {

  required_version = "= 1.14.9"
  required_providers {
    aws = {
      source = "hashicorp/aws", version = "= 6.62.0"
    }

  }

  backend "s3" {

  }


}

provider "aws" {

  region              = var.region
  allowed_account_ids = [var.account_id]
  default_tags {
    tags = {
      Project = "fraud-staging", ManagedBy = "terraform", Environment = "staging"
    }

  }


}
