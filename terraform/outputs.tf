output "web_url" {
  value = "http://${aws_instance.web.public_ip}/"
}

output "web_public_ip" {
  value = aws_instance.web.public_ip
}

output "bucket" {
  value = aws_s3_bucket.captures.bucket
}

output "ssh_web" {
  value = "ssh -i ${local_file.ssh_key.filename} debian@${aws_instance.web.public_ip}"
}

output "ssh_vision" {
  value = "ssh -i ${local_file.ssh_key.filename} -o ProxyCommand=\"ssh -i ${local_file.ssh_key.filename} -W %h:%p debian@${aws_instance.web.public_ip}\" debian@${aws_instance.vision.private_ip}"
}

output "ssh_llm" {
  value = "ssh -i ${local_file.ssh_key.filename} -o ProxyCommand=\"ssh -i ${local_file.ssh_key.filename} -W %h:%p debian@${aws_instance.web.public_ip}\" debian@${aws_instance.llm.private_ip}"
}

output "feeder" {
  value = "app/feeder/feed.sh ${aws_s3_bucket.captures.bucket}"
}
