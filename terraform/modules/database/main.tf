# The results database: RDS PostgreSQL 18 in the private subnet. Its certificate
# is signed by the Spinifex CA, so the apps connect with sslmode=verify-full.

terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

variable "name" {
  type        = string
  description = "Prefix for every resource name."
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  type = list(string)
}

variable "instance_class" {
  type    = string
  default = "db.t4g.micro"
}

# No '/', '"', '@' or spaces.
variable "password" {
  type        = string
  sensitive   = true
  default     = null
  description = "Master password. Empty: OpenTofu generates one."
}

variable "client_security_group_ids" {
  type        = list(string)
  default     = []
  description = "Security groups that may connect on port 5432."
}

variable "client_cidr_blocks" {
  type        = list(string)
  default     = []
  description = "Address ranges that may connect on port 5432."
}

resource "random_password" "db" {
  length  = 24
  special = false
}

locals {
  password = coalesce(var.password, random_password.db.result)
}

resource "aws_security_group" "db" {
  name        = "${var.name}-db"
  description = "PostgreSQL from the vision worker and the web app"
  vpc_id      = var.vpc_id

  dynamic "ingress" {
    for_each = length(var.client_security_group_ids) > 0 ? [1] : []
    content {
      description     = "PostgreSQL"
      from_port       = 5432
      to_port         = 5432
      protocol        = "tcp"
      security_groups = var.client_security_group_ids
    }
  }
  dynamic "ingress" {
    for_each = length(var.client_cidr_blocks) > 0 ? [1] : []
    content {
      description = "PostgreSQL from the nodes"
      from_port   = 5432
      to_port     = 5432
      protocol    = "tcp"
      cidr_blocks = var.client_cidr_blocks
    }
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
  tags = { Name = "${var.name}-db" }
}

resource "aws_db_subnet_group" "results" {
  name       = "${var.name}-db"
  subnet_ids = var.subnet_ids
}

resource "aws_db_instance" "results" {
  identifier     = "${var.name}-results"
  engine         = "postgres"
  engine_version = "18"
  instance_class = var.instance_class

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "spark"
  username = "spark"
  password = local.password

  db_subnet_group_name   = aws_db_subnet_group.results.name
  vpc_security_group_ids = [aws_security_group.db.id]

  backup_retention_period = 0
  skip_final_snapshot     = true
  apply_immediately       = true
}

output "host" {
  value = aws_db_instance.results.address
}

output "name" {
  value = aws_db_instance.results.db_name
}

output "user" {
  value = aws_db_instance.results.username
}

output "password" {
  value     = local.password
  sensitive = true
}
