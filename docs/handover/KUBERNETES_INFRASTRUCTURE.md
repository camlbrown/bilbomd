# B21 Kubernetes Infrastructure Reference

Observed state of the BilboMD deployment on the Diamond B21 cluster. Values below are
**verified from the live cluster on 2026-11-19** unless marked otherwise. Re-run the
read-only capture in [Appendix A](#appendix-a--read-only-capture-commands) to refresh.

> **Carbonara is deployed and running here. AutoMD-SAXS is NOT deployed on Kubernetes** —
> see [`AUTOMD_SAXS_FUTURE_K8S.md`](AUTOMD_SAXS_FUTURE_K8S.md).

---

## 1. Cluster, namespace, release

| Item | Value (verified) |
|---|---|
| Cluster context | `k8s-b21` (API `https://api.k8s-b21.diamond.ac.uk:6443`) |
| Namespace | `b21-beamline` (**shared** with many other B21 beamline services) |
| Helm release | `bilbomd-ui` (chart `infra/helm-ui-smoketest`, chart version `0.1.0`, appVersion `latest`) |
| Current revision | **19** (deployed 2026-10-27); history goes back to v10 |
| Image registry | `gitlab.diamond.ac.uk:5050/kri42825/bilbomd` (**personal GitLab namespace** — see ownership decisions) |
| Image pull secret | `bilbomd-regcred` (`kubernetes.io/dockerconfigjson`) |
| App secret | `bilbomd-secrets` (`Opaque`) — created out-of-band, **not** in Git |

The namespace is **not** BilboMD-dedicated; it hosts the whole B21 beamline (EPICS IOCs,
RabbitMQ, detectors, etc.). BilboMD shares the namespace **ResourceQuota** and **LimitRange**.

---

## 2. Workloads (verified)

All five Deployments are `1/1` and ~103–104 days old. Images all on tag
`updated-carbonara-20261027`.

| Deployment | Image | CPU req/lim | Mem req/lim | Notes |
|---|---|---|---|---|
| `bilbomd-ui` | `…/bilbomd-ui:updated-carbonara-20261027` | 50m / 250m | 64Mi / 128Mi | nginx; serves the React SPA, proxies `/api`→`backend:3500` |
| `bilbomd-backend` | `…/bilbomd-backend:updated-carbonara-20261027` | 250m / 1 | 512Mi / 1Gi | Node/Express API + BullMQ producer |
| `bilbomd-worker` | `…/bilbomd-worker:updated-carbonara-20261027` | **2 / 12** | **4Gi / 32Gi** | Carbonara compute; eph-storage 1Gi/10Gi; `pullPolicy: IfNotPresent` (~23 GB image) |
| `bilbomd-mongo` | `mongo:8.3.2` | 250m / 1 | 512Mi / 1Gi | **emptyDir storage (ephemeral — see §5)** |
| `bilbomd-redis` | `redis:8.8.0` | 100m / 500m | 128Mi / 256Mi | **emptyDir storage (ephemeral — see §5)**; BullMQ broker |

**Worker sizing rationale (from `values.yaml`):** Carbonara launches each of
`fit_n_times` as a background process, so memory scales with fit count (not the CPU
limit). 32Gi was chosen after a 40-fit job OOM-killed a 16Gi pod. The 32Gi limit is only
fully usable on the 48Gi nodes (serv-01/02), not serv-03 (31Gi alloc). CPU limit 12
bursts comfortably; request 2 keeps the long-lived pod schedulable anywhere.

**No HorizontalPodAutoscaler** is configured (single replica each; the worker is a
long-lived singleton draining one BullMQ queue).

---

## 3. Services & access (verified)

| Service | Type | Port | Purpose |
|---|---|---|---|
| `bilbomd-ui` | ClusterIP | 80 | UI (nginx) |
| `backend` | ClusterIP | 3500 | API — **must** be named `backend` (UI nginx proxies to `backend:3500`) |
| `bilbomd-mongo` | ClusterIP | 27017 | MongoDB |
| `bilbomd-redis` | ClusterIP | 6379 | Redis |
| `redis` | ClusterIP | 6379 | **Alias** Service → same Redis pods. Workaround: `deleteBilboMDJobsWorker` hardcodes the hostname `redis` instead of reading `REDIS_HOST`. Remove once the backend reads `REDIS_HOST`. |

**[FACT] There is no BilboMD Ingress/DNS/TLS.** The only ingresses in the namespace are
unrelated (`b21-iocmonitor-ingress`, `minimal-ingress`). All BilboMD services are
ClusterIP-only. **UI access is via `kubectl port-forward`** (see
[`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md) and `infra/helm-ui-smoketest/launch-ui.sh`).
A public URL would require an Ingress + TLS + real auth — a **B21 decision**.

---

## 4. Configuration (ConfigMap `bilbomd-ui-config`, 43 keys)

Non-secret env is rendered into the ConfigMap from `values.yaml` `config:`. Secrets come
from `bilbomd-secrets`. Key settings and how to change them:

| Key | Current value | Controls | Change via |
|---|---|---|---|
| `CARBONARA_EXEC` | `inprocess` | Run Carbonara in-pod (k8s) vs nested podman (local). **Required** `inprocess` on k8s. | `values.yaml` `config:` → helm upgrade |
| `CARBONARA_MAX_BACKMAP` | unset → default `0` | All-atom reconstructions per job: `0` = one per fit; N = best-N | `values.yaml` `config:` |
| `AUTOMD_SAXS_BIN` | `/opt/envs/openmm/bin/automd-saxs` | Path to the (baked) AutoMD-SAXS CLI; inert on k8s (not run) | `values.yaml` `config:` |
| `MONGO_HOSTNAME` / `REDIS_HOST` | `bilbomd-mongo` / `bilbomd-redis` | Service names for DB/broker | `values.yaml` `config:` |
| `USE_NERSC` | `false` | NERSC offload (unused at B21) | `values.yaml` `config:` |
| worker `image.tag` | `updated-carbonara-20261027` | Which worker image runs | `values.yaml` `worker.image.tag` + `--set` |

To change any value safely: edit `values.yaml` (or pass `--set`), `helm upgrade`, then
`kubectl rollout status`, and validate (e.g. `kubectl exec … printenv KEY`). Roll back
with `helm rollback bilbomd-ui <previous-revision>`.

Secrets in `bilbomd-secrets` (names only; values never in Git): Mongo password, JWT
access/refresh secrets, session secret, IP-hash salt, ORCID client secret, etc. See
[`KUBERNETES_DEPLOYMENT.md` §secrets](KUBERNETES_DEPLOYMENT.md) for how authorised staff
create/rotate them.

---

## 5. Storage, persistence & backup (verified — important)

| Data | Backing | Persistent? | Risk |
|---|---|---|---|
| Uploads + job files + results + logs | PVC `bilbomd-uploads`, **20Gi**, `netapp` storageClass, **RWX**, `resource-policy: keep` | **Yes** (survives `helm uninstall`) | Fills up → document retention/cleanup |
| MongoDB data (users, job records) | **`emptyDir`** | **NO** | **A mongo pod reschedule loses all users and job metadata** |
| Redis / BullMQ queue state | **`emptyDir`** | **NO** | A redis reschedule loses queued/active job state |

**[RISK — HIGH]** Mongo and Redis are ephemeral (`emptyDir`). This was fine for the
smoke-test phase but is **not production-safe**: a node drain or pod restart wipes the
user table and job history (uploads on the PVC survive, but their DB records don't).

**[DECISION]** Move Mongo (and optionally Redis) to PVCs and define a backup/restore owner
and schedule. Until then, treat the deployment as **stateless/disposable** for DB content.
The uploads PVC is RWX netapp and is retained across `helm uninstall`; back it up per B21's
netapp policy. **Backup ownership is unassigned — a B21 decision.**

---

## 6. Namespace quota & limits (verified, shared)

`ResourceQuota b21-beamline-quota` (whole namespace, BilboMD shares it):

- `requests.cpu` 10450m / **250**, `limits.cpu` 45950m / **250**
- `requests.memory` 21228Mi / **1000Gi**, `limits.memory` 79564Mi / **1000Gi**
- `netapp` storage 42648Mi / **500Gi**, PVCs 23 / **50**
- `count/jobs.batch` 0 / 200, `pods` 38 / 1k, `services.loadbalancers` 6 / 25

`LimitRange b21-beamline-limit` enforces per-pod request/limit ratios (the worker's
2→12 CPU and 4→32Gi fit within the ≤10× rule). There is **ample headroom**; the worker's
burst limit (12 CPU / 32Gi) is comfortably inside the quota. Adding a GPU AutoMD-SAXS
worker later would need a quota/GPU review with B21.

---

## 7. Local Podman vs Kubernetes — environmental differences

| Aspect | Local Podman | B21 Kubernetes |
|---|---|---|
| Carbonara exec | `CARBONARA_EXEC=podman` (nested containers) | `CARBONARA_EXEC=inprocess` (in-pod) |
| Services | host ports (UI 3002, API 3500, mongo 28017, redis 7379) | ClusterIP Services; UI via port-forward |
| Mongo/Redis | podman containers | in-cluster Deployments (emptyDir) |
| Worker image | same tag, run locally | same tag, pulled from GitLab registry |
| Wrapper scripts | optionally host-mounted for iteration | baked into the image only |
| Secrets | local env files | `bilbomd-secrets` + `bilbomd-regcred` |
| AutoMD-SAXS | runnable (local/HPC) | **not configured** |

The deployed image is identical between environments; only runtime config differs. This
is what makes the local stack a faithful proxy (see [`LOCAL_PODMAN.md`](LOCAL_PODMAN.md)).

---

## Appendix A — read-only capture commands

All read-only (`get`/`history`); no secret values are exposed (names/types only).

```bash
NS=b21-beamline
kubectl -n $NS get deploy -o wide
kubectl -n $NS get deploy -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{range .spec.template.spec.containers[*]}{"  "}{.name}{" req="}{.resources.requests}{" lim="}{.resources.limits}{"\n"}{end}{end}'
kubectl -n $NS get svc
kubectl -n $NS get ingress
kubectl -n $NS get pvc
kubectl -n $NS get secret -o custom-columns=NAME:.metadata.name,TYPE:.type
kubectl -n $NS get configmap
kubectl -n $NS get resourcequota,limitrange
helm -n $NS history bilbomd-ui
```
