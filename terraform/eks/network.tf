# A public subnet for the NAT gateway, and a private subnet for the GPU nodes,
# the database and the load balancer that the AWS Load Balancer Controller
# makes. Spinifex makes the cluster security group.

module "network" {
  source     = "../modules/network"
  name       = var.name
  cidr_block = "10.72.0.0/16"
}
