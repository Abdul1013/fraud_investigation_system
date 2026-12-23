# ============================================================================
# FILE: infra/terraform/identity-and-images.tf
# PURPOSE: Scope GitHub OIDC release permissions and per-role secret access.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: ADR-004, docs/week34-implementation-plan.md
# NOTES: Prepared only. Apply creates billable resources and requires account/domain confirmation and explicit approval.
# ============================================================================
resource "aws_ecr_repository" "images" {
  for_each             = toset(["app", "ollama", "keycloak", "temporal", "schema", "collector"])
  name                 = "${local.prefix}/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  force_delete         = false
  image_scanning_configuration {
    scan_on_push = true
  }

}

resource "aws_cloudwatch_log_group" "service" {
  for_each          = toset(concat(keys(local.services), tolist(local.jobs), ["telemetry"]))
  name              = "/${local.prefix}/${each.key}"
  retention_in_days = 14
}

locals {

  secret_access = {

    api            = [aws_secretsmanager_secret.owner["runtime-password"].arn, aws_secretsmanager_secret.owner["approval-key"].arn]
    worker         = [aws_secretsmanager_secret.owner["runtime-password"].arn]
    temporal       = [aws_secretsmanager_secret.owner["temporal-password"].arn]
    keycloak       = [aws_secretsmanager_secret.owner["keycloak-db-password"].arn, aws_secretsmanager_secret.owner["keycloak-admin-user"].arn, aws_secretsmanager_secret.owner["keycloak-admin-password"].arn]
    identity-admin = [aws_secretsmanager_secret.owner["keycloak-admin-user"].arn, aws_secretsmanager_secret.owner["keycloak-admin-password"].arn, aws_secretsmanager_secret.owner["identity-initial-password"].arn]
    migrate        = [aws_secretsmanager_secret.owner["migrator-password"].arn]
    schema         = [aws_secretsmanager_secret.owner["temporal-password"].arn]
    bootstrap      = concat([aws_db_instance.postgres.master_user_secret[0].secret_arn], [for name in ["migrator-password", "runtime-password", "temporal-password", "keycloak-db-password"] : aws_secretsmanager_secret.owner[name].arn])

  }


}

resource "aws_iam_role" "execution" {
  for_each = local.secret_access
  name     = "${local.prefix}-${each.key}-execution"
  assume_role_policy = jsonencode({
    Version = "2012-10-17", Statement = [{
      Effect = "Allow", Principal = {
        Service = "ecs-tasks.amazonaws.com"
      },
      Action = "sts:AssumeRole"
      }
    ]
    }
  )
}

resource "aws_iam_role_policy" "execution" {

  for_each = local.secret_access
  role     = aws_iam_role.execution[each.key].id
  policy = jsonencode({
    Version = "2012-10-17", Statement = [
      {
        Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*"
      },

      {
        Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"], Resource = [for image in aws_ecr_repository.images : image.arn]
      },

      {
        Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = [for group in aws_cloudwatch_log_group.service : "${group.arn}:*"]
      },

      {
        Effect = "Allow", Action = ["secretsmanager:GetSecretValue"], Resource = each.value
      }

    ]
    }
  )

}

resource "aws_iam_role" "runtime" {
  name = "${local.prefix}-runtime"
  assume_role_policy = jsonencode({
    Version = "2012-10-17", Statement = [{
      Effect = "Allow", Principal = {
        Service = "ecs-tasks.amazonaws.com"
      },
      Action = "sts:AssumeRole"
      }
    ]
    }
  )
}

resource "aws_iam_role_policy" "telemetry" {
  role = aws_iam_role.runtime.id
  policy = jsonencode({
    Version = "2012-10-17", Statement = [{
      Effect = "Allow", Action = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"], Resource = "*"
      },
      {
        Effect = "Allow", Action = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"], Resource = [aws_cloudwatch_log_group.service["telemetry"].arn, "${aws_cloudwatch_log_group.service["telemetry"].arn}:*"]
      }
    ]
    }
  )
}

resource "aws_iam_role" "release" {

  name = "${local.prefix}-github-release"
  assume_role_policy = jsonencode({
    Version = "2012-10-17", Statement = [{
      Effect = "Allow", Principal = {
        Federated = var.github_oidc_provider_arn
      },
      Action = "sts:AssumeRoleWithWebIdentity", Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com", "token.actions.githubusercontent.com:sub" = "repo:${var.github_repository}:environment:staging"
        }

      }

      }
    ]
    }
  )

}

resource "aws_iam_role_policy" "release" {

  role = aws_iam_role.release.id
  policy = jsonencode({
    Version = "2012-10-17", Statement = [
      {
        Effect = "Allow", Action = ["ecr:GetAuthorizationToken", "ecs:RegisterTaskDefinition", "ecs:DescribeTaskDefinition"], Resource = "*"
      },

      {
        Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart", "ecr:CompleteLayerUpload", "ecr:PutImage"], Resource = aws_ecr_repository.images["app"].arn
      },

      {
        Effect = "Allow", Action = ["ecs:UpdateService", "ecs:DescribeServices"], Resource = [for name in ["api", "worker"] : aws_ecs_service.service[name].id]
      },

      {
        Effect = "Allow", Action = ["ecs:RunTask"], Resource = "arn:aws:ecs:${var.region}:${var.account_id}:task-definition/${local.prefix}-migrate:*", Condition = {
          ArnEquals = {
            "ecs:cluster" = aws_ecs_cluster.main.arn
          }

        }

      },

      {
        Effect = "Allow", Action = ["ecs:DescribeTasks"], Resource = "arn:aws:ecs:${var.region}:${var.account_id}:task/${local.prefix}/*"
      },

      {
        Effect = "Allow", Action = ["ecs:ListTasks"], Resource = "*", Condition = { ArnEquals = { "ecs:cluster" = aws_ecs_cluster.main.arn } }
      },
      {
        Effect = "Allow", Action = ["iam:PassRole"], Resource = concat([aws_iam_role.runtime.arn], [for name in ["api", "worker", "migrate"] : aws_iam_role.execution[name].arn]), Condition = {
          StringEquals = {
            "iam:PassedToService" = "ecs-tasks.amazonaws.com"
          }

        }

      }

    ]
    }
  )

}
