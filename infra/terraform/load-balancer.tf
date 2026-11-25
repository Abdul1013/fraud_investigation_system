# ============================================================================
# FILE: infra/terraform/load-balancer.tf
# PURPOSE: Terminate TLS and publish only API and OIDC protocol routes.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: ADR-004, docs/week34-implementation-plan.md
# NOTES: Prepared only. Apply creates billable resources and requires account/domain confirmation and explicit approval.
# ============================================================================
resource "aws_acm_certificate" "https" {
  domain_name               = local.api_host
  subject_alternative_names = [local.identity_host]
  validation_method         = "DNS"
  lifecycle {
    create_before_destroy = true
  }

}

resource "aws_route53_record" "certificate" {
  for_each = toset([local.api_host, local.identity_host])
  zone_id  = var.route53_zone_id
  name     = one([for option in aws_acm_certificate.https.domain_validation_options : option.resource_record_name if option.domain_name == each.key])
  type     = "CNAME"
  records  = [one([for option in aws_acm_certificate.https.domain_validation_options : option.resource_record_value if option.domain_name == each.key])]
  ttl      = 60
}
resource "aws_acm_certificate_validation" "https" {
  certificate_arn         = aws_acm_certificate.https.arn
  validation_record_fqdns = [for record in aws_route53_record.certificate : record.fqdn]
}

resource "aws_lb" "https" {
  name                       = local.prefix
  internal                   = false
  load_balancer_type         = "application"
  security_groups            = [aws_security_group.load_balancer.id]
  subnets                    = aws_subnet.public[*].id
  drop_invalid_header_fields = true
  enable_deletion_protection = true
}

resource "aws_lb_target_group" "http" {

  for_each    = toset(["api", "keycloak"])
  name        = "${local.prefix}-${each.key}"
  port        = 8080
  protocol    = "HTTP"
  target_type = "ip"
  vpc_id      = aws_vpc.main.id
  health_check {
    path     = each.key == "api" ? "/actuator/health/readiness" : "/health/ready"
    port     = each.key == "api" ? "traffic-port" : "9000"
    matcher  = "200"
    interval = 30
  }


}

resource "aws_lb_listener" "https" {

  load_balancer_arn = aws_lb.https.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn   = aws_acm_certificate_validation.https.certificate_arn
  default_action {
    type = "fixed-response"
    fixed_response {
      content_type = "text/plain"
      message_body = "Route unavailable"
      status_code  = "404"
    }

  }


}

resource "aws_lb_listener_rule" "api" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 10
  condition {
    host_header {
      values = [local.api_host]
    }

  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.http["api"].arn
  }

}

resource "aws_lb_listener_rule" "oidc" {
  listener_arn = aws_lb_listener.https.arn
  priority     = 20
  condition {
    host_header {
      values = [local.identity_host]
    }

  }

  condition {
    path_pattern {
      values = ["/realms/fraud/*", "/resources/*"]
    }

  }

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.http["keycloak"].arn
  }

}

resource "aws_route53_record" "service" {
  for_each = toset([local.api_host, local.identity_host])
  zone_id  = var.route53_zone_id
  name     = each.key
  type     = "A"
  alias {
    name                   = aws_lb.https.dns_name
    zone_id                = aws_lb.https.zone_id
    evaluate_target_health = true
  }

}
