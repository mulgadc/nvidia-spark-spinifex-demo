resource "random_password" "db" {
  length  = 24
  special = false
}

locals {
  db_password = coalesce(var.db_password, random_password.db.result)
}

resource "aws_db_subnet_group" "results" {
  name       = "${var.name}-db"
  subnet_ids = [aws_subnet.private.id]
}

resource "aws_db_instance" "results" {
  identifier     = "${var.name}-results"
  engine         = "postgres"
  engine_version = "18"
  instance_class = var.db_instance_class

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "spark"
  username = "spark"
  password = local.db_password

  db_subnet_group_name   = aws_db_subnet_group.results.name
  vpc_security_group_ids = [aws_security_group.db.id]

  backup_retention_period = 0
  skip_final_snapshot     = true
  apply_immediately       = true
}
