output "region" {
  value = var.region
}

output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "namespace" {
  value = var.namespace
}

output "bucket" {
  value = module.storage.bucket
}

output "s3_url" {
  value = local.s3_url
}

output "db_host" {
  value = module.database.host
}

output "db_password" {
  value     = module.database.password
  sensitive = true
}

output "trust_pem" {
  value = local.ca_pem
}

output "operator_cidr" {
  value = var.operator_cidr
}

output "llm_model" {
  value = var.llm_model
}

output "images" {
  value = { for k in ["llm", "vision", "web"] : k => "${var.image_repository}-${k}:${var.image_tag}" }
}

output "feeder" {
  value = "app/feeder/feed.sh ${module.storage.bucket}"
}
