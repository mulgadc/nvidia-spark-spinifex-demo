# The workloads on the EKS cluster of the parent root: ollama and vision share
# the node's GPU (ollama requests it, vision uses the nvidia runtime class), and
# web is behind an ALB. Every pod tolerates the GPU taint. Apply the parent first.

terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "5.100.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "3.2.1"
    }
  }
}

variable "spinifex_endpoint" {
  type    = string
  default = "https://127.0.0.1:9999"
}

data "terraform_remote_state" "infra" {
  backend = "local"
  config = {
    path = "../terraform.tfstate"
  }
}

locals {
  infra = data.terraform_remote_state.infra.outputs
  ns    = local.infra.namespace

  # Each container decodes its boot script from BOOT and runs it.
  boot_cmd = ["sh", "-c", "printf '%s' \"$BOOT\" | base64 -d | gunzip > /boot.sh && exec sh /boot.sh"]
  boot     = { for f in ["llm", "vision", "web"] : f => base64gzip(file("${path.module}/../../../app/containers/${f}.sh")) }

  gpu_toleration = {
    key      = "nvidia.com/gpu"
    operator = "Equal"
    value    = "present"
    effect   = "NoSchedule"
  }
}

provider "aws" {
  region = local.infra.region
  endpoints {
    eks = var.spinifex_endpoint
    sts = var.spinifex_endpoint
  }
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
  skip_credentials_validation = true
}

data "aws_eks_cluster" "main" {
  name = local.infra.cluster_name
}

provider "kubernetes" {
  host                   = data.aws_eks_cluster.main.endpoint
  cluster_ca_certificate = base64decode(data.aws_eks_cluster.main.certificate_authority[0].data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", local.infra.cluster_name, "--region", local.infra.region]
  }
}

resource "kubernetes_namespace_v1" "spark" {
  metadata {
    name = local.ns
  }
}

resource "kubernetes_secret_v1" "app" {
  metadata {
    name      = "app-env"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
  }
  data = {
    CA_B64        = base64encode(local.infra.trust_pem)
    BUCKET        = local.infra.bucket
    S3_ENDPOINT   = local.infra.s3_url
    CA_BUNDLE     = "/etc/ssl/certs/ca-certificates.crt"
    AWS_CA_BUNDLE = "/etc/ssl/certs/ca-certificates.crt"
    AWS_REGION    = local.infra.region
    DB_HOST       = local.infra.db_host
    DB_NAME       = "spark"
    DB_USER       = "spark"
    DB_PASSWORD   = local.infra.db_password
    LLM_URL       = "http://ollama.${local.ns}.svc.cluster.local:11434"
    LLM_MODEL     = local.infra.llm_model
  }
}

# --- LLM -----------------------------------------------------------------------

resource "kubernetes_deployment_v1" "ollama" {
  metadata {
    name      = "ollama"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
  }
  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "ollama" }
    }
    template {
      metadata {
        labels = { app = "ollama" }
      }
      spec {
        toleration {
          key      = local.gpu_toleration.key
          operator = local.gpu_toleration.operator
          value    = local.gpu_toleration.value
          effect   = local.gpu_toleration.effect
        }
        container {
          name    = "ollama"
          image   = "docker.io/library/debian:trixie-slim"
          command = local.boot_cmd
          env {
            name  = "BOOT"
            value = local.boot["llm"]
          }
          env {
            name  = "OLLAMA_VERSION"
            value = "v0.40.21"
          }
          env {
            name  = "OLLAMA_SHA256"
            value = "3c1ea88ea926ff2996ded5d2062a4fca3cccde198b2b3997603b10d121a8be67"
          }
          env {
            name  = "LLM_MODEL"
            value = local.infra.llm_model
          }
          port {
            container_port = 11434
          }
          resources {
            requests = { cpu = "250m", memory = "3Gi", "nvidia.com/gpu" = "1" }
            limits   = { memory = "5Gi", "nvidia.com/gpu" = "1" }
          }
        }
      }
    }
  }
  wait_for_rollout = false
}

resource "kubernetes_service_v1" "ollama" {
  metadata {
    name      = "ollama"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
  }
  spec {
    selector = { app = "ollama" }
    port {
      port        = 11434
      target_port = 11434
    }
  }
}

# --- Vision worker -----------------------------------------------------------------

resource "kubernetes_deployment_v1" "vision" {
  metadata {
    name      = "vision"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
  }
  spec {
    replicas = 1
    strategy {
      type = "Recreate"
    }
    selector {
      match_labels = { app = "vision" }
    }
    template {
      metadata {
        labels = { app = "vision" }
      }
      spec {
        runtime_class_name = "nvidia"
        toleration {
          key      = local.gpu_toleration.key
          operator = local.gpu_toleration.operator
          value    = local.gpu_toleration.value
          effect   = local.gpu_toleration.effect
        }
        container {
          name    = "vision"
          image   = "docker.io/library/python:3.13-slim-trixie"
          command = local.boot_cmd
          env {
            name  = "NVIDIA_VISIBLE_DEVICES"
            value = "all"
          }
          env {
            name  = "NVIDIA_DRIVER_CAPABILITIES"
            value = "compute,utility"
          }
          env_from {
            secret_ref {
              name = kubernetes_secret_v1.app.metadata[0].name
            }
          }
          env {
            name  = "BOOT"
            value = local.boot["vision"]
          }
          env {
            name  = "WORKER_PY"
            value = base64gzip(file("${path.module}/../../../app/vision/worker.py"))
          }
          env {
            name  = "YOLO_MODEL"
            value = local.infra.yolo_model
          }
          env {
            name  = "YOLO_CONFIG_DIR"
            value = "/app/.config"
          }
          resources {
            requests = { cpu = "250m", memory = "2Gi" }
            limits   = { memory = "4Gi" }
          }
        }
      }
    }
  }
  wait_for_rollout = false
}

# --- Web app -------------------------------------------------------------------------

resource "kubernetes_deployment_v1" "web" {
  metadata {
    name      = "web"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
  }
  spec {
    replicas = 1
    selector {
      match_labels = { app = "web" }
    }
    template {
      metadata {
        labels = { app = "web" }
      }
      spec {
        toleration {
          key      = local.gpu_toleration.key
          operator = local.gpu_toleration.operator
          value    = local.gpu_toleration.value
          effect   = local.gpu_toleration.effect
        }
        container {
          name    = "web"
          image   = "docker.io/library/python:3.13-slim-trixie"
          command = local.boot_cmd
          env_from {
            secret_ref {
              name = kubernetes_secret_v1.app.metadata[0].name
            }
          }
          env {
            name  = "BOOT"
            value = local.boot["web"]
          }
          env {
            name  = "APP_PY"
            value = base64gzip(file("${path.module}/../../../app/web/app.py"))
          }
          port {
            container_port = 80
          }
          readiness_probe {
            http_get {
              path = "/"
              port = 80
            }
            period_seconds = 10
          }
          resources {
            requests = { cpu = "100m", memory = "256Mi" }
            limits   = { memory = "768Mi" }
          }
        }
      }
    }
  }
  wait_for_rollout = false
}

resource "kubernetes_service_v1" "web" {
  metadata {
    name      = "web"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
  }
  spec {
    type     = "NodePort"
    selector = { app = "web" }
    port {
      port        = 80
      target_port = 80
    }
  }
}

# The AWS Load Balancer Controller makes an internet-facing ALB for this Ingress.
resource "kubernetes_ingress_v1" "web" {
  metadata {
    name      = "web"
    namespace = kubernetes_namespace_v1.spark.metadata[0].name
    annotations = {
      "alb.ingress.kubernetes.io/scheme"           = "internet-facing"
      "alb.ingress.kubernetes.io/target-type"      = "instance"
      "alb.ingress.kubernetes.io/healthcheck-path" = "/"
      "alb.ingress.kubernetes.io/inbound-cidrs"    = local.infra.operator_cidr
    }
  }
  spec {
    ingress_class_name = "alb"
    rule {
      http {
        path {
          path      = "/"
          path_type = "Prefix"
          backend {
            service {
              name = kubernetes_service_v1.web.metadata[0].name
              port {
                number = 80
              }
            }
          }
        }
      }
    }
  }
}

output "ingress_hostname" {
  value = try(kubernetes_ingress_v1.web.status[0].load_balancer[0].ingress[0].hostname, "")
}
