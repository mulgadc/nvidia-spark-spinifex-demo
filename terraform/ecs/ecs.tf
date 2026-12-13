# Two ECS clusters, each with one gb10 container instance. The LLM cluster runs
# Ollama with host networking, so the other tasks reach it on the LLM instance's
# address. The app cluster runs the vision task (GPU, private subnet) and the
# web task (public subnet, behind the load balancer), each with its own
# interface (awsvpc).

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

# --- Container instance role -------------------------------------------------

# Spinifex lets the agent assume task roles only from a role with this name.
resource "aws_iam_role" "instance" {
  name = "ecsInstanceRole"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_policy" "instance" {
  name = "${var.name}-instance"
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "ecs:*", Resource = "*" }]
  })
}

resource "aws_iam_role_policy_attachment" "instance" {
  role       = aws_iam_role.instance.name
  policy_arn = aws_iam_policy.instance.arn
}

resource "aws_iam_instance_profile" "instance" {
  name = "${var.name}-instance"
  role = aws_iam_role.instance.name
}

# --- Clusters and container instances ----------------------------------------

resource "aws_ecs_cluster" "app" {
  name = var.name
}

resource "aws_ecs_cluster" "llm" {
  name = "${var.name}-llm"
}

locals {
  agent_user_data = {
    for k, c in { app = aws_ecs_cluster.app.name, llm = aws_ecs_cluster.llm.name } : k => <<-USERDATA
      #cloud-config
      write_files:
        - path: /etc/spinifex-ecs/agent.env
          permissions: '0600'
          content: |
            ECS_GATEWAY_URL=${var.gateway_url}
            ECS_GATEWAY_CA=/etc/spinifex-ecs/gateway-ca.pem
            ECS_REGION=${var.region}
            ECS_CLUSTER=${c}
        - path: /etc/spinifex-ecs/gateway-ca.pem
          permissions: '0644'
          encoding: b64
          content: ${base64encode(local.ca_pem)}
    USERDATA
  }
}

resource "aws_instance" "llm" {
  ami                    = data.aws_ami.ecs_gpu.id
  instance_type          = var.llm_instance_type
  subnet_id              = module.network.private_subnet_id
  vpc_security_group_ids = [aws_security_group.node.id]
  key_name               = aws_key_pair.ssh.key_name
  iam_instance_profile   = aws_iam_instance_profile.instance.name

  root_block_device {
    volume_size = 30
  }

  user_data                   = local.agent_user_data["llm"]
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-llm" }
  depends_on = [module.network, aws_iam_role_policy_attachment.instance]
}

resource "aws_instance" "app" {
  ami                    = data.aws_ami.ecs_gpu.id
  instance_type          = var.app_instance_type
  subnet_id              = module.network.private_subnet_id
  vpc_security_group_ids = [aws_security_group.node.id]
  key_name               = aws_key_pair.ssh.key_name
  iam_instance_profile   = aws_iam_instance_profile.instance.name

  root_block_device {
    volume_size = 30
  }

  user_data                   = local.agent_user_data["app"]
  user_data_replace_on_change = true

  tags       = { Name = "${var.name}-app" }
  depends_on = [module.network, aws_iam_role_policy_attachment.instance]
}

# --- Tasks ---------------------------------------------------------------------

locals {
  # Runs the task's boot script, logs it to /var/log/boot.log in the container,
  # and keeps a failed task alive so its log can be read.
  boot_cmd = "printf '%s' \"$BOOT\" | base64 -d | gunzip > /boot.sh; sh -x /boot.sh > /var/log/boot.log 2>&1 || exec sleep infinity"

  common_env = [
    { name = "CA_B64", value = base64encode(local.ca_pem) },
    { name = "BUCKET", value = module.storage.bucket },
    { name = "S3_ENDPOINT", value = local.s3_url },
    { name = "CA_BUNDLE", value = "/etc/ssl/certs/ca-certificates.crt" },
    { name = "AWS_CA_BUNDLE", value = "/etc/ssl/certs/ca-certificates.crt" },
    { name = "AWS_REGION", value = var.region },
    { name = "DB_HOST", value = module.database.host },
    { name = "DB_NAME", value = module.database.name },
    { name = "DB_USER", value = module.database.user },
    { name = "DB_PASSWORD", value = module.database.password },
    { name = "LLM_URL", value = local.llm_url },
    { name = "LLM_MODEL", value = var.llm_model },
  ]
}

resource "aws_ecs_task_definition" "llm" {
  family                   = "${var.name}-llm"
  network_mode             = "host"
  requires_compatibilities = ["EC2"]

  container_definitions = jsonencode([{
    name      = "ollama"
    image     = "docker.io/library/debian:trixie-slim"
    cpu       = 1024
    memory    = 6144
    essential = true
    command   = ["sh", "-c", local.boot_cmd]
    environment = [
      { name = "BOOT", value = base64gzip(file("${path.module}/../../app/containers/llm.sh")) },
      { name = "OLLAMA_VERSION", value = "v0.40.21" },
      { name = "OLLAMA_SHA256", value = "3c1ea88ea926ff2996ded5d2062a4fca3cccde198b2b3997603b10d121a8be67" },
      { name = "LLM_MODEL", value = var.llm_model },
    ]
    portMappings         = [{ containerPort = 11434, hostPort = 11434, protocol = "tcp" }]
    resourceRequirements = [{ type = "GPU", value = "1" }]
  }])
}

resource "aws_ecs_task_definition" "vision" {
  family                   = "${var.name}-vision"
  network_mode             = "awsvpc"
  requires_compatibilities = ["EC2"]
  task_role_arn            = aws_iam_role.reader.arn

  container_definitions = jsonencode([{
    name      = "vision"
    image     = "docker.io/library/python:3.13-slim-trixie"
    cpu       = 1024
    memory    = 5120
    essential = true
    command   = ["sh", "-c", local.boot_cmd]
    environment = concat(local.common_env, [
      { name = "BOOT", value = base64gzip(file("${path.module}/../../app/containers/vision.sh")) },
      { name = "WORKER_PY", value = base64gzip(file("${path.module}/../../app/vision/worker.py")) },
      { name = "YOLO_MODEL", value = var.yolo_model },
      { name = "YOLO_CONFIG_DIR", value = "/app/.config" },
    ])
    resourceRequirements = [{ type = "GPU", value = "1" }]
  }])
}

resource "aws_ecs_task_definition" "web" {
  family                   = "${var.name}-web"
  network_mode             = "awsvpc"
  requires_compatibilities = ["EC2"]
  task_role_arn            = aws_iam_role.web.arn

  container_definitions = jsonencode([{
    name      = "web"
    image     = "docker.io/library/python:3.13-slim-trixie"
    cpu       = 512
    memory    = 1024
    essential = true
    command   = ["sh", "-c", local.boot_cmd]
    environment = concat(local.common_env, [
      { name = "BOOT", value = base64gzip(file("${path.module}/../../app/containers/web.sh")) },
      { name = "APP_PY", value = base64gzip(file("${path.module}/../../app/web/app.py")) },
    ])
    portMappings = [{ containerPort = 80, protocol = "tcp" }]
  }])
}

# --- Load balancer ---------------------------------------------------------------

resource "aws_lb" "web" {
  name               = "${var.name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = module.network.public_subnet_ids
}

resource "aws_lb_target_group" "web" {
  name        = "${var.name}-web"
  port        = 80
  protocol    = "HTTP"
  vpc_id      = module.network.vpc_id
  target_type = "ip"

  health_check {
    path                = "/"
    matcher             = "200-399"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 10
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.web.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}

# --- Services ----------------------------------------------------------------------

resource "aws_ecs_service" "llm" {
  name            = "${var.name}-llm"
  cluster         = aws_ecs_cluster.llm.id
  task_definition = aws_ecs_task_definition.llm.arn
  desired_count   = 1
  launch_type     = "EC2"
  depends_on      = [aws_instance.llm]
}

resource "aws_ecs_service" "vision" {
  name            = "${var.name}-vision"
  cluster         = aws_ecs_cluster.app.id
  task_definition = aws_ecs_task_definition.vision.arn
  desired_count   = 1
  launch_type     = "EC2"

  network_configuration {
    subnets          = [module.network.private_subnet_id]
    security_groups  = [aws_security_group.vision.id]
    assign_public_ip = false
  }

  depends_on = [aws_instance.app, aws_iam_role_policy_attachment.reader, module.database]
}

resource "aws_ecs_service" "web" {
  name            = "${var.name}-web"
  cluster         = aws_ecs_cluster.app.id
  task_definition = aws_ecs_task_definition.web.arn
  desired_count   = 1
  launch_type     = "EC2"

  network_configuration {
    subnets          = [module.network.public_subnet_id]
    security_groups  = [aws_security_group.web.id]
    assign_public_ip = true
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.web.arn
    container_name   = "web"
    container_port   = 80
  }

  depends_on = [aws_lb_listener.http, aws_instance.app, aws_iam_role_policy_attachment.web, module.storage, module.database]
}
