# One bucket. The feeder and the web app's upload page write captures/; the
# vision worker only reads it. Credentials come from the instance profiles.
# No force_destroy: OpenTofu never empties the bucket. See "Remove" in the README.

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
  source       = "${path.module}/../docs/architecture.svg"
  etag         = filemd5("${path.module}/../docs/architecture.svg")
  content_type = "image/svg+xml"
}

data "aws_iam_policy_document" "assume_ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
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

resource "aws_iam_role" "reader" {
  name               = "${var.name}-reader"
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

resource "aws_iam_policy" "read_captures" {
  name   = "${var.name}-read-captures"
  policy = data.aws_iam_policy_document.read_captures.json
}

resource "aws_iam_role_policy_attachment" "reader" {
  role       = aws_iam_role.reader.name
  policy_arn = aws_iam_policy.read_captures.arn
}

resource "aws_iam_instance_profile" "reader" {
  name = "${var.name}-reader"
  role = aws_iam_role.reader.name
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

resource "aws_iam_role" "web" {
  name               = "${var.name}-web"
  assume_role_policy = data.aws_iam_policy_document.assume_ec2.json
}

resource "aws_iam_policy" "web" {
  name   = "${var.name}-web"
  policy = data.aws_iam_policy_document.web.json
}

resource "aws_iam_role_policy_attachment" "web" {
  role       = aws_iam_role.web.name
  policy_arn = aws_iam_policy.web.arn
}

resource "aws_iam_instance_profile" "web" {
  name = "${var.name}-web"
  role = aws_iam_role.web.name
}
