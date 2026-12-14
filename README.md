# Spinifex on NVIDIA DGX Spark: a GPU image pipeline with S3, RDS and a web app

This workbook deploys a small image pipeline on one [NVIDIA DGX Spark](https://www.nvidia.com/en-us/products/workstations/dgx-spark/) (GB10) that runs [Spinifex](https://github.com/mulgadc/spinifex), with OpenTofu and the AWS provider. Everything runs on the one box, through the AWS APIs.

![The Latest page of the web app: photos, each with its scene type, time and the objects found](docs/web-app.jpg)

**It needs Spinifex in `pool` mode** (the NAT gateway and the public addresses come from the external pool). See the [NVIDIA Spark guide](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark) for the install.

![Architecture of the demo](docs/architecture.svg)

The images live in S3. The feeder (like a camera) and the web app's Upload page put each image in the bucket under `captures/`. The vision worker runs YOLO on the GPU, sends the labels to the LLM, and stores the result in RDS PostgreSQL. The web app shows the results.

## Choose how to deploy

The app is the same in each mode. Only the compute changes.

| Mode | How the app runs | Choose it when | Effort | Workbook | Spinifex setup |
|---|---|---|---|---|---|
| **EC2** | One instance for each service (LLM, vision, web), from the demo AMI. Each service is a systemd unit; no containers. | You want the simplest model. You can SSH to each part. | Low | [EC2.md](EC2.md) | [Spark guide, step 4](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#4-launch-gb10-instances-and-a-t4g-instance) |
| **ECS** | ECS tasks from the app images on two `gb10.large` container instances. The GPU tasks use the host GPU through runc. The web task is behind an ALB. | You want managed containers without Kubernetes. | Medium | [ECS.md](ECS.md) | [Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10) |
| **EKS** | Pods from the app images on a managed node group of `gb10.large` nodes. The web app is behind an ALB from the AWS Load Balancer Controller. | You use Kubernetes, or you want to learn the advanced path. | High | [EKS.md](EKS.md) | [Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10) |

All three modes use the same VPC layout, the same S3 bucket and policies, and the same RDS PostgreSQL database (`db.t4g.micro`). Each mode has its own OpenTofu root and its own state, so you can deploy two modes next to each other if the Spark has capacity.

```
app/
  vision/worker.py     the vision worker (all modes)
  web/app.py           the web app (all modes)
  feeder/feed.sh       uploads more images, like a camera (all modes)
  install/             installs each service; the AMI and the images both use it
  cloud-init/          configures the services on EC2 instances
ami/build.sh           builds the demo AMI for EC2 (make ami)
containers/            the app images for ECS and EKS (make images, .github/workflows/images.yml)
terraform/
  modules/             network, storage (S3 and IAM policies), database (RDS)
  ec2/  ecs/  eks/     one root for each mode; eks/k8s/ is the second EKS stage
tests/e2e.sh           deploys a mode, feeds sample images, checks the results, removes it
```

## Images to import

| Use | Image |
|---|---|
| RDS PostgreSQL (all modes) | `spinifex-rds-postgres-arm64` (`spx admin images import --name spinifex-rds-postgres-arm64`) |
| EC2 instances | The demo AMI `spark-demo-v1-arm64` (see [EC2.md](EC2.md#import-the-demo-ami)) |
| ECS container instances | `spinifex-ecs-node-gpu-arm64` (`spx admin images import --name spinifex-ecs-node-gpu-arm64`) |
| EKS nodes | `spinifex-eks-node-gpu-arm64` for the GPU nodes and `spinifex-eks-node-arm64` for the control plane (`spx admin images import --name <image>`) |

The `gb10` instances use the host NVIDIA driver. No image has a driver. The ECS and EKS images are in the `spx` image catalog of Spinifex dev builds from 2026-12-14 and of the releases after v1.27.0.

ECS and EKS pull the app images from GHCR: `ghcr.io/mulgadc/spark-demo-llm`, `-vision` and `-web`. They hold the packages and the models, so a task starts without an install.

## Prebuilt or built from source

| | Prebuilt (recommended, the default) | Built from source |
|---|---|---|
| EC2 | Download the demo AMI and import it ([EC2.md](EC2.md#import-the-demo-ami)) | `make ami`, then import `build/spark-demo-<version>-arm64.qcow2` with the same command |
| ECS, EKS | Nothing to do: the tasks and pods pull `ghcr.io/mulgadc/spark-demo-*` | `make images`, push them to a registry that the instances can reach, and set `image_repository` |

The AMI and the images hold the app code, and both run the same scripts from `app/install/`, with the versions in `app/install/versions.env`. Build from source when you change the app, a version or a model.

### Build the AMI

On an arm64 host with KVM and libguestfs (the Spark works):

```bash
make ami VERSION=v2
sudo spx admin images import --file build/spark-demo-v2-arm64.qcow2 --checksum build/spark-demo-v2-arm64.qcow2.sha256 \
  --distro debian --version 13 --arch arm64 --boot-mode uefi --ami-name spark-demo-v2-arm64
```

Then set `ami_name = "spark-demo-v2-arm64"` in `terraform/ec2/terraform.tfvars`.

### Build the images

```bash
make images VERSION=v2
```

Push them to a registry that the container instances and nodes can pull from without credentials, for example your own GHCR namespace (make each package public after the first push):

```bash
docker login ghcr.io
make push-images VERSION=v2 REGISTRY=ghcr.io/<you>/spark-demo
```

Then set `image_repository = "ghcr.io/<you>/spark-demo"` and `image_tag = "v2"`.

ECS and EKS can also pull from Spinifex ECR, as on AWS: create the repositories `spark-demo-llm`, `-vision` and `-web`, log Docker in with `aws ecr get-login-password`, push, and set `image_repository = "<gateway host:port>/spark-demo"`. The container instances and the EKS nodes pull with their instance role and need no image pull secret. The maintainers publish the prebuilt images with the `images` workflow (`.github/workflows/images.yml`) and the AMI with `make ami`.

## Deploy

On the Spark (or any host that reaches its endpoints), with the `spinifex` AWS profile. Replace `ec2` with `ecs` or `eks` for the other modes, and read the guide of the mode first.

```bash
git clone https://github.com/mulgadc/nvidia-spark-spinifex-demo
cd nvidia-spark-spinifex-demo/terraform/ec2
cp terraform.tfvars.example terraform.tfvars    # then set your LAN addresses
export AWS_PROFILE=spinifex
tofu init
tofu apply
```

## Open the web app

The deploy uploads the 50 sample images from `images/` to the bucket, so the web app shows results as soon as the vision worker starts. That takes a few minutes after the apply, while the services start and the GPU kernels compile. Open the web app (use `ecs` or `eks/k8s` for the other modes; the EKS output is `ingress_hostname`):

```bash
tofu -chdir=terraform/ec2 output web_url
```

To leave out the samples, set `preload_samples = false`.

To send more images, like a camera, run the feeder from the top of the repository. It uploads the sample images again under new names, one every 5 seconds:

```bash
app/feeder/feed.sh "$(tofu -chdir=terraform/ec2 output -raw bucket)" --interval 5
```

To try your own image, open **Upload** in the web app: JPEG (including phone photos) or PNG, up to 10 MB and 40 megapixels. It goes through the same pipeline as the feeder. The web app has no login; it is a demo, open only to `operator_cidr`.

## GPU memory budget

The CPU and the GPU share the Spark's memory, and GPU memory is not limited for each instance (see "Shared memory" in the guide). The EC2 mode uses (`nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv` on the Spark):

| Model | Instance | GPU memory |
|---|---|---|
| YOLO11n (PyTorch) | `gb10.small` | 337 MiB |
| Nemotron 3 Nano 4B, Q4_K_M, 4096-token context (Ollama) | `gb10.large` | 2,949 MiB |
| **Total** | | **about 3.2 GiB** of the Spark's 128 GB |

## Test a mode

`tests/e2e.sh` tests one or more modes from start to end. For each mode it deploys a copy of the workbook under a separate name, waits for the 50 preloaded samples, feeds more images with `app/feeder/feed.sh`, and checks on the web app that every image was processed, with a scene from the LLM and the GPU and LLM timings. Then it removes the deployment. Its state is in a work directory, so it does not touch a deployment in your checkout.

```bash
export AWS_PROFILE=spinifex
TFVARS=$PWD/my.tfvars tests/e2e.sh ec2 ecs eks
```

`TFVARS` needs `predastore_host`, `operator_cidr` and, for ECS, `gateway_url`. `COUNT` sets the number of images (default 5), and `KEEP=1` leaves the deployment up. The output uses `go test -v` markers, so a nightly job can turn it into a JUnit report with `go-junit-report`.

## Remove

OpenTofu does not delete a bucket that has objects in it, so it never deletes images on its own. Removing the demo deletes every image in the bucket, **including the uploads**. Copy the ones you want to keep first:

```bash
bucket=$(tofu -chdir=terraform/ec2 output -raw bucket)
aws s3 sync "s3://$bucket/captures/" ./captures-backup/    # optional: keep a copy
aws s3 rm "s3://$bucket" --recursive                        # deletes every image
```

Then remove the resources as the guide of the mode tells you. EKS has two stages, and you remove `k8s` first.

## Licences

- The code in this repository: Apache-2.0.
- Ultralytics YOLO is AGPL-3.0. The demo AMI and the vision image include the unmodified `ultralytics` package from PyPI; its source is at [ultralytics/ultralytics](https://github.com/ultralytics/ultralytics).
- NVIDIA Nemotron 3 Nano 4B: [NVIDIA Open Model License](https://huggingface.co/nvidia/NVIDIA-Nemotron-3-Nano-4B-BF16). The demo AMI and the LLM image include the GGUF file from [unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF](https://huggingface.co/unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF).
- Ollama: MIT.
- Sample images: public domain or CC0, from Wikimedia Commons. See [images/ATTRIBUTION.md](images/ATTRIBUTION.md).
