# ============================================================================
# FILE: infra/terraform/variables.tf
# PURPOSE: Require explicit deployment identity, DNS, immutable images and release configuration.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: ADR-004, docs/week34-implementation-plan.md
# NOTES: Prepared only. Apply creates billable resources and requires account/domain confirmation and explicit approval.
# ============================================================================
variable "region" {
  type    = string
  default = "eu-west-1"
}

variable "account_id" {

  type = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Confirm the twelve-digit target AWS account."
  }


}

variable "domain" {

  type = string
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]+\\.[a-z]{2,}$", var.domain))
    error_message = "Provide a confirmed DNS domain under the supplied hosted zone."
  }


}

variable "route53_zone_id" {
  type = string
}

variable "github_repository" {

  type = string
  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Use the exact GitHub owner/repository."
  }


}

variable "github_oidc_provider_arn" {
  type = string
}

variable "images" {

  type = map(string)
  validation {

    condition     = length(setsubtract(toset(["app", "ollama", "keycloak", "temporal", "schema", "collector"]), toset(keys(var.images)))) == 0 && alltrue([for image in values(var.images) : can(regex("^[0-9]{12}\\.dkr\\.ecr\\.[a-z0-9-]+\\.amazonaws\\.com/[^@]+@sha256:[0-9a-f]{64}$", image))])
    error_message = "Supply all six reviewed private ECR images by SHA-256 digest, never mutable tags."

  }


}

variable "desired_count" {

  type    = number
  default = 0
  validation {
    condition     = contains([0, 1], var.desired_count)
    error_message = "Bootstrap with zero tasks, then enable services after schema jobs pass."
  }


}

variable "release_file" {

  type    = string
  default = "classpath:releases/release-a.json"
  validation {
    condition     = contains(["classpath:releases/release-a.json", "classpath:releases/release-b.json"], var.release_file)
    error_message = "Only a reviewed packaged release may be selected."
  }


}

variable "final_snapshot_identifier" {
  type = string
}

locals {

  prefix        = "fraud-staging"
  zones         = ["${var.region}a", "${var.region}b"]
  api_host      = "api.${var.domain}"
  identity_host = "auth.${var.domain}"
  database_url  = "jdbc:postgresql://${aws_db_instance.postgres.address}:5432/fraud?sslmode=verify-full&sslrootcert=/app/aws-rds.pem"
  secret_names  = toset(["migrator-password", "runtime-password", "temporal-password", "keycloak-db-password", "approval-key", "keycloak-admin-user", "keycloak-admin-password", "identity-initial-password"])
  services = {
    api = {
      cpu = 2048, memory = 8192
    },
    worker = {
      cpu = 2048, memory = 8192
    },
    temporal = {
      cpu = 1024, memory = 2048
    },
    keycloak = {
      cpu = 1024, memory = 2048
    }

  }

  jobs = toset(["bootstrap", "migrate", "schema", "identity-admin"])

}
