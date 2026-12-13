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
  description = "The Spinifex CA. The pods trust it for S3 and RDS TLS."
}

variable "operator_cidr" {
  type        = string
  default     = "0.0.0.0/0"
  description = "Addresses allowed to open the web app (port 80) and the cluster API. Set it to your LAN, for example 192.168.86.0/24."
}

variable "k8s_version" {
  type    = string
  default = "1.32"
}

variable "node_instance_type" {
  type        = string
  default     = "gb10.large"
  description = "GPU node type. The scheduler places the LLM, the vision worker and the web app on the nodes."
}

variable "node_count" {
  type    = number
  default = 2
}

variable "namespace" {
  type    = string
  default = "spark"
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

variable "image_repository" {
  type        = string
  default     = "ghcr.io/mulgadc/spark-demo"
  description = "Prefix of the app images: <prefix>-llm, <prefix>-vision and <prefix>-web."
}

variable "image_tag" {
  type        = string
  default     = "v1"
  description = "Tag of the app images (make images VERSION=<tag>)."
}

variable "llm_model" {
  type        = string
  default     = "hf.co/unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF:Q4_K_M"
  description = "Model in the LLM image. Change it only together with app/install/versions.env."
}

variable "preload_samples" {
  type        = bool
  default     = true
  description = "Upload the 50 sample images at deploy, so the web app shows results without a feeder run."
}
