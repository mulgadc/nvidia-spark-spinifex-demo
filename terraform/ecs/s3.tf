# The bucket and its two policies. The tasks get them through task roles.

module "storage" {
  source           = "../modules/storage"
  name             = var.name
  architecture_svg = "${path.module}/../../docs/architecture.svg"
  samples_dir      = var.preload_samples ? "${path.module}/../../images" : ""
}

data "aws_iam_policy_document" "assume_task" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "reader" {
  name               = "${var.name}-reader"
  assume_role_policy = data.aws_iam_policy_document.assume_task.json
}

resource "aws_iam_role_policy_attachment" "reader" {
  role       = aws_iam_role.reader.name
  policy_arn = module.storage.read_captures_policy_arn
}

resource "aws_iam_role" "web" {
  name               = "${var.name}-web"
  assume_role_policy = data.aws_iam_policy_document.assume_task.json
}

resource "aws_iam_role_policy_attachment" "web" {
  role       = aws_iam_role.web.name
  policy_arn = module.storage.web_policy_arn
}
