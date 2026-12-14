module "database" {
  source                    = "../modules/database"
  name                      = var.name
  vpc_id                    = module.network.vpc_id
  subnet_ids                = [module.network.private_subnet_id]
  instance_class            = var.db_instance_class
  password                  = var.db_password
  client_security_group_ids = [aws_security_group.vision.id, aws_security_group.web.id]
}
