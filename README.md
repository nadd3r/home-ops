<div align="center">

<!-- TODO: optional logo, e.g. <img src="..." align="center" width="144px" height="144px"/> -->

### My Home Operations Repository

_... managed with Flux, Renovate, and GitHub Actions_

</div>

<div align="center">

[![Talos](https://img.shields.io/badge/Talos-v1.14-blue?logo=talos&logoColor=white)](https://talos.dev)&nbsp;&nbsp;
[![Flux](https://img.shields.io/badge/Flux-v2.10-blue?logo=flux&logoColor=white)](https://fluxcd.io)&nbsp;&nbsp;
[![Renovate](https://img.shields.io/badge/renovate-enabled-blue?logo=renovate)](https://github.com/renovatebot/renovate)&nbsp;&nbsp;
[![CI](https://github.com/nadd3r/home-ops/actions/workflows/ci.yaml/badge.svg)](https://github.com/nadd3r/home-ops/actions/workflows/ci.yaml)

<!-- TODO: once kromgo is deployed, swap the static version badges above for live ones and add a stats row (age, uptime, nodes, pods, CPU, memory, alerts). -->

</div>

---

## Overview

This is a mono repository for my home infrastructure and Kubernetes clusters. I try to follow Infrastructure as Code (IaC) and GitOps practices, using tools like [Talos](https://talos.dev), [Kubernetes](https://kubernetes.io), [Flux](https://fluxcd.io), [Renovate](https://github.com/renovatebot/renovate), and [GitHub Actions](https://github.com/features/actions).

It began as a fork of [onedr0p/cluster-template](https://github.com/onedr0p/cluster-template) and was reshaped to run several clusters from one repository, following the [Flux multi-cluster example](https://github.com/fluxcd/flux2-kustomize-helm-example).

---

## Clusters

| Cluster      | Purpose                                  | Nodes                     |
| ------------ | ---------------------------------------- | ------------------------- |
| `production` | Runs everything I depend on day to day   | 3 control plane, 4 worker |
| `testing`    | Virtual cluster for trying changes first | 3 control plane           |

Both clusters run [Talos Linux](https://talos.dev). Machine configs are built by [topf](https://postfinance.github.io/topf/) from `talos/<cluster>/topf.yaml` and the patches next to it (see [talos/production/README.md](talos/production/README.md)).

---

## Kubernetes

### Core Components

- **Networking:** [cilium](https://github.com/cilium/cilium) as the CNI, [envoy-gateway](https://github.com/envoyproxy/gateway) for Gateway API routing, [cloudflared](https://github.com/cloudflare/cloudflared) for the Cloudflare tunnel, and [external-dns](https://github.com/kubernetes-sigs/external-dns) for Cloudflare and Pi-hole records.
- **Security:** [cert-manager](https://github.com/cert-manager/cert-manager) for certificates, [external-secrets](https://github.com/external-secrets/external-secrets) backed by [OpenBao](https://github.com/openbao/openbao) for runtime secrets, and [sops](https://github.com/getsops/sops) for secrets kept in Git.
- **Storage:** [rook](https://github.com/rook/rook) for Ceph block storage, [local-path-provisioner](https://github.com/rancher/local-path-provisioner) for node-local volumes, [kopiur](https://github.com/home-operations/kopiur) for backups, and [spegel](https://github.com/spegel-org/spegel) as a cluster-local image mirror.
- **Databases:** [cloudnative-pg](https://github.com/cloudnative-pg/cloudnative-pg) for PostgreSQL and [dragonfly](https://github.com/dragonflydb/dragonfly) for Redis-compatible caches.
- **Observability:** [kube-prometheus-stack](https://github.com/prometheus-community/helm-charts), [loki](https://github.com/grafana/loki), [alloy](https://github.com/grafana/alloy), [grafana-operator](https://github.com/grafana/grafana-operator), and [gatus](https://github.com/TwiN/gatus).
- **Upgrades:** [tuppr](https://github.com/home-operations/tuppr) for Talos and Kubernetes upgrades, with [Renovate](https://github.com/renovatebot/renovate) opening PRs for everything else.

<!-- TODO: check the project links above, and call out components that only run in one cluster (currently observability and the Intel GPU / generic device plugins run in production only). -->

### GitOps

The [Flux Operator](https://github.com/controlplaneio-fluxcd/flux-operator) runs a `FluxInstance` in each cluster that watches `kubernetes/clusters/<cluster>`. There, an `ArtifactGenerator` splits this repository into two artifacts:

- `infrastructure`: `kubernetes/infrastructure/base` plus `kubernetes/infrastructure/<cluster>`
- `apps`: `kubernetes/apps/base` plus `kubernetes/apps/<cluster>`

The `infra-core` Kustomization applies the infrastructure artifact. Once it is healthy, the `apps` Kustomization applies the apps artifact. Shared definitions go in `base/`, and each cluster's overlay chooses which ones it runs and patches them.

[Renovate](https://github.com/renovatebot/renovate) watches the **entire** repository for dependency updates and opens a PR when it finds one. Once merged, Flux applies the change.

### Directories

```sh
📁 bootstrap             # Helmfile and Just recipes that bring a new cluster up to Flux
├── 📁 helmfile          # CRDs and core charts applied before Flux takes over
└── 📁 <cluster>         # SOPS-encrypted bootstrap secrets per cluster
📁 kubernetes
├── 📁 clusters          # Flux entrypoint for each cluster (ArtifactGenerator + Kustomizations)
│   ├── 📁 production
│   └── 📁 testing
├── 📁 infrastructure    # Controllers and cluster services
│   ├── 📁 base          # Shared definitions
│   ├── 📁 production    # Production overlay
│   └── 📁 testing       # Testing overlay
└── 📁 apps              # Workloads, laid out the same way as infrastructure
    ├── 📁 base
    ├── 📁 production
    └── 📁 testing
📁 talos                 # topf config and machine config patches per cluster
├── 📁 production
└── 📁 testing
📁 scripts               # Helper scripts used by Just and CI
```

### Flux Workflow

How Flux applies each cluster:

```mermaid
graph TD
    A>FluxInstance: flux-system] -->|watches| B[kubernetes/clusters/&lt;cluster&gt;]
    B --> C[ArtifactGenerator: monorepo]
    C -->|builds| D[ExternalArtifact: infrastructure]
    C -->|builds| E[ExternalArtifact: apps]
    D --> F>Kustomization: infra-core]
    E --> G>Kustomization: apps]
    G -->|dependsOn| F
```

## Networking

<!-- TODO: network diagram (image in <details>, or a mermaid graph), VLANs, and the router/switch models. -->

### DNS

<!-- TODO: check this. -->

Two [external-dns](https://github.com/kubernetes-sigs/external-dns) instances run in the cluster. `pihole-dns` writes private records to Pi-hole, and `cloudflare-dns` writes public records to Cloudflare. Public services are reached through a [Cloudflare Tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/), and internal ones through `envoy-gateway`.

---

## Cloud Dependencies

Most things are self-hosted, but a few services are hard to run reliably at home or don't make sense to.

| Service                                   | Use                                | Cost              |
| ----------------------------------------- | ---------------------------------- | ----------------- |
| [Cloudflare](https://www.cloudflare.com/) | Domain, public DNS, and the tunnel | $30/yr            |
| [GitHub](https://github.com/)             | Hosting this repository and CI     | Free              |
|                                           |                                    | **Total: $30/yr** |

---

## Hardware

<!-- TODO: fill in from the real hardware. Node names come from talos/<cluster>/topf.yaml. -->

### Production

| Node   | Device               | CPU       | RAM  | OS Disk | Data Disk | Role          |
| ------ | -------------------- | --------- | ---- | ------- | --------- | ------------- |
| `t1p`  | GMKtec NucBox M3 Pro | i5 13500H | 32GB | 1TB SSD | 1TB SSD   | control plane |
| `t2p`  | GMKtec NucBox M3 Pro | i5 13500H | 32GB | 1TB SSD | 1TB SSD   | control plane |
| `t3p`  | GMKtec NucBox M3 Pro | i5 13500H | 32GB | 1TB SSD | 1TB SSD   | control plane |
| `t11p` |                      |           |      |         |           | worker        |
| `t12p` |                      |           |      |         |           | worker        |
| `t13p` |                      |           |      |         |           | worker        |
| `t14p` |                      |           |      |         |           | worker        |

### Testing

| Node   | Host | vCPU | RAM | Disk | Role          |
| ------ | ---- | ---- | --- | ---- | ------------- |
| `t51v` |      |      |     |      | control plane |
| `t52v` |      |      |     |      | control plane |
| `t53v` |      |      |     |      | control plane |

### Supporting Hardware

| Device | Purpose           |
| ------ | ----------------- |
|        | NAS (TrueNAS)     |
|        | Router / firewall |
|        | Switch            |
|        | UPS               |

---

## Gratitude and Thanks

Thanks to [onedr0p](https://github.com/onedr0p) for [cluster-template](https://github.com/onedr0p/cluster-template) and [home-ops](https://github.com/onedr0p/home-ops), and to everyone in the [Home Operations](https://discord.gg/home-operations) Discord community. Check out [kubesearch.dev](https://kubesearch.dev) to see how others deploy the same apps.

---

## License

See [LICENSE](LICENSE).
