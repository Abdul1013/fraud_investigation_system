# ============================================================================
# FILE: infra/terraform/ecs.tf
# PURPOSE: Define private API, worker, identity and durable workflow roles with separate one-off schema jobs.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: docs/week34-implementation-plan.md
# NOTES: Prepared only. Billable creation requires explicit account/domain/cost approval.
# ============================================================================
resource "aws_ecs_cluster" "main" {
  name = local.prefix
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}
resource "aws_service_discovery_private_dns_namespace" "main" {
  name = "fraud.internal"
  vpc  = aws_vpc.main.id
}
resource "aws_service_discovery_service" "temporal" {
  name = "temporal"
  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.main.id
    routing_policy = "MULTIVALUE"
    dns_records {
      ttl  = 10
      type = "A"
    }
  }
  health_check_custom_config {}
}
locals {
  logs = { for name, group in aws_cloudwatch_log_group.service : name => {
    logDriver = "awslogs"
    options   = { "awslogs-group" = group.name, "awslogs-region" = var.region, "awslogs-stream-prefix" = "service" }
  } }
  scratch_names = ["application-tmp", "model-tmp", "identity-data", "telemetry-tmp"]
  scratch_init = {
    name            = "prepare-scratch", image = var.images["app"], essential = false, user = "0:0", readonlyRootFilesystem = true
    entryPoint      = ["/bin/sh", "-ec"]
    command         = ["chmod 1777 /scratch-application-tmp /scratch-model-tmp /scratch-identity-data /scratch-telemetry-tmp"]
    mountPoints     = [for name in local.scratch_names : { sourceVolume = name, containerPath = "/scratch-${name}", readOnly = false }]
    linuxParameters = { capabilities = { drop = ["ALL"] } }
  }
  prepared = [{ containerName = "prepare-scratch", condition = "SUCCESS" }]
  app_environment = [
    { name = "FRAUD_PROFILES", value = "staging,observability" },
    { name = "OBSERVABILITY_RELEASE", value = "week34-staging" },
    { name = "LOCAL_COMPUTE_USD_PER_HOUR", value = "0.09324" },
    { name = "POSTGRES_URL", value = local.database_url },
    { name = "POSTGRES_USER", value = "fraud_runtime" },
    { name = "OIDC_ISSUER", value = "https://${local.identity_host}/realms/fraud" },
    { name = "INVESTIGATION_TEMPORAL_ADDRESS", value = "temporal.fraud.internal:7233" },
    { name = "AI_RELEASE_FILE", value = var.release_file },
    { name = "INGESTION_REPORTS_DIRECTORY", value = "/tmp/reports" },
    { name = "OTEL_EXPORTER_OTLP_ENDPOINT", value = "http://127.0.0.1:4318" }
  ]
  app_secrets = [
    { name = "POSTGRES_PASSWORD", valueFrom = aws_secretsmanager_secret.owner["runtime-password"].arn },
    { name = "APPROVAL_SIGNING_KEY", valueFrom = aws_secretsmanager_secret.owner["approval-key"].arn }
  ]
  collector = {
    name             = "telemetry", image = var.images["collector"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
    dependsOn        = local.prepared
    environment      = [{ name = "AWS_REGION", value = var.region }, { name = "HOME", value = "/tmp" }]
    mountPoints      = [{ sourceVolume = "telemetry-tmp", containerPath = "/tmp", readOnly = false }]
    logConfiguration = local.logs["telemetry"]
    linuxParameters  = { capabilities = { drop = ["ALL"] } }
  }
  model = {
    name      = "ollama", image = var.images["ollama"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
    dependsOn = local.prepared
    environment = [
      { name = "OLLAMA_HOST", value = "127.0.0.1:11434" },
      { name = "OLLAMA_NO_CLOUD", value = "true" },
      { name = "OLLAMA_NOPRUNE", value = "true" }, { name = "OLLAMA_NOHISTORY", value = "true" }, { name = "OLLAMA_MODELS", value = "/models" },
      { name = "HOME", value = "/tmp" }, { name = "OLLAMA_MAX_QUEUE", value = "4" },
      { name = "OLLAMA_NUM_PARALLEL", value = "1" }, { name = "OLLAMA_MAX_LOADED_MODELS", value = "2" }
    ]
    mountPoints      = [{ sourceVolume = "model-tmp", containerPath = "/tmp", readOnly = false }]
    logConfiguration = local.logs["worker"]
    linuxParameters  = { capabilities = { drop = ["ALL"] } }
    healthCheck      = { command = ["CMD", "/bin/ollama", "list"], interval = 15, timeout = 5, retries = 3, startPeriod = 60 }
  }
  application_containers = { for role in ["api", "worker"] : role => concat([
    local.scratch_init,
    merge(local.model, { logConfiguration = local.logs[role] }),
    local.collector,
    {
      name             = role, image = var.images["app"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
      environment      = concat(local.app_environment, [{ name = "FRAUD_ROLE", value = role }])
      secrets          = role == "api" ? local.app_secrets : [local.app_secrets[0]]
      dependsOn        = concat(local.prepared, [{ containerName = "ollama", condition = "HEALTHY" }, { containerName = "telemetry", condition = "START" }])
      mountPoints      = [{ sourceVolume = "application-tmp", containerPath = "/tmp", readOnly = false }]
      portMappings     = role == "api" ? [{ containerPort = 8080, protocol = "tcp" }] : []
      logConfiguration = local.logs[role]
      linuxParameters  = { capabilities = { drop = ["ALL"] } }
      healthCheck      = { command = ["CMD", "java", "-cp", "/app", "HealthProbe"], interval = 15, timeout = 5, retries = 3, startPeriod = 120 }
      stopTimeout      = 60
    }
  ]) }
  infrastructure_containers = {
    temporal = [local.scratch_init, {
      name      = "temporal", image = var.images["temporal"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
      dependsOn = local.prepared
      environment = [
        { name = "DB", value = "postgres12" }, { name = "DB_PORT", value = "5432" },
        { name = "POSTGRES_SEEDS", value = aws_db_instance.postgres.address }, { name = "POSTGRES_USER", value = "temporal_owner" },
        { name = "DBNAME", value = "temporal" }, { name = "VISIBILITY_DBNAME", value = "temporal_visibility" },
        { name = "POSTGRES_TLS_ENABLED", value = "true" }, { name = "POSTGRES_TLS_DISABLE_HOST_VERIFICATION", value = "false" },
        { name = "POSTGRES_TLS_CA_FILE", value = "/etc/temporal/aws-rds.pem" }, { name = "POSTGRES_TLS_SERVER_NAME", value = aws_db_instance.postgres.address },
        { name = "BIND_ON_IP", value = "0.0.0.0" }
      ]
      secrets          = [{ name = "POSTGRES_PWD", valueFrom = aws_secretsmanager_secret.owner["temporal-password"].arn }]
      mountPoints      = [{ sourceVolume = "application-tmp", containerPath = "/tmp", readOnly = false }]
      portMappings     = [{ containerPort = 7233, protocol = "tcp" }]
      logConfiguration = local.logs["temporal"]
      linuxParameters  = { capabilities = { drop = ["ALL"] } }
    }]
    keycloak = [local.scratch_init, {
      name      = "keycloak", image = var.images["keycloak"], essential = true, user = "1000:1000", readonlyRootFilesystem = true
      dependsOn = local.prepared
      command   = ["start", "--optimized", "--import-realm"]
      environment = [
        { name = "KC_DB_URL", value = "jdbc:postgresql://${aws_db_instance.postgres.address}:5432/keycloak?sslmode=verify-full&sslrootcert=/opt/keycloak/conf/aws-rds.pem" },
        { name = "KC_DB_USERNAME", value = "keycloak_owner" }, { name = "KC_HOSTNAME", value = "https://${local.identity_host}" },
        { name = "KC_HTTP_ENABLED", value = "true" }, { name = "KC_PROXY_HEADERS", value = "xforwarded" },
        { name = "FRAUD_PUBLIC_API", value = "https://${local.api_host}" }
      ]
      secrets = [
        { name = "KC_DB_PASSWORD", valueFrom = aws_secretsmanager_secret.owner["keycloak-db-password"].arn },
        { name = "KC_BOOTSTRAP_ADMIN_USERNAME", valueFrom = aws_secretsmanager_secret.owner["keycloak-admin-user"].arn },
        { name = "KC_BOOTSTRAP_ADMIN_PASSWORD", valueFrom = aws_secretsmanager_secret.owner["keycloak-admin-password"].arn }
      ]
      mountPoints      = [{ sourceVolume = "application-tmp", containerPath = "/tmp", readOnly = false }, { sourceVolume = "identity-data", containerPath = "/opt/keycloak/data", readOnly = false }]
      portMappings     = [{ containerPort = 8080, protocol = "tcp" }, { containerPort = 9000, protocol = "tcp" }]
      logConfiguration = local.logs["keycloak"]
      linuxParameters  = { capabilities = { drop = ["ALL"] } }
    }]
  }
}
resource "aws_ecs_task_definition" "service" {
  for_each                 = local.services
  family                   = "${local.prefix}-${each.key}"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = each.value.cpu
  memory                   = each.value.memory
  execution_role_arn       = aws_iam_role.execution[each.key].arn
  task_role_arn            = contains(["api", "worker"], each.key) ? aws_iam_role.runtime.arn : null
  runtime_platform { cpu_architecture = "ARM64" }
  container_definitions = contains(["api", "worker"], each.key) ? jsonencode(local.application_containers[each.key]) : jsonencode(local.infrastructure_containers[each.key])
  dynamic "volume" {
    for_each = local.scratch_names
    content { name = volume.value }
  }
}
resource "aws_ecs_service" "service" {
  for_each        = local.services
  name            = each.key
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.service[each.key].arn
  desired_count   = var.desired_count
  launch_type     = "FARGATE"
  network_configuration {
    subnets          = aws_subnet.application[*].id
    security_groups  = [aws_security_group.service[each.key].id]
    assign_public_ip = false
  }
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }
  dynamic "load_balancer" {
    for_each = contains(["api", "keycloak"], each.key) ? [each.key] : []
    content {
      target_group_arn = aws_lb_target_group.http[each.key].arn
      container_name   = each.key
      container_port   = 8080
    }
  }
  dynamic "service_registries" {
    for_each = contains(["temporal", "keycloak"], each.key) ? [1] : []
    content { registry_arn = each.key == "temporal" ? aws_service_discovery_service.temporal.arn : aws_service_discovery_service.keycloak.arn }
  }
  depends_on = [aws_lb_listener.https, aws_iam_role_policy.execution]
  lifecycle { ignore_changes = [task_definition] }
}
locals {
  bootstrap_environment = [
    { name = "FRAUD_ROLE", value = "bootstrap" }, { name = "FRAUD_PROFILES", value = "staging" },
    { name = "POSTGRES_URL", value = "jdbc:postgresql://${aws_db_instance.postgres.address}:5432/postgres?sslmode=verify-full&sslrootcert=/app/aws-rds.pem" }
  ]
  job_containers = {
    bootstrap = {
      name        = "bootstrap", image = var.images["app"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
      environment = local.bootstrap_environment
      secrets = concat([
        { name = "POSTGRES_USER", valueFrom = "${aws_db_instance.postgres.master_user_secret[0].secret_arn}:username::" },
        { name = "POSTGRES_PASSWORD", valueFrom = "${aws_db_instance.postgres.master_user_secret[0].secret_arn}:password::" }
      ], [for name, secret in { MIGRATOR_PASSWORD = "migrator-password", RUNTIME_PASSWORD = "runtime-password", TEMPORAL_PASSWORD = "temporal-password", KEYCLOAK_DB_PASSWORD = "keycloak-db-password" } : { name = name, valueFrom = aws_secretsmanager_secret.owner[secret].arn }])
    }
    identity-admin = {
      name        = "identity-admin", image = var.images["app"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
      entryPoint  = ["/app/entrypoint.sh"]
      environment = [{ name = "FRAUD_ROLE", value = "identity-admin" }, { name = "IDENTITY_ADMIN_ACTION", value = "instructions" }, { name = "HOME", value = "/tmp" }]
      secrets = [
        { name = "KC_BOOTSTRAP_ADMIN_USERNAME", valueFrom = aws_secretsmanager_secret.owner["keycloak-admin-user"].arn },
        { name = "KC_BOOTSTRAP_ADMIN_PASSWORD", valueFrom = aws_secretsmanager_secret.owner["keycloak-admin-password"].arn },
        { name = "PROVISION_PASSWORD", valueFrom = aws_secretsmanager_secret.owner["identity-initial-password"].arn }
      ]
    }
    migrate = {
      name        = "migrate", image = var.images["app"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
      environment = [{ name = "FRAUD_ROLE", value = "migrate" }, { name = "POSTGRES_URL", value = local.database_url }, { name = "POSTGRES_USER", value = "fraud_migrator" }]
      secrets     = [{ name = "POSTGRES_PASSWORD", valueFrom = aws_secretsmanager_secret.owner["migrator-password"].arn }]
    }
    schema = {
      name = "schema", image = var.images["schema"], essential = true, user = "10001:10001", readonlyRootFilesystem = true
      environment = [
        { name = "POSTGRES_SEEDS", value = aws_db_instance.postgres.address }, { name = "POSTGRES_USER", value = "temporal_owner" },
        { name = "POSTGRES_TLS_ENABLED", value = "true" }, { name = "POSTGRES_TLS_SERVER_NAME", value = aws_db_instance.postgres.address },
        { name = "POSTGRES_TLS_CA_FILE", value = "/etc/temporal/aws-rds.pem" }
      ]
      secrets = [{ name = "POSTGRES_PWD", valueFrom = aws_secretsmanager_secret.owner["temporal-password"].arn }]
    }
  }
}
resource "aws_ecs_task_definition" "job" {
  for_each                 = local.jobs
  family                   = "${local.prefix}-${each.key}"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  cpu                      = 512
  memory                   = 1024
  execution_role_arn       = aws_iam_role.execution[each.key].arn
  task_role_arn            = null
  runtime_platform { cpu_architecture = "ARM64" }
  container_definitions = jsonencode([local.scratch_init, merge(local.job_containers[each.key], {
    dependsOn        = local.prepared
    mountPoints      = [{ sourceVolume = "application-tmp", containerPath = "/tmp", readOnly = false }]
    logConfiguration = local.logs[each.key]
    linuxParameters  = { capabilities = { drop = ["ALL"] } }
  })])
  dynamic "volume" {
    for_each = local.scratch_names
    content { name = volume.value }
  }
}
