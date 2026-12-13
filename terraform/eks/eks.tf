# The EKS cluster, one managed node group of GPU nodes, and the AWS Load
# Balancer Controller. The workloads are in k8s/, a second root that reads this
# root's state.

resource "aws_iam_role" "cluster" {
  name = "${var.name}-cluster"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "eks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "cluster" {
  role       = aws_iam_role.cluster.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_iam_role" "node" {
  name = "${var.name}-node"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node" {
  for_each = toset([
    "arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
    "arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy",
    "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
  ])
  role       = aws_iam_role.node.name
  policy_arn = each.value
}

# The AWS Load Balancer Controller runs with the node role's credentials, so the
# node role needs the actions that an ALB Ingress uses.
resource "aws_iam_policy" "node_lbc" {
  name = "${var.name}-node-lbc"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ec2:DescribeAccountAttributes",
        "ec2:DescribeAddresses",
        "ec2:DescribeAvailabilityZones",
        "ec2:DescribeInternetGateways",
        "ec2:DescribeVpcs",
        "ec2:DescribeSubnets",
        "ec2:DescribeSecurityGroups",
        "ec2:DescribeInstances",
        "ec2:DescribeNetworkInterfaces",
        "ec2:DescribeTags",
        "ec2:GetCoipPoolUsage",
        "ec2:DescribeCoipPools",
        "ec2:CreateSecurityGroup",
        "ec2:CreateTags",
        "ec2:DeleteTags",
        "ec2:AuthorizeSecurityGroupIngress",
        "ec2:RevokeSecurityGroupIngress",
        "ec2:DeleteSecurityGroup",
        "elasticloadbalancing:*",
        "acm:ListCertificates",
        "acm:DescribeCertificate",
        "acm:GetCertificate",
        "iam:CreateServiceLinkedRole",
        "iam:ListServerCertificates",
        "iam:GetServerCertificate",
        "tag:GetResources",
        "tag:TagResources",
        "wafv2:GetWebACLForResource",
        "shield:GetSubscriptionState",
      ]
      Resource = "*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "node_lbc" {
  role       = aws_iam_role.node.name
  policy_arn = aws_iam_policy.node_lbc.arn
}

resource "aws_eks_cluster" "main" {
  name     = var.name
  role_arn = aws_iam_role.cluster.arn
  version  = var.k8s_version

  # The private endpoint goes in the node subnet, so the nodes reach it directly.
  vpc_config {
    subnet_ids              = [module.network.private_subnet_id]
    endpoint_public_access  = true
    endpoint_private_access = true
    public_access_cidrs     = [var.operator_cidr]
  }

  access_config {
    authentication_mode                         = "API"
    bootstrap_cluster_creator_admin_permissions = true
  }

  depends_on = [aws_iam_role_policy_attachment.cluster, module.network]
}

# GPU nodes: the GB10 GPU is the node's one nvidia.com/gpu. Spinifex taints GPU
# nodes nvidia.com/gpu=present:NoSchedule, so every pod in k8s/ tolerates it.
resource "aws_eks_node_group" "gpu" {
  cluster_name    = aws_eks_cluster.main.name
  node_group_name = "gpu"
  node_role_arn   = aws_iam_role.node.arn
  subnet_ids      = [module.network.private_subnet_id]
  instance_types  = [var.node_instance_type]
  ami_type        = "AL2023_ARM_64_NVIDIA"
  # CUDA wheels, the model images and ollama need more than the 20 GiB default.
  disk_size = 40

  scaling_config {
    desired_size = var.node_count
    min_size     = var.node_count
    max_size     = var.node_count
  }

  depends_on = [
    aws_iam_role_policy_attachment.node,
    aws_iam_role_policy_attachment.node_lbc,
    aws_iam_role_policy_attachment.node_read_captures,
    aws_iam_role_policy_attachment.node_web,
  ]
}

resource "aws_eks_addon" "lbc" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "aws-load-balancer-controller"
  resolve_conflicts_on_create = "OVERWRITE"
  depends_on                  = [aws_eks_node_group.gpu]
}
