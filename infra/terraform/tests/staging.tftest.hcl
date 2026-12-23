# ============================================================================
# FILE: infra/terraform/tests/staging.tftest.hcl
# PURPOSE: Check prepared boundaries with a mock provider and no AWS calls.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: docs/week34-implementation-plan.md
# NOTES: Prepared only. Billable creation requires explicit account/domain/cost approval.
# ============================================================================
mock_provider "aws" {
  mock_resource "aws_lb_target_group" { defaults = { arn = "arn:aws:elasticloadbalancing:eu-west-1:123456789012:targetgroup/mock/1234567890123456" } }
  mock_resource "aws_lb_listener" { defaults = { arn = "arn:aws:elasticloadbalancing:eu-west-1:123456789012:listener/app/mock/1234567890123456/1234567890123456" } }
  mock_resource "aws_service_discovery_service" { defaults = { arn = "arn:aws:servicediscovery:eu-west-1:123456789012:service/srv-example" } }

  mock_resource "aws_db_instance" {
    defaults = {
      address            = "database.example.internal"
      master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:eu-west-1:123456789012:secret:managed-master-example", secret_status = "active", kms_key_id = "arn:aws:kms:eu-west-1:123456789012:key/example" }]
    }
  }
  mock_resource "aws_iam_role" { defaults = { arn = "arn:aws:iam::123456789012:role/mock-role" } }
  mock_resource "aws_ecs_cluster" { defaults = { arn = "arn:aws:ecs:eu-west-1:123456789012:cluster/fraud-staging" } }
  mock_resource "aws_ecs_service" { defaults = { id = "arn:aws:ecs:eu-west-1:123456789012:service/fraud-staging/mock" } }
  mock_resource "aws_lb" { defaults = { arn = "arn:aws:elasticloadbalancing:eu-west-1:123456789012:loadbalancer/app/fraud/123", dns_name = "load-balancer.example.test", zone_id = "ZEXAMPLE" } }
  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:eu-west-1:123456789012:certificate/example"
      domain_validation_options = [
        { domain_name = "api.staging.example.test", resource_record_name = "_validation.api.staging.example.test", resource_record_type = "CNAME", resource_record_value = "_example.acm-validations.aws" },
        { domain_name = "auth.staging.example.test", resource_record_name = "_validation.auth.staging.example.test", resource_record_type = "CNAME", resource_record_value = "_example.acm-validations.aws" }
      ]
    }
  }
}
variables {
  account_id                = "123456789012"
  domain                    = "staging.example.test"
  route53_zone_id           = "ZEXAMPLE"
  github_repository         = "example/fraud-learning"
  github_oidc_provider_arn  = "arn:aws:iam::123456789012:oidc-provider/token.actions.githubusercontent.com"
  final_snapshot_identifier = "fraud-staging-reviewed-final-example"
  images                    = { for name in ["app", "ollama", "keycloak", "temporal", "schema", "collector"] : name => "123456789012.dkr.ecr.eu-west-1.amazonaws.com/fraud-staging/${name}@sha256:${join("", [for n in range(64) : "a"])}" }
}
run "private_staging_contract" {
  command = apply
  assert {
    condition     = aws_db_instance.postgres.publicly_accessible == false && aws_db_instance.postgres.storage_encrypted && aws_db_instance.postgres.deletion_protection
    error_message = "Database must remain private, encrypted and protected from accidental deletion."
  }
  assert {
    condition     = alltrue([for service in aws_ecs_service.service : service.desired_count == 0 && !service.network_configuration[0].assign_public_ip])
    error_message = "Bootstrap services must not start before schema jobs or receive public IPs."
  }
  assert {
    condition     = alltrue(flatten([for task in aws_ecs_task_definition.service : [for container in jsondecode(task.container_definitions) : container.readonlyRootFilesystem && (container.name == "prepare-scratch" || container.user != "0:0")]]))
    error_message = "All service roots must be read-only; only the capability-free scratch initializer may use UID zero."
  }
  assert {
    condition     = alltrue([for container in jsondecode(aws_ecs_task_definition.service["worker"].container_definitions) : alltrue([for secret in try(container.secrets, []) : secret.name != "APPROVAL_SIGNING_KEY"])])
    error_message = "Workers and their sidecars must never receive approval credentials."
  }
  assert {
    condition     = aws_lb_listener.https.port == 443 && aws_lb_listener.https.protocol == "HTTPS"
    error_message = "Only TLS ingress is prepared."
  }
  assert {
    condition     = length(aws_ecs_task_definition.job) == 4 && aws_db_instance.postgres.engine_version == "16.15"
    error_message = "Separate owner bootstrap, application migration and Temporal schema jobs are required."
  }
  assert {
    condition     = jsondecode(aws_iam_role.release.assume_role_policy).Statement[0].Condition.StringEquals["token.actions.githubusercontent.com:sub"] == "repo:example/fraud-learning:environment:staging"
    error_message = "GitHub OIDC must bind the exact repository and protected environment."
  }
}
