# Spinifex on NVIDIA DGX Spark: a GPU image pipeline with S3, RDS and a web app

This workbook deploys a small image pipeline on one [NVIDIA DGX Spark](https://www.nvidia.com/en-us/products/workstations/dgx-spark/) (GB10) that runs [Spinifex](https://github.com/mulgadc/spinifex), with OpenTofu and the AWS provider. Everything runs on the one box, through the AWS APIs.

![The Latest page of the web app: street and market photos, each with its scene type, time and the objects found](docs/web-app.jpg)

**It needs Spinifex in `pool` mode** (the NAT gateway and the public address of the web app come from the external pool). See the [NVIDIA Spark guide](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark) for the install.

![Architecture of the demo](docs/architecture.svg)

The images live in S3. The feeder (like a camera) and the web app's Upload page put each image in the bucket under `captures/`; the vision worker ingests new images from there, and the web app reads them from there.

| Part | Where | What |
|---|---|---|
| Feeder | your workstation | `app/feeder/feed.sh` uploads the sample images to `s3://<bucket>/captures/<date>/<time>-<random>-<name>` |
| Vision worker | `gb10.small`, private subnet | Ultralytics YOLO11n on the GPU (PyTorch with CUDA). It sends the labels to the LLM and stores the result |
| LLM | `gb10.large`, private subnet | [Ollama](https://github.com/ollama/ollama) (the prebuilt `linux-arm64` release, nothing to compile) serving NVIDIA Nemotron 3 Nano 4B (4-bit GGUF) on an OpenAI-compatible API |
| Results | RDS PostgreSQL 18, `db.t4g.micro` | One table, `results` |
| Web app | `t4g.small`, public subnet | Flask: the latest results; a detail page with a box and confidence for each object above 40%, and a chat that asks the LLM about the scene; an archive that searches by date and label, shows each image once, and draws the boxes of the label you search for (each object links to it); an Upload page; an Architecture page |

The private subnet reaches the internet through a NAT gateway, to download packages and model weights. The instances use S3 with credentials from their instance profile; nothing writes keys into user data. The vision worker can only read `captures/`; the web app can also write uploads to `captures/`.

## Images used

| Use | Image |
|---|---|
| All three instances | Debian 13 arm64 (`spx admin images import --name debian-13-arm64`, AMI name `ami-debian-13-arm64`). The `gb10` instances use the host NVIDIA driver; the image has no driver |
| RDS PostgreSQL | `spinifex-rds-postgres-arm64` (`spx admin images import --name spinifex-rds-postgres-arm64`), chosen by RDS for the `db.t4g` class |

## GPU memory budget

The CPU and the GPU share the Spark's memory, and GPU memory is not limited for each instance (see "Shared memory" in the guide). This demo uses (`nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv` on the Spark):

| Model | Instance | GPU memory |
|---|---|---|
| YOLO11n (PyTorch) | `gb10.small` | 337 MiB |
| Nemotron 3 Nano 4B, Q4_K_M, 4096-token context (Ollama) | `gb10.large` | 2,949 MiB |
| **Total** | | **about 3.2 GiB** of the Spark's 128 GB |

## Deploy

On the Spark (or any host that reaches its endpoints), with the `spinifex` AWS profile:

```bash
sudo spx admin images import --name debian-13-arm64
sudo spx admin images import --name spinifex-rds-postgres-arm64

git clone https://github.com/mulgadc/nvidia-spark-spinifex-demo
cd nvidia-spark-spinifex-demo/terraform
cat > terraform.tfvars <<'EOF'
predastore_host = "192.168.86.101:8443"   # the Spark's LAN address
operator_cidr   = "192.168.86.0/24"       # who may open the web app
EOF
export AWS_PROFILE=spinifex
tofu init
tofu apply
```

`tofu apply` returns when the resources exist. The instances then install their software: the web app is ready in about a minute, and the vision worker and the LLM in about 5 minutes. They download PyTorch, Ollama and the models, and the vision worker then sends one image through both models, so the GPU kernels are compiled before the first real image arrives.

## Feed images and open the web app

```bash
cd ..
app/feeder/feed.sh "$(tofu -chdir=terraform output -raw bucket)" --interval 5
tofu -chdir=terraform output web_url
```

To try your own image, open **Upload** in the web app: JPEG (including phone photos) or PNG, up to 10 MB and 40 megapixels. It goes through the same pipeline as the feeder, and the page opens the result when it is ready (a few seconds). The web app has no login; it is a demo, open only to `operator_cidr`.

From another computer, forward a port through the Spark:

```bash
ssh -L 8080:<web_public_ip>:80 <user>@<spark>
# then open http://localhost:8080/
```

## Check that both models use the GPU

```bash
$(tofu -chdir=terraform output -raw ssh_vision) journalctl -u spark-vision | grep inference
$(tofu -chdir=terraform output -raw ssh_llm) journalctl -u ollama | grep -i offloaded
$(tofu -chdir=terraform output -raw ssh_llm) ollama ps     # PROCESSOR: 100% GPU
```

## Remove

OpenTofu does not delete a bucket that has objects in it, so it never deletes images on its own. Removing the demo deletes every image in the bucket, **including the uploads**. Copy the ones you want to keep first:

```bash
bucket=$(tofu -chdir=terraform output -raw bucket)
aws s3 sync "s3://$bucket/captures/" ./captures-backup/    # optional: keep a copy
aws s3 rm "s3://$bucket" --recursive                        # deletes every image
tofu -chdir=terraform destroy
```

## Licences

- The code in this repository: Apache-2.0.
- Ultralytics YOLO is AGPL-3.0. The vision worker installs it with `pip` and does not copy its code.
- NVIDIA Nemotron 3 Nano 4B: [NVIDIA Open Model License](https://huggingface.co/nvidia/NVIDIA-Nemotron-3-Nano-4B-BF16). The GGUF file is downloaded at boot from [unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF](https://huggingface.co/unsloth/NVIDIA-Nemotron-3-Nano-4B-GGUF).
- Ollama: MIT.
- Sample images: public domain or CC0, from Wikimedia Commons. See [images/ATTRIBUTION.md](images/ATTRIBUTION.md).
