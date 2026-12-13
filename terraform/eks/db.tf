# The pods reach the database from the node addresses in the private subnet.

module "database" {
  source             = "../modules/database"
  name               = var.name
  vpc_id             = module.network.vpc_id
  subnet_ids         = [module.network.private_subnet_id]
  instance_class     = var.db_instance_class
  password           = var.db_password
  client_cidr_blocks = [module.network.private_subnet_cidr]
}
