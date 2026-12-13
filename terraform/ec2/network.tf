# A public subnet for the web app, and a private subnet for the two gb10
# instances and the database. The private subnet reaches the internet through
# a NAT gateway, to download packages and model weights.

module "network" {
  source     = "../modules/network"
  name       = var.name
  cidr_block = "10.70.0.0/16"
}

# --- Security groups ---------------------------------------------------------

resource "aws_security_group" "web" {
  name        = "${var.name}-web"
  description = "Web app: HTTP and SSH from the operator"
  vpc_id      = module.network.vpc_id

  ingress {
    description = "HTTP"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.operator_cidr]
  }
  ingress {
    description = "SSH, also the jump host for the private instances"
    from_port   = 22
    to_port     = 22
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

resource "aws_security_group" "vision" {
  name        = "${var.name}-vision"
  description = "Vision worker: SSH from the web instance"
  vpc_id      = module.network.vpc_id

  ingress {
    description     = "SSH from the jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-vision" }
}

resource "aws_security_group" "llm" {
  name        = "${var.name}-llm"
  description = "LLM: Ollama from the vision worker and the web app"
  vpc_id      = module.network.vpc_id

  ingress {
    description     = "Ollama API"
    from_port       = 11434
    to_port         = 11434
    protocol        = "tcp"
    security_groups = [aws_security_group.vision.id]
  }
  ingress {
    description     = "Ollama API for the chat on the result page"
    from_port       = 11434
    to_port         = 11434
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }
  ingress {
    description     = "SSH from the jump host"
    from_port       = 22
    to_port         = 22
    protocol        = "tcp"
    security_groups = [aws_security_group.web.id]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-llm" }
}
