# Local Podman Installation & Use (Carbonara from source)

Run the full BilboMD stack on a local Linux machine with Podman, building the TypeScript
services from source and running Carbonara jobs in the same worker image deployed to B21.
This is the recommended environment for developing/testing changes before they reach the
cluster.

> This is distinct from the upstream [`INSTALL.md`](../../INSTALL.md), which runs
> **pre-built upstream images via `docker compose` from `ghcr.io`** and does **not** include
> the Carbonara-from-source path. Use `INSTALL.md` for a quick upstream demo; use this guide
> for Carbonara/AutoMD-SAXS development.

The committed reference assets live in [`infra/local-dev/`](../../infra/local-dev/).

---

## 1. Prerequisites

| Need | Notes |
|---|---|
| Linux + Podman (rootless OK) | Runs mongo/redis containers and (in local mode) nested Carbonara containers |
| Node.js (match the repo; this project used 24.x) + `pnpm` (via corepack) | Builds `apps/*` + `packages/*` |
| The Carbonara worker image | Either pull the deployed tag from the registry, or build it (see `DEVELOPER_GUIDE.md`). Tag referenced by `CARBONARA_IMAGE`. |
| Disk | The worker image is ~23 GB; ensure your Podman graph root has room (this project used a `/scratch` graph root) |
| GPU | Not required for Carbonara (CPU). Only AutoMD-SAXS needs a GPU |

---

## 2. One-time setup

```bash
git clone <SOURCE_URL> bilbomd && cd bilbomd
git checkout <canonical-branch>          # currently feature/updated-carbonara
corepack enable && pnpm install          # install workspace deps
```

Start the backing containers (names/ports are configurable — see the launcher vars):

```bash
# MongoDB on host :28017, Redis on host :7379 (example ports used by this project)
podman run -d --name bilbomd-local-mongodb-1 -p 28017:27017 \
  -e MONGO_INITDB_ROOT_USERNAME=<user> -e MONGO_INITDB_ROOT_PASSWORD=<pass> mongo:8.3.2
podman run -d --name bilbomd-local-redis-1 -p 7379:6379 redis:8.8.0
```

(Or adapt the committed `infra/docker-compose.local.yml` for the backing services.)

---

## 3. Environment files (secrets stay local)

Create two newline-delimited `KEY=value` env files — **never commit them**:

- **backend env** — base keys from [`infra/.env.example`](../../infra/.env.example)
  (Mongo/Redis/JWT/session/etc.), with `MONGO_HOSTNAME=localhost`, `MONGO_PORT=28017`,
  `REDIS_HOST=localhost`, `REDIS_PORT=7379`.
- **worker env** — the same base **plus** the Carbonara/AutoMD keys from
  [`infra/local-dev/carbonara-dev.env.example`](../../infra/local-dev/carbonara-dev.env.example):
  `CARBONARA_EXEC=podman`, `CARBONARA_CONTAINER_BIN=podman`,
  `CARBONARA_IMAGE=<registry>/bilbomd-worker:<tag>`, and (optionally) the
  `CARBONARA_*_MOUNT` dev overlays to iterate on wrapper scripts without rebuilding.

The repo `.gitignore` already excludes `.env*`, `secrets`, `helm-secrets`.

---

## 4. Start the stack

```bash
WORKER_ENV=/path/to/worker.env \
BACKEND_ENV=/path/to/backend.env \
NODE_BIN_DIR=/path/to/node/bin \
infra/local-dev/launch-local-dev.sh
```

What it does (see the script header for the full list): ensures mongo/redis are up →
builds the dist (`SKIP_BUILD=1` to skip) → starts worker (:3000), backend (:3500), vite UI
(:3002) → seeds a demo login. On success it prints:

```
UI:      http://localhost:3002
Login:   http://localhost:3002/auth/carbonara-demo-view   (demo user carbonara.demo@example.com)
backend: http://localhost:3500/healthcheck
```

Override any of `REPO, WORK_DIR, MONGO_C, REDIS_C, MONGO_PORT, REDIS_PORT, UI_PORT,
DEMO_EMAIL, DEMO_OTP` via environment.

---

## 5. Health, logs, smoke test

```bash
curl -s http://localhost:3500/healthcheck          # {"app":"healthy","mongo":"connected"}
ss -ltn | grep -E ':3000|:3500|:3002'              # worker / backend / UI listening
tail -f "$WORK_DIR/logs/worker.log"                # worker activity (WORK_DIR default: $TMPDIR/bilbomd-local-dev)
```

**Smoke test:** open the UI, log in via the demo link, submit a small Carbonara monomer job
(short SAXS, low fit count/steps), and confirm it reaches results + all-atom output. Expected
worker log markers: `start carbonara-run` → `end carbonara-run` →
`start carbonara-reconstruct` → `reconstruction: N model(s)` → `Finished job`.

---

## 6. Iterating on code

- **TypeScript (UI/API/worker):** the UI hot-reloads via vite. For backend/worker changes,
  rebuild + relaunch: re-run `launch-local-dev.sh` (omit `SKIP_BUILD`).
- **Carbonara wrapper scripts** (`infra/carbonara/*.py`): set the `CARBONARA_*_MOUNT` vars so
  the host copies overlay the baked ones — no image rebuild needed.
- **Carbonara engine (C++/Python in the fork):** requires rebuilding the worker image with
  `infra/carbonara/build-worker-images.sh` (see `DEVELOPER_GUIDE.md` §5); the engine source
  is the external fork, not this repo.

---

## 6a. Running the AutoMD-SAXS worker locally

AutoMD-SAXS is **not** a Kubernetes workload (see `AUTOMD_SAXS_FUTURE_K8S.md`) but runs
locally. It uses the **same** host stack; the worker invokes the committed shim
`infra/automd-saxs/automd-saxs-run` (documented in `apps/worker/AUTOMD_SAXS_RUN.md`), which
runs the `automd-saxs` CLI inside the AutoMD-SAXS runtime image. Launch it with the
committed reference launcher:

```bash
WORKER_ENV=/path/to/worker.env BACKEND_ENV=/path/to/backend.env \
AUTOMD_SAXS_IMAGE=localhost/bilbomd-automd-saxs:dev AUTOMD_SAXS_GPU=1 \
infra/local-dev/launch-automd-saxs-local.sh      # AUTOMD_SAXS_GPU=0 for CPU
```

A GPU is required for `AUTOMD_SAXS_GPU=1`; use `0` for a CPU-only (slow) smoke test. The
AutoMD-SAXS env keys are documented in `infra/local-dev/carbonara-dev.env.example`.

---

## 7. Stop / reset

```bash
# stop host services (the launcher also stops previous ones on each run)
pkill -f apps/worker/dist/worker.js ; pkill -f apps/backend/dist/server.js ; pkill -f vite/bin/vite
# stop backing containers (data is in the containers; remove to reset test data)
podman stop bilbomd-local-mongodb-1 bilbomd-local-redis-1
# full reset of test data:
podman rm -f bilbomd-local-mongodb-1 bilbomd-local-redis-1
```

To cancel a stuck local job without a full reset, the operator tool works locally too (it
talks to the backend process): see [`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md).

---

## 8. Relationship to k8s

The local stack runs the **same worker image** as B21; the only intended functional
difference is `CARBONARA_EXEC=podman` (nested containers) vs `inprocess` (in-pod). This makes
local a faithful pre-cluster test bed. See
[`KUBERNETES_INFRASTRUCTURE.md` §7](KUBERNETES_INFRASTRUCTURE.md).
