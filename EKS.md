# EKS mode

To set up Spinifex and the `gb10` instances first, see the [NVIDIA Spark guide, step 6](https://github.com/mulgadc/spinifex/tree/dev/docs/hardware/nvidia/spark#6-run-ecs-and-eks-on-gb10).

The pipeline runs as pods on an EKS managed node group of `gb10.large` GPU nodes. The bucket and the RDS database are the same as in the other modes.

| Part | EKS shape |
|---|---|
| Cluster | `aws_eks_cluster`, version 1.32, public and private endpoint (the private endpoint is in the node subnet), access entries (`API`) |
| Nodes | Managed node group `gpu`: `node_count` `gb10.large` nodes, `ami_type = AL2023_ARM_64_NVIDIA`, 40 GiB root disk, private subnet. Each node has one `nvidia.com/gpu` |
| LLM | Deployment `ollama`, `nvidia.com/gpu: 1`, Service `ollama:11434` |
| Vision worker | Deployment `vision`. It shares the GPU of the node through `runtimeClassName: nvidia` and `NVIDIA_VISIBLE_DEVICES=all` |
| Web app | Deployment `web`, NodePort Service, Ingress (class `alb`) that the AWS Load Balancer Controller add-on turns into an internet-facing ALB |
| Results database | RDS PostgreSQL 18 (`db.t4g.micro`), in the private subnet. It accepts connections from the private subnet |
| DNS | ConfigMap `coredns-custom`: CoreDNS sends the database name to the VPC resolver `169.254.169.253` |
| Credentials | The pods use the node role. The node role has the bucket policies and the load balancer controller policy |

Spinifex taints GPU nodes `nvidia.com/gpu=present:NoSchedule`, so every pod has a toleration for it.

## Deploy

EKS has two roots. The first makes the cluster, the node group and the database. The second, `k8s`, makes the workloads with the kubernetes provider, which needs the cluster endpoint before it can plan.

```bash
sudo spx admin images import --name spinifex-rds-postgres-arm64
# and the EKS GPU node image for arm64

cd terraform/eks
cp terraform.tfvars.example terraform.tfvars    # then set your LAN addresses
export AWS_PROFILE=spinifex
tofu init && tofu apply -var-file=terraform.tfvars
cd k8s
tofu init && tofu apply
```

The `k8s` root reads `../terraform.tfstate` and gets a token with `aws eks get-token`, so run it with the same AWS profile.

## Remove

Remove the workloads first, so that the load balancer controller deletes the ALB. Then empty the bucket (see "Remove" in the README) and remove the cluster:

```bash
tofu -chdir=terraform/eks/k8s destroy
tofu -chdir=terraform/eks destroy -var-file=terraform.tfvars
```

## Known limits

- **One GPU per node.** The device plugin advertises one `nvidia.com/gpu` and does not apply a time-slicing configuration, so only one pod can request it. The vision pod gets the same GPU from the `nvidia` runtime class instead. A pod annotation `cdi.k8s.io/...` does not work: kubelet does not pass pod annotations to the container.
- **Root disk.** The CUDA wheels, the images and the model do not fit in the 20 GiB default. The node group sets `disk_size = 40`.
- **Node capacity.** A GB10 host with other instances may have room for only one `gb10.large` node. The default and the example set `node_count = 1`.
- **Private endpoint subnet.** The nodes cannot reach a private endpoint in a different subnet. The cluster uses only the node subnet, so the endpoint is in the same subnet as the nodes.
- **Node resolver.** The nodes use public DNS servers, so CoreDNS cannot resolve a name that only the VPC resolver knows. The `k8s` root adds the `coredns-custom` ConfigMap that forwards the database name to the VPC resolver, and restarts CoreDNS.
- **GPU taint.** Pods without the toleration, for example metrics-server, stay Pending on a cluster with only GPU nodes. A namespace can then stay `Terminating` when you remove the workloads.
- **Upstream gateway MAC.** Only on Spinifex releases without the nexthop MAC fix (mulgadc/spinifex#2167): on a new VPC, NAT egress can hang until the router learns the upstream gateway MAC. The symptom is that the node pods stay in `ContainerCreating`, because the node cannot pull the pause image. Add a static MAC binding on the VPC gateway port on the Spinifex host:

  ```bash
  ping -c 1 <lan-gateway-ip>
  ip neigh show <lan-gateway-ip>      # gives the gateway MAC
  sudo ovn-nbctl static-mac-binding-add gw-<vpc-id> <lan-gateway-ip> <gateway-mac>
  ```
