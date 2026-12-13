# ECS mode

To set up Spinifex and the `gb10` instances first, see the [NVIDIA Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10).

The pipeline runs as ECS tasks on `gb10` container instances. The tasks get the host GPU through runc and the NVIDIA container toolkit. The bucket and the RDS database are the same as in the other modes.

| Part | ECS shape |
|---|---|
| LLM | Service `<name>-llm`: Ollama, host network mode, 1 GPU, on cluster `<name>-llm` |
| Vision worker | Service `<name>-vision`: host network mode on the app instance, 1 GPU, task role `<name>-reader` |
| Web app | Service `<name>-web`: host network mode on the app instance, port 80, behind an ALB (the target is the app instance address), task role `<name>-web` |
| Results database | RDS PostgreSQL 18 (`db.t4g.micro`), in the private subnet |
| Container instances | Two `gb10.large` instances from the ECS GPU image (tags `spinifex:managed-by=ecs`, `gpu-vendor=nvidia`) |

Each task runs an app image from GHCR (`ghcr.io/mulgadc/spark-demo-llm`, `-vision`, `-web`, tag `image_tag`). The images hold the packages, the models and the app code; the task environment holds only the configuration. To use your own registry, for example ECR, copy the images there and set `image_repository`.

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

Each result page in the web app shows the GPU time of YOLO and the LLM time.

## Remove

Empty the bucket first (see "Remove" in the README), then:

```bash
tofu -chdir=terraform/ecs destroy -var-file=terraform.tfvars
```

## Known limits

- **Instance role name.** Spinifex gives task roles only to a container instance whose role is named `ecsInstanceRole`. `ecs.tf` uses that name, so only one ECS deployment can exist in an account.
- **Host networking.** On Spinifex, an `awsvpc` task on a `gb10` instance cannot resolve names yet, so every task uses host networking. The tasks share the security group of their instance, and the load balancer targets the app instance address.
- **Upstream gateway MAC.** Only on Spinifex releases without the nexthop MAC fix (mulgadc/spinifex#2167): on a new VPC, NAT and IGW egress can hang until the router learns the upstream gateway MAC. Add a static MAC binding on the VPC gateway port on the Spinifex host if egress does not work:

  ```bash
  ping -c 1 <lan-gateway-ip>
  ip neigh show <lan-gateway-ip>      # gives the gateway MAC
  sudo ovn-nbctl static-mac-binding-add gw-<vpc-id> <lan-gateway-ip> <gateway-mac>
  ```
- **Container logs.** The agent does not keep container output. Check the results in the web app.
