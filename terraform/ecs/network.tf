# Two public subnets for the load balancer, and a private subnet for the
# container instances and the database. The private subnet reaches the internet
# through a NAT gateway.

module "network" {
  source               = "../modules/network"
  name                 = var.name
  cidr_block           = "10.71.0.0/16"
  second_public_subnet = true
}

# --- Security groups ---------------------------------------------------------

resource "aws_security_group" "alb" {
  name        = "${var.name}-alb"
  description = "Load balancer: HTTP from the operator"
  vpc_id      = module.network.vpc_id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.operator_cidr]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-alb" }
}

# The container instances. Every task uses host networking, so Ollama and the
# web app listen on the addresses of their instances.
resource "aws_security_group" "node" {
  name        = "${var.name}-node"
  description = "Container instances: Ollama between the nodes, HTTP from the load balancer"
  vpc_id      = module.network.vpc_id

  ingress {
    description = "Ollama API"
    from_port   = 11434
    to_port     = 11434
    protocol    = "tcp"
    self        = true
  }
  ingress {
    description     = "HTTP from the load balancer"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-node" }
}
