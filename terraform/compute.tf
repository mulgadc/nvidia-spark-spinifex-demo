resource "tls_private_key" "ssh" {
  algorithm = "ED25519"
}

resource "aws_key_pair" "ssh" {
  key_name   = var.name
  public_key = tls_private_key.ssh.public_key_openssh
}

resource "local_file" "ssh_key" {
  filename        = "${path.module}/${var.name}.pem"
  content         = tls_private_key.ssh.private_key_openssh
  file_permission = "0600"
}

locals {
  common = {
    ca_b64      = base64encode(local.ca_pem)
    bucket      = aws_s3_bucket.captures.bucket
    s3_url      = local.s3_url
    region      = var.region
    db_host     = local.db_host
    db_name     = aws_db_instance.results.db_name
    db_user     = aws_db_instance.results.username
    db_password = local.db_password
  }
}

# The LLM: Ollama with a 4-bit Nemotron model, on the GPU.
resource "aws_instance" "llm" {
  ami                    = data.aws_ami.debian.id
  instance_type          = var.llm_instance_type
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.llm.id]
  key_name               = aws_key_pair.ssh.key_name

  root_block_device {
    volume_size = 30
  }

  user_data = templatefile("${path.module}/../cloud-init/llm.yaml", {
    ollama_version = "v0.40.21"
    ollama_sha256  = "3c1ea88ea926ff2996ded5d2062a4fca3cccde198b2b3997603b10d121a8be67"
    llm_model      = var.llm_model
  })
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-llm" }
  depends_on = [aws_route_table_association.private, aws_nat_gateway.nat]
}

# The vision worker: YOLO on the GPU, then the LLM, then PostgreSQL.
resource "aws_instance" "vision" {
  ami                    = data.aws_ami.debian.id
  instance_type          = var.vision_instance_type
  subnet_id              = aws_subnet.private.id
  vpc_security_group_ids = [aws_security_group.vision.id]
  key_name               = aws_key_pair.ssh.key_name
  iam_instance_profile   = aws_iam_instance_profile.reader.name

  root_block_device {
    volume_size = 30
  }

  user_data = templatefile("${path.module}/../cloud-init/vision.yaml", merge(local.common, {
    llm_url    = local.llm_url
    llm_model  = var.llm_model
    yolo_model = var.yolo_model
    worker_py  = base64gzip(file("${path.module}/../app/vision/worker.py"))
  }))
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-vision" }
  depends_on = [aws_route_table_association.private, aws_nat_gateway.nat, aws_iam_role_policy_attachment.reader]
}

# The web app, on a regular Arm instance with a public address.
resource "aws_instance" "web" {
  ami                    = data.aws_ami.debian.id
  instance_type          = var.web_instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.web.id]
  key_name               = aws_key_pair.ssh.key_name
  iam_instance_profile   = aws_iam_instance_profile.web.name

  user_data = templatefile("${path.module}/../cloud-init/web.yaml", merge(local.common, {
    app_py    = base64gzip(file("${path.module}/../app/web/app.py"))
    llm_url   = local.llm_url
    llm_model = var.llm_model
  }))
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-web" }
  depends_on = [aws_route_table_association.public, aws_iam_role_policy_attachment.web, aws_s3_object.architecture]
}
