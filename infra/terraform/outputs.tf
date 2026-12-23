# ============================================================================
# FILE: infra/terraform/outputs.tf
# PURPOSE: Expose non-secret deployment coordinates and explicit pending rollout status.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: docs/week34-implementation-plan.md
# NOTES: Prepared only. Billable creation requires explicit account/domain/cost approval.
# ============================================================================
output "status" { value = "Prepared only: cloud rollout and live URL pending approval" }
output "proposed_api_url" { value = "https://${local.api_host}" }
output "proposed_identity_url" { value = "https://${local.identity_host}" }
output "cluster" { value = aws_ecs_cluster.main.name }
output "release_role_arn" { value = aws_iam_role.release.arn }
output "repositories" { value = { for name, repository in aws_ecr_repository.images : name => repository.repository_url } }
output "schema_jobs" { value = { for name, task in aws_ecs_task_definition.job : name => task.arn } }
output "application_subnets" { value = aws_subnet.application[*].id }
output "job_security_group" { value = aws_security_group.service["worker"].id }
output "database_host" { value = aws_db_instance.postgres.address }
