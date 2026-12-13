# The addresses of the single-root layout before the shared modules. A state
# from that layout moves to the new addresses on the next plan, with no change.

moved {
  from = aws_vpc.main
  to   = module.network.aws_vpc.main
}

moved {
  from = aws_internet_gateway.igw
  to   = module.network.aws_internet_gateway.igw
}

moved {
  from = aws_subnet.public
  to   = module.network.aws_subnet.public
}

moved {
  from = aws_subnet.private
  to   = module.network.aws_subnet.private
}

moved {
  from = aws_route_table.public
  to   = module.network.aws_route_table.public
}

moved {
  from = aws_route_table_association.public
  to   = module.network.aws_route_table_association.public
}

moved {
  from = aws_eip.nat
  to   = module.network.aws_eip.nat
}

moved {
  from = aws_nat_gateway.nat
  to   = module.network.aws_nat_gateway.nat
}

moved {
  from = aws_route_table.private
  to   = module.network.aws_route_table.private
}

moved {
  from = aws_route_table_association.private
  to   = module.network.aws_route_table_association.private
}

moved {
  from = aws_security_group.db
  to   = module.database.aws_security_group.db
}

moved {
  from = random_password.db
  to   = module.database.random_password.db
}

moved {
  from = aws_db_subnet_group.results
  to   = module.database.aws_db_subnet_group.results
}

moved {
  from = aws_db_instance.results
  to   = module.database.aws_db_instance.results
}

moved {
  from = random_id.bucket
  to   = module.storage.random_id.bucket
}

moved {
  from = aws_s3_bucket.captures
  to   = module.storage.aws_s3_bucket.captures
}

moved {
  from = aws_s3_object.architecture
  to   = module.storage.aws_s3_object.architecture
}

moved {
  from = aws_iam_policy.read_captures
  to   = module.storage.aws_iam_policy.read_captures
}

moved {
  from = aws_iam_policy.web
  to   = module.storage.aws_iam_policy.web
}
