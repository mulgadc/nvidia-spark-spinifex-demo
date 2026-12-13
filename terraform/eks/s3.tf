# The bucket and its two policies. The pods use the node role's credentials, so
# the node role gets both policies.

module "storage" {
  source           = "../modules/storage"
  name             = var.name
  architecture_svg = "${path.module}/../../docs/architecture.svg"
  samples_dir      = var.preload_samples ? "${path.module}/../../images" : ""
}

resource "aws_iam_role_policy_attachment" "node_read_captures" {
  role       = aws_iam_role.node.name
  policy_arn = module.storage.read_captures_policy_arn
}

resource "aws_iam_role_policy_attachment" "node_web" {
  role       = aws_iam_role.node.name
  policy_arn = module.storage.web_policy_arn
}
