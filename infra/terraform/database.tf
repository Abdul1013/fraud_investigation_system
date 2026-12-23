# ============================================================================
# FILE: infra/terraform/database.tf
# PURPOSE: Prepare encrypted PostgreSQL 16.15 with reviewed vector support and independent owner secrets.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: ADR-004, docs/week34-implementation-plan.md
# NOTES: Prepared only. Apply creates billable resources and requires account/domain confirmation and explicit approval.
# ============================================================================
resource "aws_db_subnet_group" "private" {
  name       = local.prefix
  subnet_ids = aws_subnet.database[*].id
}

resource "aws_db_parameter_group" "postgres" {
  name   = local.prefix
  family = "postgres16"
  parameter {
    name         = "rds.force_ssl"
    value        = "1"
    apply_method = "pending-reboot"
  }

}

resource "aws_db_instance" "postgres" {

  identifier                      = local.prefix
  engine                          = "postgres"
  engine_version                  = "16.15"
  instance_class                  = "db.t4g.medium"
  allocated_storage               = 20
  max_allocated_storage           = 100
  storage_type                    = "gp3"
  storage_encrypted               = true
  db_name                         = "postgres"
  username                        = "fraud_admin"
  manage_master_user_password     = true
  publicly_accessible             = false
  multi_az                        = false
  db_subnet_group_name            = aws_db_subnet_group.private.name
  vpc_security_group_ids          = [aws_security_group.database.id]
  parameter_group_name            = aws_db_parameter_group.postgres.name
  backup_retention_period         = 7
  deletion_protection             = true
  skip_final_snapshot             = false
  final_snapshot_identifier       = var.final_snapshot_identifier
  auto_minor_version_upgrade      = false
  copy_tags_to_snapshot           = true
  enabled_cloudwatch_logs_exports = ["postgresql", "upgrade"]

}

resource "aws_secretsmanager_secret" "owner" {
  for_each                = local.secret_names
  name                    = "${local.prefix}/${each.key}"
  recovery_window_in_days = 7
}
