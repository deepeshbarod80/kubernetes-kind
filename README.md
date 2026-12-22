# kubernetes-kind

Declarative source of truth for the local **`kind-calico`** Kubernetes cluster
(kind on an Ubuntu workstation). Everything in the cluster is represented as code here and can be
managed with **direct `kubectl`/`helm` commands** (via the `Makefile`) or with **Argo CD GitOps**
(via the root app-of-apps in `argocd/app-of-apps.yaml`).

> Exported from the live cluster on **2026-12-23**. Secrets are intentionally excluded — see
> [`examples/secrets/README.md`](examples/secrets/README.md).

---

## Cluster quick facts

| Item | Value |
|---|---|
| kind cluster name | `kind-calico` |
| kubeconfig context | `kind-kind-calico` |
| API server | `https://127.0.0.1:6443` |
| Kubernetes | v1.29.2 (3 nodes: 1 control-plane + 2 workers) |
| Node image | `kindest/node:v1.29.2` (digest pinned in `kind/kind-config.yaml`) |
| CNI | Calico v3.26.1, IPIP Always, IPPool `192.168.0.0/16` |
| Service CIDR | `10.96.0.0/12` |
| Default StorageClass | `standard` (`rancher.io/local-path`, `WaitForFirstConsumer`) |
| GitOps | Argo CD v3.0.6, `app-of-apps` pattern |
| Monitoring | Helm release `prometheus-operator` — kube-prometheus-stack `75.3.5` |
| Logging | EFK — Elasticsearch 8.13.0 + Kibana 8.13.0 (NodePort `30601`) + Fluent Bit 3.0.3 DaemonSet |
| Certificates | cert-manager v1.18.1 (`selfsigned-issuer`, `letsencrypt-prod`) |
| Demo apps | `geocentric`, `heliocentric`, `heliocentric-no-pluto` (Apache/PHP + apache-exporter sidecar) |
| SRE agent | `default/sre-agent` (NodePort `30080`) |

NodePort services are reachable from the host on any kind node IP
(`kubectl get nodes -o wide`; currently `172.18.0.2/.3/.4` — IPs can change after cluster
recreation):

| Component | Namespace | NodePort |
|---|---|---|
| Argo CD UI | `argocd` | `31084` (http) / `31444` (https) |
| Grafana | `monitoring` | `32000` |
| Prometheus | `monitoring` | `32620` (UI) / `30189` (reloader) |
| Alertmanager | `monitoring` | `30093` / `30169` |
| Kibana (EFK) | `efk` | `30601` |
| Kubernetes Dashboard | `kubernetes-dashboard` | `32529` |
| geocentric | `geocentric` | `32602` |
| heliocentric | `heliocentric` | `32099` |
| heliocentric-no-pluto | `heliocentric-no-pluto` | `31468` |
| sre-agent | `default` | `30080` |

---

## Repository layout

```
kubernetes-kind/
├── kind/
│   └── kind-config.yaml              # reconstructed kind cluster config (3 nodes, Calico)
├── bootstrap/
│   └── namespaces.yaml               # managed namespaces
├── addons/
│   ├── system/                       # cluster add-ons exported from live cluster
│   │   ├── kustomization.yaml
│   │   ├── calico/manifest.yaml      # Calico CRDs + calico-node + controllers
│   │   ├── coredns/manifest.yaml
│   │   ├── metrics-server/manifest.yaml
│   │   ├── local-path-storage/manifest.yaml
│   │   └── kube-proxy/manifest.yaml
│   ├── argocd/manifest.yaml          # Argo CD install (non-secret resources)
│   ├── cert-manager/
│   │   ├── cert-manager.yaml         # official v1.18.1 release manifest
│   │   └── issuers.yaml              # ClusterIssuers
│   ├── monitoring/
│   │   └── values.yaml               # user values for kube-prometheus-stack
│   ├── logging/                      # EFK stack (kustomize)
│   │   ├── kustomization.yaml
│   │   ├── elasticsearch/            # 1-replica StatefulSet + headless Service
│   │   ├── kibana/                   # Deployment + NodePort Service 30601
│   │   └── fluent-bit/               # DaemonSet + least-privilege RBAC + config/ (Fluent Bit conf)
│   ├── kubernetes-dashboard/manifest.yaml
│   └── sre-agent/                    # deployment, service, RBAC
├── apps/
│   ├── geocentric/
│   ├── heliocentric/
│   └── heliocentric-no-pluto/        # deployment, service, metrics-service, servicemonitor
├── argocd/
│   ├── app-of-apps.yaml              # root Application -> argocd/applications
│   └── applications/                 # child Applications (platform + apps)
├── examples/secrets/                 # secret examples / instructions (never commit real values)
└── Makefile                          # direct CRUD targets
```

---

## How changes flow

### 1. Direct CRUD (make / kubectl / helm)

Every component has `apply-*`, `diff-*` and `delete-*` targets:

```bash
make help                    # list all targets
make check-context           # verify kubeconfig points to kind-kind-calico
make status                  # nodes, pods, Argo CD apps, Helm releases

# Read
kubectl -n monitoring get pods
kubectl -n argocd get applications

# Create / update (component targets, or generic file/dir)
make apply-namespaces
make apply-monitoring
make apply-file FILE=addons/sre-agent/service.yaml

# Preview changes without applying
make diff-system
make diff-apps

# Delete (destructive targets require CONFIRM=1)
make delete-sre-agent CONFIRM=1
make delete-all CONFIRM=1
```

To add a new resource: add its YAML under the appropriate directory, run
`make apply-file FILE=<path>` for direct CRUD, and to have Argo CD manage it either place it
inside an existing Application path (`apps/<app>/`, `addons/kubernetes-dashboard/`,
`addons/sre-agent/`, ...) or create a new `Application` under `argocd/applications/`.

### 2. Argo CD GitOps

`argocd/app-of-apps.yaml` is the root Application. It watches
`argocd/applications/` in `main` of `deepeshbarod80/kubernetes-kind` and creates/updates:

| Application | Source path | Namespace | Prune | selfHeal |
|---|---|---|---|---|
| `geocentric-app` | `apps/geocentric` | `geocentric` | yes | yes |
| `heliocentric-app` | `apps/heliocentric` | `heliocentric` | yes | yes |
| `heliocentric-model-no-pluto-app` | `apps/heliocentric-no-pluto` | `heliocentric-no-pluto` | yes | no |
| `monitoring-app` | Helm chart `kube-prometheus-stack` 75.3.5 + `addons/monitoring/values.yaml` | `monitoring` | yes | yes |
| `logging-app` | `addons/logging` (kustomize + configMapGenerator) | `efk` | yes | yes |
| `cert-manager-app` | `addons/cert-manager` | `cert-manager` | no | yes |
| `kubernetes-dashboard-app` | `addons/kubernetes-dashboard` | `kubernetes-dashboard` | yes | yes |
| `sre-agent-app` | `addons/sre-agent` | `default` | yes | yes |
| `system-addons-app` | `addons/system` (kustomize) | `kube-system` | no | yes |

Activate / update GitOps wiring (the repo must be pushed first):

```bash
make apply-argocd-apps
```

Once Argo CD owns a component, change it by editing the file in git, committing and pushing to
`main` (or open a PR and sync manually). Argo CD reverts out-of-band changes on self-healed apps.
To force a refresh:

```bash
kubectl -n argocd annotate application <app> argocd.argoproj.io/refresh=normal --overwrite
```

To delete a GitOps-managed component: remove its manifest (for prune-enabled apps) or delete the
Application (`kubectl -n argocd delete application <app>`; the
`resources-finalizer.argocd.argoproj.io` cascades deletion of its resources).

---

## Bootstrap order

The cluster's bootstrap layer cannot be self-managed by Argo CD (Argo CD and the system add-ons
must exist first, and secrets are out-of-band):

```bash
make apply-bootstrap     # namespaces -> system addons -> Argo CD install
make apply-platform      # cert-manager -> monitoring (Helm) -> logging (EFK) -> dashboard -> sre-agent -> apps
make apply-argocd-apps   # hand ownership of platform + apps to Argo CD
```

`make apply-all` runs all three in order. On an existing healthy cluster these are idempotent;
use `make diff-*` first to preview.

> **Argo CD itself** (`addons/argocd/manifest.yaml`) is intentionally bootstrap-only and not
> managed by an Argo CD Application (avoiding self-reconciliation / self-deletion loops).
> **System add-ons** have both a direct target (`make apply-system`) and an Argo CD Application
> (`system-addons-app`, prune disabled) so they are never deleted by a sync.

For a fresh cluster from scratch (including kind):

```bash
make kind-create         # kind create cluster --name kind-calico --config kind/kind-config.yaml
make apply-system        # Calico first (kind default CNI disabled)
# create required secrets out-of-band (see examples/secrets/README.md) before apply-argocd
make apply-argocd
make apply-platform
```

`kind/kind-config.yaml` is a reconstruction of the running cluster (3 nodes, v1.29.2 pinned image,
`disableDefaultCNI: true`, podSubnet `192.168.0.0/16`, API server on `127.0.0.1:6443`).

---

## Component notes

### Monitoring (`prometheus-operator`)

Helm release `prometheus-operator` in `monitoring`, chart `kube-prometheus-stack` **75.3.5**
(repo `https://prometheus-community.github.io/helm-charts`). Source of truth is
`addons/monitoring/values.yaml`:

- Grafana Service `NodePort` `32000`
- Prometheus Service `NodePort` `32620`
- `kubeControllerManager`, `kubeEtcd`, `kubeProxy`, `kubeScheduler` ServiceMonitors disabled —
  kind does not expose those control-plane endpoints and they would be permanently DOWN.
- Prometheus retention `10d`, storage `emptyDir` (monitoring history is lost on pod restart).
- Any ServiceMonitor in any namespace with label `release: prometheus-operator` is scraped.

Keep these values when upgrading; do not run `helm upgrade --reuse-values` without them, as that
previously reverted Grafana/Prometheus to ClusterIP.

### Logging — EFK (`efk`)

Deployed from `addons/logging/` (kustomize) and tracked by `logging-app` in Argo CD.

| Component | Workload | Exposure |
|---|---|---|
| Elasticsearch 8.13.0 | `StatefulSet/elasticsearch` (1 replica, 5Gi PVC via default `standard` local-path, `ES_JAVA_OPTS=-Xms512m -Xmx512m`) | headless ClusterIP `elasticsearch.efk.svc.cluster.local:9200` (not exposed) |
| Kibana 8.13.0 | `Deployment/kibana` (1 replica) | NodePort `30601` |
| Fluent Bit 3.0.3 | `DaemonSet/fluent-bit` (runs on all 3 nodes, including control-plane) | in-cluster `:2020` health/metrics |

- `xpack.security.enabled=false` for local use; Elasticsearch is cluster-internal only and
  Fluent Bit/Kibana talk to `http://elasticsearch.efk.svc.cluster.local:9200`.
- Fluent Bit tails **all** container logs (`/var/log/containers/*.log`, all namespaces, its own pod
  excluded) and enriches them with Kubernetes metadata (pod, namespace, labels) via the
  `kubernetes` filter. It runs with a least-privilege ClusterRole (`get/list/watch` on pods,
  namespaces, nodes).
- Kubelet logs are collected from the kind node journald (`/run/log/journal`) via the `systemd`
  input on every node (including the control-plane).
- **Host tuning required for kubelet journal input:** Fluent Bit's `systemd` input needs an
  inotify instance; the kind host default `fs.inotify.max_user_instances=128` can be exhausted,
  which logs `epoll_ctl: Bad file descriptor` / `COLLECT_EVENT registration failed` and skips
  `systemd.1` (container logs still flow because tail uses `Inotify_Watcher Off`). Raise and
  persist the host limit:

  ```bash
  sudo sysctl -w fs.inotify.max_user_instances=512
  echo 'fs.inotify.max_user_instances = 512' | sudo tee /etc/sysctl.d/99-efk-fluentbit.conf
  ```
- Elasticsearch indices: `k8s-YYYY.MM.DD` (all container logs) and `node-YYYY.MM.DD` (kubelet).
  Create Kibana data views `k8s-*` and `node-*` under Stack Management → Data Views.
- Pod/namespace/container metadata is enriched via the Kubernetes filter; pod **labels** are
  intentionally not enriched (`Labels Off`) because flat labels such as `app: geocentric-model`
  collide with nested `app.kubernetes.io/*` labels in Elasticsearch dynamic mappings
  (`mapper_parsing_exception`).
- Check the stack:

  ```bash
  kubectl -n efk get pods,pvc,svc -o wide
  kubectl -n efk logs ds/fluent-bit
  kubectl -n efk exec elasticsearch-0 -- curl -s 'localhost:9200/_cat/indices?v'
  ```

  Open Kibana at `http://<node-ip>:30601` (`kubectl get nodes -o wide`).
- The lab sample apps in the original `efk-stack` repo (nginx/python/event-simulator) are not
  deployed; the existing cluster apps and kube-system/control-plane logs are captured instead.

### cert-manager

Official v1.18.1 manifest (`addons/cert-manager/cert-manager.yaml`) plus two ClusterIssuers
(`addons/cert-manager/issuers.yaml`): `selfsigned-issuer` and `letsencrypt-prod` (HTTP-01 solver
with ingress class `nginx`; note no ingress controller is currently installed in the cluster).
The ACME account key and webhook CA secrets are generated by cert-manager and not committed.

### Demo apps

`geocentric`, `heliocentric` and `heliocentric-no-pluto` are Apache/PHP apps with an
`apache-exporter` sidecar on port 9117, a metrics Service and a labelled ServiceMonitor. Their
manifests live in `apps/<name>/` and include explicit `namespace:` fields so direct
`kubectl apply` and Argo CD behave identically.

### sre-agent

`default/sre-agent` Deployment + NodePort Service (`30080`) + read-only ClusterRole
`sre-agent-reader`. It requires the out-of-band Secret `default/sre-agent-secret`
(`anthropic-token`, `anthropic-base-url`). Image `sre-agent:latest` uses
`imagePullPolicy: Never` and must be present on the nodes.

### Kubernetes Dashboard

v2.7.0, NodePort `32529`. ServiceAccounts `kubernetes-dashboard` and `dashboard-admin`
(`cluster-admin` binding). Dashboard-generated Secrets (certs/csrf/key-holder/admin token) are
excluded from git; obtain a login token with:

```bash
kubectl -n kubernetes-dashboard create token dashboard-admin
```

---

## Secrets

No Secret data is stored in this repository. Required and generated Secrets are listed in
[`examples/secrets/README.md`](examples/secrets/README.md). The `sre-agent-secret` example lives at
`examples/secrets/sre-agent-secret.yaml.example`; `.gitignore` ignores filled-in local secret
files.

---

## Known characteristics / caveats

- **Single control-plane, no HA** — local development only.
- **Host reboots:** high pod restart counts across all pods are expected (containerd terminated
  abruptly with exit code 255 on host shutdown); check current pod status rather than restart
  counts.
- **No persistent storage** for Prometheus/Grafana/Alertmanager (`emptyDir`).
- **No ingress controller** installed; apps and UIs are exposed via NodePort on kind node IPs.
- **`sre-practice` namespace** exists but is empty (preserved in `bootstrap/namespaces.yaml`).
- **Node internal IPs are assigned dynamically** by the kind Docker network; use
  `kubectl get nodes -o wide` rather than hardcoding `172.18.0.x` when accessing NodePorts.
- **Client version note:** the local `kubectl` is v1.19.6 against a v1.29.2 server. Read/apply
  works, but prefer a 1.28–1.30 client when possible.
