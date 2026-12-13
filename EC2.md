# EC2 mode

To set up Spinifex and the `gb10` instances first, see the [NVIDIA Spark guide, step 4](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#4-launch-gb10-instances-and-a-t4g-instance).

The first version of the demo. Each service runs on its own instance, and cloud-init installs it as a systemd unit.

| Part | Where | What |
|---|---|---|
| Feeder | your workstation | `app/feeder/feed.sh` uploads the sample images to `s3://<bucket>/captures/<date>/<time>-<random>-<name>` |
| Vision worker | `gb10.small`, private subnet | Ultralytics YOLO11n on the GPU (PyTorch with CUDA). It sends the labels to the LLM and stores the result |
| LLM | `gb10.large`, private subnet | [Ollama](https://github.com/ollama/ollama) (the prebuilt `linux-arm64` release, nothing to compile) serving NVIDIA Nemotron 3 Nano 4B (4-bit GGUF) on an OpenAI-compatible API |
| Results | RDS PostgreSQL 18, `db.t4g.micro` | One table, `results` |
| Web app | `t4g.small`, public subnet | Flask: the latest results; a detail page with a box and confidence for each object above 40%, and a chat that asks the LLM about the scene; an archive that searches by date and label, shows each image once, and draws the boxes of the label you search for (each object links to it); an Upload page; an Architecture page |

The private subnet reaches the internet through a NAT gateway, to download packages and model weights. The instances use S3 with credentials from their instance profile; nothing writes keys into user data. The vision worker can only read `captures/`; the web app can also write uploads to `captures/`.

## Deploy

```bash
sudo spx admin images import --name debian-13-arm64
sudo spx admin images import --name spinifex-rds-postgres-arm64

cd terraform/ec2
cp terraform.tfvars.example terraform.tfvars    # then set your LAN addresses
export AWS_PROFILE=spinifex
tofu init
tofu apply
```

`tofu apply` returns when the resources exist. The instances then install their software: the web app is ready in about a minute, and the vision worker and the LLM in about 5 minutes. They download PyTorch, Ollama and the models, and the vision worker then sends one image through both models, so the GPU kernels are compiled before the first real image arrives.

From another computer, forward a port through the Spark:

```bash
ssh -L 8080:<web_public_ip>:80 <user>@<spark>
# then open http://localhost:8080/
```

## Check that both models use the GPU

```bash
$(tofu -chdir=terraform/ec2 output -raw ssh_vision) journalctl -u spark-vision | grep inference
$(tofu -chdir=terraform/ec2 output -raw ssh_llm) journalctl -u ollama | grep -i offloaded
$(tofu -chdir=terraform/ec2 output -raw ssh_llm) ollama ps     # PROCESSOR: 100% GPU
```

## Remove

Empty the bucket first (see "Remove" in the README), then:

```bash
tofu -chdir=terraform/ec2 destroy -var-file=terraform.tfvars
```

## Move a deployment from the single-root layout

Before this layout, the EC2 root was `terraform/`. To keep a deployment from that layout, move its state into the new root. `moved.tf` maps each resource to its new address, so the next plan moves the resources and changes nothing:

```bash
mv terraform/terraform.tfstate terraform/terraform.tfvars terraform/spark-demo.pem terraform/ec2/
cd terraform/ec2 && tofu init && tofu plan -var-file=terraform.tfvars
```

The plan shows the moves. It also shows an in-place update of `site/architecture.svg`, because the path of the file changed; the content is the same.
