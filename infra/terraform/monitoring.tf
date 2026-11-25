# ============================================================================
# FILE: infra/terraform/monitoring.tf
# PURPOSE: Prepare bounded CloudWatch alarms and a dashboard without pretending live evidence exists.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: docs/week34-implementation-plan.md
# NOTES: Prepared only. Billable creation requires explicit account/domain/cost approval.
# ============================================================================
resource "aws_cloudwatch_metric_alarm" "service_cpu" {
  for_each            = local.services
  alarm_name          = "${local.prefix}-${each.key}-sustained-cpu"
  namespace           = "AWS/ECS"
  metric_name         = "CPUUtilization"
  dimensions          = { ClusterName = aws_ecs_cluster.main.name, ServiceName = each.key }
  statistic           = "Average"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 85
  period              = 60
  evaluation_periods  = 5
  treat_missing_data  = "notBreaching"
  alarm_description   = "Staging saturation demonstration; configure an operator notification target after approval."
}
resource "aws_cloudwatch_metric_alarm" "api_errors" {
  alarm_name          = "${local.prefix}-target-errors"
  namespace           = "AWS/ApplicationELB"
  metric_name         = "HTTPCode_Target_5XX_Count"
  dimensions          = { LoadBalancer = aws_lb.https.arn_suffix }
  statistic           = "Sum"
  comparison_operator = "GreaterThanThreshold"
  threshold           = 5
  period              = 60
  evaluation_periods  = 3
  treat_missing_data  = "notBreaching"
}
resource "aws_cloudwatch_metric_alarm" "database_storage" {
  alarm_name          = "${local.prefix}-database-storage"
  namespace           = "AWS/RDS"
  metric_name         = "FreeStorageSpace"
  dimensions          = { DBInstanceIdentifier = aws_db_instance.postgres.identifier }
  statistic           = "Minimum"
  comparison_operator = "LessThanThreshold"
  threshold           = 5368709120
  period              = 60
  evaluation_periods  = 5
  treat_missing_data  = "missing"
}
resource "aws_cloudwatch_dashboard" "staging" {
  dashboard_name = local.prefix
  dashboard_body = jsonencode({ widgets = [
    { type = "metric", width = 12, height = 6, properties = { region = var.region, title = "API and worker CPU", metrics = [["AWS/ECS", "CPUUtilization", "ClusterName", local.prefix, "ServiceName", "api"], ["AWS/ECS", "CPUUtilization", "ClusterName", local.prefix, "ServiceName", "worker"]], period = 60 } },
    { type = "metric", width = 12, height = 6, properties = { region = var.region, title = "Private database free storage", metrics = [["AWS/RDS", "FreeStorageSpace", "DBInstanceIdentifier", local.prefix]], period = 60 } }
  ] })
}
