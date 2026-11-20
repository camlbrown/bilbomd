# B21 Kubernetes Deployment & Operation

How to deploy, upgrade, access, smoke-test, roll back and (rarely) uninstall the BilboMD
**Carbonara** stack on Diamond B21. Commands use the **real** namespace/release/chart.

> Deploys **Carbonara** only. AutoMD-SAXS is not Kubernetes-configured — see
> [`AUTOMD_SAXS_FUTURE_K8S.md`](AUTOMD_SAXS_FUTURE_K8S.md).
>
> The cluster **never builds code** — it only pulls pre-built images and renders the Helm
> chart. Build/push images first (see [`DEVELOPER_GUIDE.md`](DEVELOPER_GUIDE.md)), then
> deploy here.

---

## 0. Prerequisites & access

| Need | Detail |
|---|---|
| Cluster access | `kubectl`/`helm` configured for context `k8s-b21`, namespace `b21-beamline`. Diamond SSO login (the plugin may prompt for username/password; refresh if you see `get-token … EOF`). |
| Registry pull | `bilbomd-regcred` secret already exists in the namespace (image pull). To push new images you need a GitLab deploy token for the registry project — see `DEVELOPER_GUIDE.md`. |
| App secrets | `bilbomd-secrets` already exists. Creating/rotating it is in [§5](#5-secrets). |
| Repo | A clone of the BilboMD repo on the branch carrying the deployed chart (currently `feature/updated-carbonara`); chart at `infra/helm-ui-smoketest/`. |

Confirm you are on the right cluster/namespace **before any change**:

```bash
kubectl config current-context           # expect k8s-b21
kubectl -n b21-beamline get deploy        # expect the 5 bilbomd-* deployments
```

---

## 1. First-time install vs day-to-day upgrade

The release already exists (revision 19). **Day-to-day you will only ever upgrade.** A
from-scratch install is documented in [§7](#7-first-time-install-from-scratch) for DR.

---

## 2. Upgrade (the normal operation)

The chart's image tags live in `infra/helm-ui-smoketest/values.yaml`. **Important:** a
plain `helm upgrade .` has, in practice on this release, reused the previously-deployed
image tag instead of the file's value. **Always set the tags explicitly with `--set`** (or
use `--reset-values`) so the intended image is deployed:

```bash
cd infra/helm-ui-smoketest
TAG=updated-carbonara-20261027     # the tag you built & pushed

helm upgrade bilbomd-ui . --namespace b21-beamline \
  --set ui.image.tag=$TAG \
  --set backend.image.tag=$TAG \
  --set worker.image.tag=$TAG

kubectl -n b21-beamline rollout status deploy/bilbomd-ui      --timeout=300s
kubectl -n b21-beamline rollout status deploy/bilbomd-backend --timeout=300s
kubectl -n b21-beamline rollout status deploy/bilbomd-worker  --timeout=600s
```

Worker uses `pullPolicy: IfNotPresent` on a ~23 GB image; a **new** tag still triggers a
one-time pull (minutes). UI/backend are `pullPolicy: Always`.

**If only one tier changed** (e.g. a worker-only fix), set only that tag — but if the UI
exposes a new feature, deploy all three so backend/worker honour it.

Verify the intended images are live:

```bash
kubectl -n b21-beamline get deploy bilbomd-ui bilbomd-backend bilbomd-worker \
  -o jsonpath='{range .items[*]}{.metadata.name}{"  "}{.spec.template.spec.containers[0].image}{"\n"}{end}'
```

---

## 3. Access the UI (port-forward — there is no ingress)

```bash
# convenience wrapper (committed): port-forwards svc/bilbomd-ui and mints a demo login
infra/helm-ui-smoketest/launch-ui.sh
# …or manually:
kubectl -n b21-beamline port-forward svc/bilbomd-ui 8080:80
# then open http://localhost:8080
```

`launch-ui.sh` is keyed on the release/service name (no image tag), so it always serves
whatever is deployed. (Login/auth model for real users is a B21 decision — see
`KNOWN_ISSUES_AND_DECISIONS.md`.)

---

## 4. Smoke test (Carbonara)

1. Port-forward + open the UI (§3).
2. Submit a small **Carbonara** job (a monomer with a short SAXS file; low fit count/steps).
3. Watch it progress:
   ```bash
   kubectl -n b21-beamline logs deploy/bilbomd-worker --tail=50 -f
   ```
4. Confirm it reaches results and the all-atom outputs download. Expected worker log
   markers: `start carbonara-run` → `end carbonara-run` → `start carbonara-reconstruct`
   → `reconstruction: N model(s)` → `Finished job`.

See [`HANDOVER_CHECKLIST.md`](HANDOVER_CHECKLIST.md) for the full acceptance test matrix.

---

## 5. Secrets

Values are **never** in Git. Two secrets must exist in the namespace:

- `bilbomd-regcred` (`kubernetes.io/dockerconfigjson`) — pull from the GitLab registry.
- `bilbomd-secrets` (`Opaque`) — app secrets (Mongo password, JWT access/refresh secrets,
  session secret, IP-hash salt, ORCID client secret, …). Keys are referenced by the chart
  templates and ConfigMap.

To (re)create — **run with real values supplied interactively, not from a file in Git**:

```bash
# image pull secret (GitLab deploy token)
kubectl -n b21-beamline create secret docker-registry bilbomd-regcred \
  --docker-server=gitlab.diamond.ac.uk:5050 \
  --docker-username='<deploy-token-user>' --docker-password='<deploy-token>'

# app secrets (example keys — supply real values)
kubectl -n b21-beamline create secret generic bilbomd-secrets \
  --from-literal=MONGO_PASSWORD='…' \
  --from-literal=ACCESS_TOKEN_SECRET='…' \
  --from-literal=REFRESH_TOKEN_SECRET='…' \
  --from-literal=SESSION_SECRET='…' \
  --from-literal=HASH_IP_SALT='…'
```

Rotation responsibility is a **B21 decision** (`KNOWN_ISSUES_AND_DECISIONS.md`). After
rotating, `kubectl rollout restart deploy/bilbomd-backend deploy/bilbomd-worker`.

---

## 6. Rollback

Helm keeps revision history (currently at 19). To revert a bad upgrade:

```bash
helm -n b21-beamline history bilbomd-ui              # find the last good revision
helm -n b21-beamline rollback bilbomd-ui <REVISION>  # e.g. 18
kubectl -n b21-beamline rollout status deploy/bilbomd-worker --timeout=600s
```

Because images are immutable dated tags, the previous image is still in the registry and
the rollback re-pulls it cleanly. **Caveat:** rollback reverts chart/config, not the
ephemeral Mongo/Redis data (§5 of the infra doc).

---

## 7. First-time install (from scratch — disaster recovery)

Only needed if the release is lost. Pre-reqs: namespace exists; `bilbomd-regcred` and
`bilbomd-secrets` created (§5); `bilbomd-uploads` PVC exists (RWX netapp) or will be
created by the chart.

```bash
cd infra/helm-ui-smoketest
helm upgrade --install bilbomd-ui . --namespace b21-beamline \
  --set ui.image.tag=<TAG> --set backend.image.tag=<TAG> --set worker.image.tag=<TAG>
kubectl -n b21-beamline rollout status deploy/bilbomd-worker --timeout=600s
```

The older generic runbook `docs/k8s/K8S_DEPLOYMENT_RUNBOOK.md` has additional background
(TLS/ingress options, GitOps considerations) but uses **placeholder** names — this guide
is the authoritative, as-deployed procedure.

---

## 8. Uninstall (rare — destructive)

> ⚠ **Warning.** `helm uninstall` removes the Deployments/Services/ConfigMap. The
> `bilbomd-uploads` PVC has `resource-policy: keep` and should survive, but **confirm**
> before doing this and ensure any needed data is backed up first. Do not uninstall a
> shared-namespace release without B21 agreement.

```bash
helm -n b21-beamline uninstall bilbomd-ui    # leaves the kept PVC
```

---

## 9. Common operational tasks

| Task | Command |
|---|---|
| Tail worker logs | `kubectl -n b21-beamline logs deploy/bilbomd-worker -f` |
| Restart a tier | `kubectl -n b21-beamline rollout restart deploy/bilbomd-worker` |
| Exec into worker | `kubectl -n b21-beamline exec -it deploy/bilbomd-worker -- bash` |
| Cancel a stuck job | `infra/helm-ui-smoketest/cancel-bilbomd-job.sh --list` then `FORCE=1 …/cancel-bilbomd-job.sh <uuid\|title>` (see `OPERATIONS_RUNBOOK.md`) |
| Check live images | see §2 verify block |

Failure playbooks (image pull errors, OOM, stalled queue, stuck jobs, DB loss) are in
[`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md).
