# Developer & Release Guide

How to change the code and get it safely to B21. Traces a small change from source to
cluster, documents the image build chain, and explains what must change when extending the
system.

---

## 1. Repository layout (monorepo, pnpm workspaces)

```
apps/
  ui/        React + MUI + Vite SPA            → image bilbomd-ui (nginx)
  backend/   Node/Express/TS API + BullMQ      → image bilbomd-backend
  worker/    Node/TS BullMQ consumer + science → image bilbomd-worker (base of the chain)
packages/
  mongodb-schema/  Mongoose models + interfaces (shared by backend + worker)
  bilbomd-types/   shared TS types
infra/
  carbonara/       Carbonara wrapper scripts (*.py) + Dockerfiles   ← source of truth for wrappers
  automd-saxs/     AutoMD-SAXS image layer
  helm-ui-smoketest/  DEPLOYED Helm chart (release bilbomd-ui)
  helm/            legacy/fuller chart (not deployed — see decision D10)
  local-dev/       local Podman dev stack (launcher + env template)
docs/handover/     this package
```

Conventions: TypeScript throughout the JS tiers; Carbonara glue is Python wrappers in
`infra/carbonara/` (baked into the worker image, overridable via `CARBONARA_*_MOUNT` for
local dev); the Carbonara **engine** (C++/Python) is an **external fork**, not in this repo.

---

## 2. Local development

See [`LOCAL_PODMAN.md`](LOCAL_PODMAN.md). Build + run from source with
`infra/local-dev/launch-local-dev.sh`. Per-package build:

```bash
pnpm -F @bilbomd/<pkg> build     # e.g. worker, backend, mongodb-schema, ui
pnpm -F @bilbomd/worker exec vitest --run <file>   # worker unit tests (vitest)
```

Always build `mongodb-schema` (and `bilbomd-types`) before `worker`/`backend` when their
shared types change.

---

## 3. Where to make common changes

| Change | Edit |
|---|---|
| UI form/field | `apps/ui/src/features/<feature>/…` (+ RTK slice in `apps/ui/src/slices`) |
| API validation | `apps/backend/src/validation/*` (yup) + controller in `apps/backend/src/controllers/jobs/*` |
| Persisted job field | `packages/mongodb-schema/src/models/Job.ts` + `src/interfaces/*` (then rebuild schema) |
| Worker pipeline | `apps/worker/src/services/pipelines/bilbomd-*.ts`; helpers in `services/functions` |
| Carbonara behaviour | `infra/carbonara/*.py` (wrappers) and/or the engine fork (C++/Python) |
| Worker config/env | `apps/worker/src/config/config.ts` (reads env) + chart `values.yaml` `config:` |

**Worked example — a new opt-in job parameter** (the feature-F toggle `split_long_linkers`
is the reference implementation, commit `bb71350a`). It touched, in order:
1. `packages/mongodb-schema` interface + `Job.ts` field
2. backend yup schema + controller (`toBoolean(req.body.…)`)
3. UI validation schema + form control
4. worker `buildCarbonaraJobJson` (emit into `job.json` parameters) + pipeline pass-through
5. Carbonara runner (`build_setup_command` → CLI flag)

Any new job parameter follows the same 5-layer path.

---

## 4. Registering a new worker / job type

1. Add a pipeline `apps/worker/src/services/pipelines/bilbomd-<type>.ts`.
2. Register it in `apps/worker/src/workerHandlers/bilboMdHandler.ts` (the `type → pipeline`
   map; current: `carbonara`, `automd-saxs`).
3. Backend: a controller that builds the job + `queueJob(...)` onto the `bilbomd` queue
   (`apps/backend/src/queues/bilbomd.ts`), plus validation + a Mongo discriminator if needed.
4. If it needs its **own** queue/concurrency (e.g. previews), add a Queue + Worker (see the
   `carbonara-preview/autoflex/pdbfixer/guinier` workers) and register in `worker.ts`.
5. UI: a job form + RTK slice endpoints.
6. New env/resources → `config.ts` + chart `values.yaml`.

Adding a **GPU** worker (e.g. AutoMD-SAXS on k8s) additionally needs chart GPU resources +
quota — see [`AUTOMD_SAXS_FUTURE_K8S.md`](AUTOMD_SAXS_FUTURE_K8S.md).

---

## 5. Image build chain (verified)

The cluster never builds code — you build images with Podman and push to the registry.

**Worker image = a 3-step chain** (`infra/carbonara/README.md`):

```
1. apps/worker/bilbomd-worker.dockerfile        → branch worker            (localhost/bilbomd-worker-branch:<tag>)
2. infra/automd-saxs/Dockerfile                 → + AutoMD-SAXS            (BASE_IMAGE = step 1)
3. infra/carbonara/bilbomd-worker-carbonara.dockerfile → + Carbonara      (BASE_IMAGE = step 2) = deploy worker (~23 GB)
```

Step 3's build context must contain the **Carbonara engine source** (`COPY Carbonara
/opt/carbonara`) plus the wrapper scripts from `infra/carbonara/*.py`:

```bash
mkdir -p build-ctx && cd build-ctx
git clone <DIAMOND_CARBONARA_FORK_URL> Carbonara      # the patched engine fork (record the commit!)
git -C Carbonara checkout <recorded-commit>
cp <repo>/infra/carbonara/*.py .                      # wrappers = source of truth
podman build -f <repo>/infra/carbonara/bilbomd-worker-carbonara.dockerfile \
  --build-arg BASE_IMAGE=<step2-image> -t <registry>/bilbomd-worker:<TAG> .
```

UI + backend are single Dockerfiles (`apps/ui/bilbomd-ui.dockerfile`,
`apps/backend/bilbomd-backend.dockerfile`).

A committed **reference build script** runs this whole chain + backend + UI:
`infra/carbonara/build-worker-images.sh` (parameterised via `REPO`/`WT`/`CB`/`TAG`/`REGISTRY`;
see its header). And `infra/carbonara/sync-carbonara.sh` is a read-only report of how a fresh
upstream Carbonara differs from the image source + our wrappers (run it before an
upstream merge — §8).

**Thin overlay pattern** (used repeatedly this project for fast iteration): for a change
that only touches the worker dist or a wrapper, build a tiny image `FROM` the last full
worker tag that `COPY`s the changed files — avoids a full 23 GB rebuild. The exact recipes
that built the currently-deployed `updated-carbonara-20261027` images are committed as a
reference in **`infra/carbonara/overlays/`** (worker/backend/ui + README).

> **Reproducibility (P1):** record the exact engine-fork commit per image tag. Today the
> engine is cloned/copied ad hoc from `~/carbonara-pseudoWaxsis`; pin it to the durable
> fork + commit — see [`REPOSITORY_OWNERSHIP.md`](REPOSITORY_OWNERSHIP.md) §4.

---

## 6. Tag, push, deploy

- **Immutable dated tags**, never `latest` (the deployed convention:
  `updated-carbonara-YYYYMMDD`). Record digests where practical.
- Push to the registry (currently personal — see D3):
  ```bash
  podman push <registry>/bilbomd-worker:<TAG>
  podman push <registry>/bilbomd-backend:<TAG>
  podman push <registry>/bilbomd-ui:<TAG>
  ```
- Bump `infra/helm-ui-smoketest/values.yaml` tags + deploy with explicit `--set` (see the
  `--set` gotcha in [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md) §2).

**Safe path to production:** test locally (Podman) → push images → `helm upgrade` →
`rollout status` → smoke test → if bad, `helm rollback`. Never rely on mutable tags.

---

## 7. Git / PR / release workflow (recommended)

- Branch off the canonical branch; PR + review; protected `main` (decision D8).
- Tag deployed states to match image tags (e.g. `v-b21-2026-10-27` ↔
  `updated-carbonara-20261027`); keep a changelog (the repo uses Changesets — see
  `.changeset/`).
- **Never commit** `apps/ui/vite.config.ts` (local dev-proxy edits) or any `.env`/secret.

---

## 8. Evaluating upstream BilboMD changes

`upstream` = `bl1231/bilbomd` (push-disabled). Evaluate incoming changes against
`docs/carbonara/UPSTREAM_REBASE_FINDINGS.md`; merge via a controlled rebase of the
canonical branch. The Carbonara **engine** fork tracks the Prior-Lab upstream separately
(rebase there, then rebuild the worker image). Upstream the generic engine fixes (a bug
report for the buffer-overflow fix is committed at
`docs/carbonara/carbonara_generate_structure_bug_report.txt`).
