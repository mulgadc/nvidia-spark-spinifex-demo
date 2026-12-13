# One bucket. The feeder and the web app's upload page write captures/, and the
# vision worker only reads it. No force_destroy: OpenTofu never empties the
# bucket. Each root gives the two policies to its own roles.

terraform {
  required_providers {
    aws = {
      source = "hashicorp/aws"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

variable "name" {
  type        = string
  description = "Prefix for every resource name."
}

variable "architecture_svg" {
  type        = string
  description = "Path of the architecture diagram that the web app shows."
}

variable "samples_dir" {
  type        = string
  description = "Directory of sample JPEG images to upload to captures/samples/ at deploy, or an empty string for none."
  default     = ""
}

resource "random_id" "bucket" {
  byte_length = 4
}

resource "aws_s3_bucket" "captures" {
  bucket = "${var.name}-${random_id.bucket.hex}"
}

# The architecture diagram for the web app. It is too large for user data.
resource "aws_s3_object" "architecture" {
  bucket       = aws_s3_bucket.captures.bucket
  key          = "site/architecture.svg"
  source       = var.architecture_svg
  etag         = filemd5(var.architecture_svg)
  content_type = "image/svg+xml"
}

# The sample images, so the web app has results without a feeder run.
resource "aws_s3_object" "samples" {
  for_each     = var.samples_dir == "" ? toset([]) : fileset(var.samples_dir, "*.jpg")
  bucket       = aws_s3_bucket.captures.bucket
  key          = "captures/samples/${each.value}"
  source       = "${var.samples_dir}/${each.value}"
  etag         = filemd5("${var.samples_dir}/${each.value}")
  content_type = "image/jpeg"
}

data "aws_iam_policy_document" "read_captures" {
  statement {
    actions   = ["s3:ListBucket"]
    resources = ["arn:aws:s3:::${aws_s3_bucket.captures.bucket}"]
  }
  statement {
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${aws_s3_bucket.captures.bucket}/captures/*"]
  }
}

resource "aws_iam_policy" "read_captures" {
  name   = "${var.name}-read-captures"
  policy = data.aws_iam_policy_document.read_captures.json
}

# The web app reads the images and the diagram, and writes uploads to captures/.
data "aws_iam_policy_document" "web" {
  statement {
    actions   = ["s3:GetObject"]
    resources = ["arn:aws:s3:::${aws_s3_bucket.captures.bucket}/captures/*", "arn:aws:s3:::${aws_s3_bucket.captures.bucket}/site/*"]
  }
  statement {
    actions   = ["s3:PutObject"]
    resources = ["arn:aws:s3:::${aws_s3_bucket.captures.bucket}/captures/*"]
  }
}

resource "aws_iam_policy" "web" {
  name   = "${var.name}-web"
  policy = data.aws_iam_policy_document.web.json
}

output "bucket" {
  value = aws_s3_bucket.captures.bucket
}

output "architecture_object" {
  value = aws_s3_object.architecture.id
}

output "read_captures_policy_arn" {
  value = aws_iam_policy.read_captures.arn
}

output "web_policy_arn" {
  value = aws_iam_policy.web.arn
}
