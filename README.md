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
| **EC2** | One instance for each service (LLM, vision, web). cloud-init installs each service as a systemd unit. | You want the simplest model. You can SSH to each part. | Low | [EC2.md](EC2.md) | [Spark guide, step 4](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#4-launch-gb10-instances-and-a-t4g-instance) |
| **ECS** | ECS tasks on two `gb10.large` container instances. The GPU tasks use the host GPU through runc. The web task is behind an ALB. | You want managed containers without Kubernetes. | Medium | [ECS.md](ECS.md) | [Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10) |
| **EKS** | Pods on a managed node group of `gb10.large` nodes. The web app is behind an ALB from the AWS Load Balancer Controller. | You use Kubernetes, or you want to learn the advanced path. | High | [EKS.md](EKS.md) | [Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10) |

All three modes use the same VPC layout, the same S3 bucket and policies, and the same RDS PostgreSQL database (`db.t4g.micro`). Each mode has its own OpenTofu root and its own state, so you can deploy two modes next to each other if the Spark has capacity.

```
app/
  vision/worker.py     the vision worker (all modes)
  web/app.py           the web app (all modes)
  feeder/feed.sh       uploads more images, like a camera (all modes)
  cloud-init/          installs the services on EC2 instances
  containers/          starts the services in ECS tasks and EKS pods
terraform/
  modules/             network, storage (S3 and IAM policies), database (RDS)
  ec2/  ecs/  eks/     one root for each mode; eks/k8s/ is the second EKS stage
tests/e2e.sh           deploys a mode, feeds sample images, checks the results, removes it
```

## Images to import

| Use | Image |
|---|---|
| RDS PostgreSQL (all modes) | `spinifex-rds-postgres-arm64` (`spx admin images import --name spinifex-rds-postgres-arm64`) |
| EC2 instances | Debian 13 arm64 (`spx admin images import --name debian-13-arm64`) |
| ECS container instances | The ECS GPU image for arm64 (tags `spinifex:managed-by=ecs`, `gpu-vendor=nvidia`) |
| EKS nodes | The EKS GPU node image for arm64 (`ami_type = AL2023_ARM_64_NVIDIA`) |

The `gb10` instances use the host NVIDIA driver. No image has a driver.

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

The deploy uploads the 50 sample images from `images/` to the bucket, so the web app shows results as soon as the vision worker starts. That takes a few minutes after the apply, while the worker installs its packages. Open the web app (use `ecs` or `eks/k8s` for the other modes; the EKS output is `ingress_hostname`):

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
- Ultralytics YOLO is AGPL-3.0. The vision worker installs it with `pip` and does not copy its code.
- NVIDIA Nemotron 3 Nano 4B: [NVIDIA Open Model License](https://huggingface.co/nvidia/NVIDIA-Nemotron-3-Nano-4B-BF16). The GGUF file is downloaded at boot from [unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF](https://huggingface.co/unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF).
- Ollama: MIT.
- Sample images: public domain or CC0, from Wikimedia Commons. See [images/ATTRIBUTION.md](images/ATTRIBUTION.md).
