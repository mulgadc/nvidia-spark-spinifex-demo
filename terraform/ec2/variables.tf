variable "region" {
  type    = string
  default = "ap-southeast-2"
}

variable "name" {
  type        = string
  default     = "spark-demo"
  description = "Prefix for every resource this workbook creates."
}

variable "spinifex_endpoint" {
  type        = string
  default     = "https://127.0.0.1:9999"
  description = "Spinifex AWS gateway, as seen from the host that runs tofu."
}

variable "predastore_endpoint" {
  type        = string
  default     = "https://127.0.0.1:8443"
  description = "Predastore S3 endpoint, as seen from the host that runs tofu."
}

variable "predastore_host" {
  type        = string
  description = "Predastore host:port as seen from the instances: the Spark's LAN address, for example 192.168.86.101:8443."
}

variable "ca_cert_path" {
  type        = string
  default     = "/etc/spinifex/ca.pem"
  description = "The Spinifex CA. The instances trust it for S3 and RDS TLS."
}

variable "operator_cidr" {
  type        = string
  default     = "0.0.0.0/0"
  description = "Addresses allowed to open the web app (port 80) and SSH to the web instance. Set it to your LAN, for example 192.168.86.0/24."
}

variable "ami_name" {
  type        = string
  default     = "spark-demo-v1-arm64"
  description = "AMI for the three instances. The demo AMI has the packages and models installed (EC2.md). Set ami-debian-13-arm64 to install them at first boot instead."
}

variable "vision_instance_type" {
  type    = string
  default = "gb10.small"
}

variable "llm_instance_type" {
  type    = string
  default = "gb10.large"
}

variable "web_instance_type" {
  type    = string
  default = "t4g.small"
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

# No '/', '"', '@' or spaces.
variable "db_password" {
  type        = string
  sensitive   = true
  default     = null
  description = "Master password of the results database. Empty: tofu generates one."
}

variable "yolo_model" {
  type        = string
  default     = "yolo11n.pt"
  description = "Ultralytics detection weights. Downloaded at first start."
}

variable "llm_model" {
  type        = string
  default     = "hf.co/unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF:Q4_K_M"
  description = "Model that Ollama pulls at first start."
}

variable "preload_samples" {
  type        = bool
  default     = true
  description = "Upload the 50 sample images at deploy, so the web app shows results without a feeder run."
}
