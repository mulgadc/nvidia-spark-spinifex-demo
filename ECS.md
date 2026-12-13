# ECS mode

To set up Spinifex and the `gb10` instances first, see the [NVIDIA Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10).

The pipeline runs as ECS tasks on `gb10` container instances. The tasks get the host GPU through runc and the NVIDIA container toolkit. The bucket and the RDS database are the same as in the other modes.

| Part | ECS shape |
|---|---|
| LLM | Service `<name>-llm`: Ollama, host network mode, 1 GPU, on cluster `<name>-llm` |
| Vision worker | Service `<name>-vision`: `awsvpc` mode in the private subnet, 1 GPU, task role `<name>-reader` |
| Web app | Service `<name>-web`: `awsvpc` mode in the public subnet, behind an ALB (`target_type = ip`), task role `<name>-web` |
| Results database | RDS PostgreSQL 18 (`db.t4g.micro`), in the private subnet |
| Container instances | Two `gb10.large` instances from the ECS GPU image (tags `spinifex:managed-by=ecs`, `gpu-vendor=nvidia`) |

Each task starts from a public base image (`debian:trixie-slim`, `python:3.13-slim-trixie`) and runs its script from `app/containers/`. The script installs the packages, writes the app code from the task environment, and starts the service.

## Deploy

```bash
sudo spx admin images import --name spinifex-rds-postgres-arm64
# and the ECS GPU image for arm64

cd terraform/ecs
cp terraform.tfvars.example terraform.tfvars    # then set your LAN addresses
export AWS_PROFILE=spinifex
tofu init
tofu apply
```

`gateway_url` is the Spinifex AWS gateway as the container instances see it. The ECS agent uses it.

## Check that both models use the GPU

Each task writes its start log to `/var/log/boot.log` in the container. The vision log shows `cuda:0 (NVIDIA GB10)` when YOLO runs on the GPU.

## Remove

Empty the bucket first (see "Remove" in the README), then:

```bash
tofu -chdir=terraform/ecs destroy -var-file=terraform.tfvars
```

## Known limits

- **Instance role name.** Spinifex gives task roles only to a container instance whose role is named `ecsInstanceRole`. `ecs.tf` uses that name, so only one ECS deployment can exist in an account.
- **Task DNS.** If an `awsvpc` task cannot resolve names, update Spinifex. Older versions did not give task interfaces a working resolver.
- **Upstream gateway MAC.** On a new VPC, NAT and IGW egress can hang until the router learns the upstream gateway MAC. Add a static MAC binding on the VPC gateway port if egress does not work.
- **Container logs.** The agent does not keep container output, so each task script writes `/var/log/boot.log` inside the container.
