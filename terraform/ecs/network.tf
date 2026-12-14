# Two public subnets for the load balancer and the web task, and a private
# subnet for the container instances, the vision task and the database. The
# private subnet reaches the internet through a NAT gateway.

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

# The web task's interface: in the public subnet with a public address.
resource "aws_security_group" "web" {
  name        = "${var.name}-web"
  description = "Web task: HTTP from the load balancer and the operator"
  vpc_id      = module.network.vpc_id

  ingress {
    description     = "HTTP from the load balancer"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }
  ingress {
    description = "HTTP direct to the task public address"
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
  tags = { Name = "${var.name}-web" }
}

# The vision task's interface: private, outbound only.
resource "aws_security_group" "vision" {
  name        = "${var.name}-vision"
  description = "Vision task: no inbound"
  vpc_id      = module.network.vpc_id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-vision" }
}

# The container instances. The LLM task uses host networking, so Ollama
# listens on the LLM instance's own address.
resource "aws_security_group" "node" {
  name        = "${var.name}-node"
  description = "Container instances: Ollama from the vision and web tasks"
  vpc_id      = module.network.vpc_id

  ingress {
    description     = "Ollama API"
    from_port       = 11434
    to_port         = 11434
    protocol        = "tcp"
    security_groups = [aws_security_group.vision.id, aws_security_group.web.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-node" }
}
