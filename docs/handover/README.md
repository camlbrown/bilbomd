# BilboMD · Carbonara · AutoMD-SAXS — Handover Package

Handover documentation for the Diamond Light Source **B21** deployment of BilboMD extended
with a **Carbonara** coarse-grained modelling worker and an **AutoMD-SAXS** MD/SAXS worker.
Audience: B21 beamline staff and future maintainers who must operate, troubleshoot,
redeploy and extend the software **without** relying on its original developer.

> **Deployment status at a glance**
> - **Carbonara** — deployed and running on B21 Kubernetes (CPU). ✅
> - **AutoMD-SAXS** — **not** Kubernetes-configured; suited to HPC. Future-work guide only. ⚠

British English throughout. Facts are marked **[FACT]** (verified in code/cluster),
**[CLUSTER]** (last-observed, re-verify), **[DECISION]** (needs B21/IT) or **[REC]**.

**New here?** Read this page first — it's a ~5-minute overview — then jump to whichever
guide matches what you need to do (§6 at the bottom points you to the right one). Each doc
is self-contained and cross-links the others, so you don't have to read them in order.

> **📌 Inheriting this project / taking over from the original developer?**
> Start with **[`TAKEOVER_START_HERE.md`](TAKEOVER_START_HERE.md)** — a self-contained
> takeover plan (what's running, the one urgent action, and the decisions to make). Come
> back here for the detailed reference guides.

---

## Document index

| # | Doc | What it covers | Status |
|---|---|---|---|
| ★ | [`TAKEOVER_START_HERE.md`](TAKEOVER_START_HERE.md) | **New maintainer? Start here** — takeover plan, urgent action, decisions | ✅ written |
| ★ | [`HANDOVER_COMPLETE_SUMMARY.md`](HANDOVER_COMPLETE_SUMMARY.md) | One-page close-out: delivered / secured / outstanding decisions / sign-off | ✅ written |
| 0 | [`00_AUDIT_AND_GAP_REPORT.md`](00_AUDIT_AND_GAP_REPORT.md) | Read-only audit: verified facts, gaps, risks, decisions | ✅ written |
| 1 | this `README.md` | Overview, architecture, job lifecycle, index | ✅ written |
| 2 | [`USER_GUIDE.md`](USER_GUIDE.md) | Workflows (monomer/multimer/mixture), inputs, outputs, interpretation | ✅ written |
| 3 | [`LOCAL_PODMAN.md`](LOCAL_PODMAN.md) | Run the stack locally with Podman (Carbonara from source) | ✅ written |
| 4 | [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md) | Deploy/upgrade/rollback/smoke-test on B21 | ✅ written |
| 5 | [`KUBERNETES_INFRASTRUCTURE.md`](KUBERNETES_INFRASTRUCTURE.md) | Observed cluster reference (resources, storage, secrets, config) | ✅ written |
| 6 | [`DEVELOPER_GUIDE.md`](DEVELOPER_GUIDE.md) | Architecture conventions, image build chain, release workflow, upstream merges | ✅ written |
| 7 | [`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md) | Failure playbooks, observability, backup/restore, retention | ✅ written |
| 8 | [`REPOSITORY_OWNERSHIP.md`](REPOSITORY_OWNERSHIP.md) | Durable repo/registry/engine-fork ownership options | ✅ written |
| 9 | [`AUTOMD_SAXS_FUTURE_K8S.md`](AUTOMD_SAXS_FUTURE_K8S.md) | Future AutoMD-SAXS-on-k8s config guide (HPC vs k8s) | ✅ written |
| 10 | [`HANDOVER_CHECKLIST.md`](HANDOVER_CHECKLIST.md) | Acceptance checklist + test matrix with evidence | ✅ written |
| 11 | [`KNOWN_ISSUES_AND_DECISIONS.md`](KNOWN_ISSUES_AND_DECISIONS.md) | Technical debt + outstanding B21 decisions | ✅ written |

Existing in-repo docs this package consolidates (kept for background, not duplicated):
`INSTALL.md`, `docs/k8s/*` (prep-era notes + generic runbook), `docs/carbonara/UPSTREAM_REBASE_FINDINGS.md`,
`infra/carbonara/README.md`, `infra/docker-deploy-kit/README.md`, `infra/HELM_NOTES.md`,
`docs/bilbomd-architecture.drawio.png`.

---

## 1. What this project is

Upstream **BilboMD** (LBL / bl1231) models flexible biomolecules against SAXS data. This
fork adds two workers and the UI/API/schema to drive them:

- **Carbonara** — a coarse-grained (Cα) conformational-fitting engine
  ([Prior-Lab, Durham](https://github.com/Prior-Lab-Durham-University/carbonara)) that fits
  one or more structures to a SAXS curve, with optional all-atom reconstruction (cg2all) and
  per-model FoXS χ² scoring. Supports monomer, multimer and mixture workflows.
- **AutoMD-SAXS** — an explicit-solvent OpenMM MD + SAXS refinement worker (GPU/MD-heavy).

Everything shares one React UI, one Node/Express API, MongoDB (job/user records),
Redis+BullMQ (job queue) and a containerised worker image.

---

## 2. Components & ownership

| Component | Tech | Source location | Notes |
|---|---|---|---|
| UI | React + MUI + Vite, served by nginx | `apps/ui` | SPA; proxies `/api`→backend |
| API (backend) | Node/Express/TypeScript | `apps/backend` | REST + BullMQ producer; Mongoose |
| Shared schema | TypeScript | `packages/mongodb-schema`, `packages/bilbomd-types` | Mongo models + shared types |
| Worker | Node/TypeScript + baked scientific stack | `apps/worker`, pipelines in `apps/worker/src/services/pipelines` | BullMQ consumer; routes job type → pipeline |
| Carbonara wrappers | Python | `infra/carbonara/*.py` | BilboMD↔Carbonara glue (runner, setup, autoflex, guinier, pdbfixer, results); **source of truth**, baked into the image |
| Carbonara engine | C++ + Python | **external `~/carbonara-pseudoWaxsis`** (no remote) | Our patched fork of the Prior-Lab engine; **COPY'd into the worker image at build** — see ownership risk |
| AutoMD-SAXS | OpenMM/Python CLI | `infra/automd-saxs`, `apps/worker` | Not on k8s |
| DB / queue | MongoDB 8.3.2, Redis 8.8.0 | in-cluster Deployments | emptyDir on k8s (see infra doc) |
| Charts | Helm | `infra/helm-ui-smoketest` (**deployed**), `infra/helm` (legacy/fuller) | |
| Images | Podman-built, GitLab registry | dockerfiles in `apps/*`, `infra/carbonara`, `infra/automd-saxs` | `gitlab.diamond.ac.uk:5050/kri42825/bilbomd/*` |

Capability status: **complete** = Carbonara monomer/multimer/mixture fits + all-atom
reconstruction + PDBFixer/Guinier/auto-flex/PAE aids + feature-F (breaklink) opt-in toggle,
deployed on k8s. **Local/HPC only** = AutoMD-SAXS. **Experimental/optional** = the
`docker-deploy-kit` offline single-host bundle.

---

## 3. Architecture (logical)

```
                           ┌──────────────── B21 Kubernetes (namespace b21-beamline) ───────────────┐
  Browser ──port-forward──▶ │  bilbomd-ui (nginx)                                                   │
                           │     │ proxies /api                                                     │
                           │     ▼                                                                  │
                           │  backend (Node/Express) ──writes job + files──▶ MongoDB (emptyDir)     │
                           │     │  enqueues                                   PVC bilbomd-uploads   │
                           │     ▼                                            (20Gi netapp RWX)      │
                           │  Redis + BullMQ  ──job──▶ bilbomd-worker ──reads/writes──▲              │
                           │                               │  Carbonara (in-pod, CPU)  │             │
                           │                               └─ all-atom (cg2all) + FoXS │             │
                           └──────────────────────────────────────────────────────────┘             │
                                                                                                     │
  AutoMD-SAXS: same worker code path exists, but NOT deployed on k8s (HPC-suited).  ─────────────────┘
```

Local Podman mirrors this with host processes + podman Mongo/Redis; the only functional
difference is Carbonara runs in nested containers (`CARBONARA_EXEC=podman`) vs in-pod.
Full detail in [`KUBERNETES_INFRASTRUCTURE.md` §7](KUBERNETES_INFRASTRUCTURE.md).

---

## 4. End-to-end job lifecycle

1. **Upload & configure** — user submits a Carbonara job in the UI (structure(s) + SAXS +
   options: flexibility mode, mixture n, all-atom, feature-F, etc.).
2. **Validate** — backend validates (yup schema + numeric bounds + upload size limit),
   writes files to the uploads PVC and a `Job` doc to Mongo (`status: Submitted`).
3. **Queue** — backend enqueues on the BullMQ `bilbomd` queue (Redis), `attempts: 3`.
4. **Worker** — `bilboMdHandler` routes job type (`carbonara` / `automd-saxs`) to its
   pipeline. Carbonara: setup → coarse fit (`predictStructureQvary`, `fit_n_times` procs) →
   results parse → optional all-atom reconstruction (cg2all) + FoXS χ² → analysis.
5. **Outputs** — results written under the uploads PVC (`…/results/…`): per-run models,
   all-atom PDBs, χ², mixture weights, histograms, convergence; `status: Completed`.
6. **Retrieve** — user downloads the results tar / views analysis in the UI.

**Failure & retry paths:**
- A thrown error fails the BullMQ job; `attempts: 3` re-runs the **whole** job from scratch
  (expensive for long fits — see known issues). The Mongo `status` is set terminal on
  completion/known failure; a hard worker kill can leave `status: Running` (operator fixes
  via the cancel tool). Playbooks in [`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md).

---

## 5. Relationship to upstream BilboMD & merge policy

- `origin` is a **personal** fork (`camlbrown/bilbomd`); `upstream` is `bl1231/bilbomd`
  (push-disabled). The Carbonara/AutoMD-SAXS work lives on branch `feature/updated-carbonara`.
- Future upstream changes should be evaluated against `docs/carbonara/UPSTREAM_REBASE_FINDINGS.md`
  and merged via a controlled rebase (the Carbonara engine fork is tracked separately — it is
  **not** part of this Git repo; it is copied into the worker image at build time).
- The durable-ownership plan (moving off personal accounts, homing the engine fork) is the
  subject of [`REPOSITORY_OWNERSHIP.md`](REPOSITORY_OWNERSHIP.md) and is the **top handover
  priority**.

---

## 6. Where to start

- **Operate B21 today** → [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md) +
  [`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md).
- **Run it locally** → [`LOCAL_PODMAN.md`](LOCAL_PODMAN.md).
- **Change the code / ship an image** → [`DEVELOPER_GUIDE.md`](DEVELOPER_GUIDE.md).
- **Understand the risks & decisions** → [`00_AUDIT_AND_GAP_REPORT.md`](00_AUDIT_AND_GAP_REPORT.md)
  + [`KNOWN_ISSUES_AND_DECISIONS.md`](KNOWN_ISSUES_AND_DECISIONS.md).
