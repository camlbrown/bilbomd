# infra/local-dev — local Podman dev stack (Carbonara from source)

Reference scripts + env template for running the full BilboMD stack locally with
Podman, building Carbonara from source, as a faithful proxy for the B21 Kubernetes
deployment. The **only** intended difference from k8s is `CARBONARA_EXEC` (`podman`
locally vs `inprocess` on the cluster).

| File | Purpose |
|---|---|
| `launch-local-dev.sh` | One-command bring-up: mongo/redis containers → build dist → start worker (:3000) + backend (:3500) + vite UI (:3002) → seed a demo login. Parameterised via env vars (no hardcoded personal paths or secrets). |
| `relaunch-node.sh` | Tiny helper that loads a newline-delimited `KEY=value` env file and execs a Node service. |
| `carbonara-dev.env.example` | The **extra** Carbonara/AutoMD-SAXS env keys, on top of the base keys in [`../.env.example`](../.env.example). Copy + fill in locally; never commit a filled copy (it holds secrets). |

**Full step-by-step guide:** [`../../docs/handover/LOCAL_PODMAN.md`](../../docs/handover/LOCAL_PODMAN.md).

Quick start (after creating your env files):

```bash
WORKER_ENV=/path/to/worker.env \
BACKEND_ENV=/path/to/backend.env \
NODE_BIN_DIR=/path/to/node/bin \
infra/local-dev/launch-local-dev.sh
```

Secrets are supplied only through the two env files you create locally; they are
deliberately kept out of Git (see the repo `.gitignore`).
