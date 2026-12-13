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
  # The install scripts. The demo AMI has them run already; a plain Debian AMI
  # runs them at first boot.
  install = { for r in ["llm", "vision", "web"] : r => {
    install_versions = base64gzip(file("${path.module}/../../app/install/versions.env"))
    install_script   = base64gzip(file("${path.module}/../../app/install/${r}.sh"))
  } }

  common = {
    ca_b64      = base64encode(local.ca_pem)
    bucket      = module.storage.bucket
    s3_url      = local.s3_url
    region      = var.region
    db_host     = module.database.host
    db_name     = module.database.name
    db_user     = module.database.user
    db_password = module.database.password
  }
}

# The LLM: Ollama with a 4-bit Nemotron model, on the GPU.
resource "aws_instance" "llm" {
  ami                    = data.aws_ami.app.id
  instance_type          = var.llm_instance_type
  subnet_id              = module.network.private_subnet_id
  vpc_security_group_ids = [aws_security_group.llm.id]
  key_name               = aws_key_pair.ssh.key_name

  root_block_device {
    volume_size = 30
  }

  user_data = templatefile("${path.module}/../../app/cloud-init/llm.yaml", merge({
    llm_model = var.llm_model
  }, local.install["llm"]))
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-llm" }
  depends_on = [module.network]
}

# The vision worker: YOLO on the GPU, then the LLM, then PostgreSQL.
resource "aws_instance" "vision" {
  ami                    = data.aws_ami.app.id
  instance_type          = var.vision_instance_type
  subnet_id              = module.network.private_subnet_id
  vpc_security_group_ids = [aws_security_group.vision.id]
  key_name               = aws_key_pair.ssh.key_name
  iam_instance_profile   = aws_iam_instance_profile.reader.name

  root_block_device {
    volume_size = 30
  }

  user_data = templatefile("${path.module}/../../app/cloud-init/vision.yaml", merge(local.common, {
    llm_url    = local.llm_url
    llm_model  = var.llm_model
    yolo_model = var.yolo_model
    worker_py  = base64gzip(file("${path.module}/../../app/vision/worker.py"))
  }, local.install["vision"]))
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-vision" }
  depends_on = [module.network, aws_iam_role_policy_attachment.reader]
}

# The web app, on a regular Arm instance with a public address.
resource "aws_instance" "web" {
  ami                    = data.aws_ami.app.id
  instance_type          = var.web_instance_type
  subnet_id              = module.network.public_subnet_id
  vpc_security_group_ids = [aws_security_group.web.id]
  key_name               = aws_key_pair.ssh.key_name
  iam_instance_profile   = aws_iam_instance_profile.web.name

  user_data = templatefile("${path.module}/../../app/cloud-init/web.yaml", merge(local.common, {
    app_py    = base64gzip(file("${path.module}/../../app/web/app.py"))
    llm_url   = local.llm_url
    llm_model = var.llm_model
  }, local.install["web"]))
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-web" }
  depends_on = [module.network, aws_iam_role_policy_attachment.web, module.storage]
}
