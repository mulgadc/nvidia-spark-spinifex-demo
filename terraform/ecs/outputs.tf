output "web_url" {
  value = "http://${aws_lb.web.dns_name}/"
}

output "alb_name" {
  value = aws_lb.web.name
}

output "bucket" {
  value = module.storage.bucket
}

output "llm_url" {
  value = local.llm_url
}

output "clusters" {
  value = [aws_ecs_cluster.app.name, aws_ecs_cluster.llm.name]
}

output "container_instances" {
  value = { app = aws_instance.app.id, llm = aws_instance.llm.id }
}

output "feeder" {
  value = "app/feeder/feed.sh ${module.storage.bucket}"
}
