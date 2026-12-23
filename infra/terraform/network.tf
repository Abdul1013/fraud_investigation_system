# ============================================================================
# FILE: infra/terraform/network.tf
# PURPOSE: Keep applications and databases private and expose reviewed HTTPS routes.
# OWNER: Platform & Operations
# SINCE: week-34
# RELATED: ADR-004, docs/week34-implementation-plan.md
# NOTES: Prepared only. Apply creates billable resources and requires account/domain confirmation and explicit approval.
# ============================================================================
resource "aws_vpc" "main" {
  cidr_block           = "10.77.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
}

resource "aws_subnet" "public" {

  count                   = 2
  vpc_id                  = aws_vpc.main.id
  availability_zone       = local.zones[count.index]
  cidr_block              = "10.77.${count.index}.0/24"
  map_public_ip_on_launch = false

}

resource "aws_subnet" "application" {

  count                   = 2
  vpc_id                  = aws_vpc.main.id
  availability_zone       = local.zones[count.index]
  cidr_block              = "10.77.${count.index + 10}.0/24"
  map_public_ip_on_launch = false

}

resource "aws_subnet" "database" {

  count                   = 2
  vpc_id                  = aws_vpc.main.id
  availability_zone       = local.zones[count.index]
  cidr_block              = "10.77.${count.index + 20}.0/24"
  map_public_ip_on_launch = false

}

resource "aws_eip" "nat" {
  domain = "vpc"
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id
  depends_on    = [aws_internet_gateway.main]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

}

resource "aws_route_table" "application" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }

}

resource "aws_route_table" "database" {
  vpc_id = aws_vpc.main.id
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "application" {
  count          = 2
  subnet_id      = aws_subnet.application[count.index].id
  route_table_id = aws_route_table.application.id
}

resource "aws_route_table_association" "database" {
  count          = 2
  subnet_id      = aws_subnet.database[count.index].id
  route_table_id = aws_route_table.database.id
}

resource "aws_security_group" "load_balancer" {
  name   = "${local.prefix}-https"
  vpc_id = aws_vpc.main.id
}

resource "aws_security_group" "service" {
  for_each = local.services
  name     = "${local.prefix}-${each.key}"
  vpc_id   = aws_vpc.main.id
}

resource "aws_security_group" "database" {
  name   = "${local.prefix}-postgres"
  vpc_id = aws_vpc.main.id
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.load_balancer.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "api_identity" {
  for_each                     = toset(["api", "keycloak"])
  security_group_id            = aws_security_group.service[each.key].id
  referenced_security_group_id = aws_security_group.load_balancer.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_ingress_rule" "identity_health" {
  security_group_id            = aws_security_group.service["keycloak"].id
  referenced_security_group_id = aws_security_group.load_balancer.id
  ip_protocol                  = "tcp"
  from_port                    = 9000
  to_port                      = 9000
}

resource "aws_vpc_security_group_egress_rule" "load_balancer" {
  for_each = {
    api = 8080, keycloak = 8080, health = 9000
  }

  security_group_id            = aws_security_group.load_balancer.id
  referenced_security_group_id = aws_security_group.service[each.key == "health" ? "keycloak" : each.key].id
  ip_protocol                  = "tcp"
  from_port                    = each.value
  to_port                      = each.value
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  for_each                     = local.services
  security_group_id            = aws_security_group.database.id
  referenced_security_group_id = aws_security_group.service[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_egress_rule" "postgres" {
  for_each                     = local.services
  security_group_id            = aws_security_group.service[each.key].id
  referenced_security_group_id = aws_security_group.database.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_egress_rule" "https" {
  for_each          = local.services
  security_group_id = aws_security_group.service[each.key].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_ingress_rule" "workflow" {
  for_each                     = toset(["api", "worker"])
  security_group_id            = aws_security_group.service["temporal"].id
  referenced_security_group_id = aws_security_group.service[each.key].id
  ip_protocol                  = "tcp"
  from_port                    = 7233
  to_port                      = 7233
}

resource "aws_vpc_security_group_egress_rule" "workflow" {
  for_each                     = toset(["api", "worker"])
  security_group_id            = aws_security_group.service[each.key].id
  referenced_security_group_id = aws_security_group.service["temporal"].id
  ip_protocol                  = "tcp"
  from_port                    = 7233
  to_port                      = 7233
}
