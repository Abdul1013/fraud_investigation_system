# ============================================================================
# FILE: infra/terraform/identity-operator.tf
# PURPOSE: Provide a private one-off identity provisioning lane without exposing the admin console.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: docs/week34-implementation-plan.md
# NOTES: Prepared only. Billable creation requires explicit account/domain/cost approval.
# ============================================================================
resource "aws_security_group" "identity_operator" {
  name   = "${local.prefix}-identity-operator"
  vpc_id = aws_vpc.main.id
}
resource "aws_vpc_security_group_ingress_rule" "private_identity_admin" {
  security_group_id            = aws_security_group.service["keycloak"].id
  referenced_security_group_id = aws_security_group.identity_operator.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}
resource "aws_vpc_security_group_egress_rule" "private_identity_admin" {
  security_group_id            = aws_security_group.identity_operator.id
  referenced_security_group_id = aws_security_group.service["keycloak"].id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}
resource "aws_vpc_security_group_egress_rule" "identity_operator_https" {
  security_group_id = aws_security_group.identity_operator.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}
resource "aws_service_discovery_service" "keycloak" {
  name = "keycloak"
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
output "identity_operator_security_group" { value = aws_security_group.identity_operator.id }
