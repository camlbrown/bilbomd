# BilboMD–Carbonara–AutoMD-SAXS — Handover Audit & Gap Report

**Status:** Step 1 deliverable (read-only audit). For review *before* the full handover
documentation set is written. No live systems or remote repositories were modified
to produce this report.

**Date of audit:** 2026-11-19

> **Update (2026-11-26):** this is the original starting-state audit, kept as the record.
> Several gaps noted below have since been **addressed** — the local Podman dev stack and
> image build/overlay scripts are now committed (`infra/local-dev/`, `infra/carbonara/`),
> and the source repo, Carbonara engine fork and deployed images are preserved as offline
> bundles/tarballs for handover. For the **current** state see
> [`HANDOVER_COMPLETE_SUMMARY.md`](HANDOVER_COMPLETE_SUMMARY.md). The remaining open items
> are the B21 ownership/persistence/access **decisions**.

**Conventions:** findings are tagged **[FACT]** (verified in code/repo this turn),
**[CLUSTER]** (last-observed cluster state, re-verify at handover), **[DECISION]**
(needs B21/IT input) or **[REC]** (recommendation).

---

## 1. Executive summary

The application code, image build recipes and the deployed Helm chart are all present
and committed in the working repository, and the B21 Kubernetes deployment of the
**Carbonara** path is live and consistent (UI + backend + worker on one image tag).
The project is in good shape to document.

The handover risk is **not** the code — it is that several things reproduction depends
on live **only on the original developer's personal workstation and personal accounts**:

1. The **Carbonara engine source fork** (with our patches) lives outside the repo at
   `~/carbonara-pseudoWaxsis` with **no git remote** — it exists in exactly one place.
2. The **local Podman dev stack** (launch/relaunch scripts, env files) lives only under
   `/scratch/kri42825/tmp/…`, not in the repo.
3. The **GitHub origin** (`camlbrown/bilbomd`) and the **GitLab image registry**
   (`gitlab.diamond.ac.uk:5050/kri42825/…`) are both under personal namespaces.

These are exactly the "survives the original developer losing access" concerns the
handover brief centres on. They are addressable and none block documentation.

---

## 2. Repository identity (verified)

- **[FACT] Active working repo:** `/home/kri42825/bilbomd-automd-saxs`
- **[FACT] Remotes:**
  - `origin` → `git@github.com:camlbrown/bilbomd.git` (personal GitHub account)
  - `upstream` → `https://github.com/bl1231/bilbomd.git` (official BilboMD; push disabled)
- **[FACT] Current branch:** `feature/updated-carbonara`, in sync with
  `origin/feature/updated-carbonara` (0 ahead / 0 behind). HEAD `bb71350a`.
- **[FACT] Other branches:** `main`, `feature/carbonara-worker`,
  `feature/automd-saxs-worker`, `integration/k8s-carbonara-automdsaxs` (all also on origin).
  → The **integration branch name in historical notes is `integration/k8s-carbonara-automdsaxs`**,
  but the branch actually carrying the current deployed code is **`feature/updated-carbonara`**.
  This needs to be stated clearly in the handover (which branch is authoritative).
- **[FACT] Tags:** `v0.0.1 v0.0.2 v2.4.6 v2.6.1 v2.7.1 v2.18.0` plus
  `backup/pre-k8s-automd-saxs-worker`. No release tag corresponds to the current
  Carbonara/AutoMD-SAXS work — versioning/release policy is a gap (Workstream 5).
- **[FACT] No submodules, no Git LFS.**

**[DECISION]** Which branch is the canonical handover branch, and should it be merged to
`main` / tagged a release before handover?

---

## 3. What is deployed on B21 (Carbonara) — verified facts + last-observed cluster state

- **[FACT] Deployed Helm chart:** `infra/helm-ui-smoketest/` (chart name `bilbomd-ui`).
  There is a *second*, fuller chart at `infra/helm/` (chart name `bilbomd`, with
  `values-dev/prod/diamond.yaml`) that is **not** the one driving the B21 release. The
  handover must state that `helm-ui-smoketest` is authoritative for B21 and clarify the
  status of `infra/helm` (legacy/alternative — **[DECISION]** keep, or remove to avoid
  confusion?).
- **[FACT] Chart templates present:** UI, backend, worker, mongo, redis, configmap,
  service(s), uploads PVC. Image tags in `values.yaml` are all
  `updated-carbonara-20261027`.
- **[CLUSTER] Namespace `b21-beamline`, release `bilbomd-ui`.** Last observed (this
  session): `bilbomd-ui`, `bilbomd-backend`, `bilbomd-worker` all running image tag
  `updated-carbonara-20261027`; mongo `8.3.2`, redis `8.8.0`. Re-verify at handover with:
  `kubectl -n b21-beamline get deploy -o wide`.
- **[FACT] Image registry (consistent across repo):**
  `gitlab.diamond.ac.uk:5050/kri42825/bilbomd/{bilbomd-ui,bilbomd-backend,bilbomd-worker}`.
  **Personal GitLab namespace `kri42825`.**
- **[FACT] Image tagging is immutable/dated** (e.g. `updated-carbonara-20261027`), not
  `:latest` — good practice, consistent with the brief. Worker uses
  `pullPolicy: IfNotPresent` (≈23 GB image); UI/backend `Always`.

---

## 4. AutoMD-SAXS Kubernetes status (verified — matches the brief)

- **[FACT] AutoMD-SAXS is NOT configured as a Kubernetes worker.** The deployed chart
  contains only *environment-variable* references (`AUTOMD_SAXS_BIN` in the ConfigMap,
  and comments noting GPU as a future "Phase 3d"). There is **no** AutoMD-SAXS
  Deployment/Job template, **no** GPU request, and **no** k8s smoke test for it.
- **[FACT]** The worker *image* contains the `automd-saxs` binary, and the worker code
  registers an `automd-saxs` job type, but on the cluster the worker runs **CPU-only for
  Carbonara**. AutoMD-SAXS is MD-heavy and HPC-suited.
- **[REC]** Handover docs must present AutoMD-SAXS **only** as a *future* k8s-config guide
  and as a currently-supported worker in local/HPC contexts — never as a working cluster
  procedure or acceptance test. (Explicit brief requirement.)

---

## 5. Build & reproducibility (verified) — the main risk area

- **[FACT] Image build recipes are committed**, including the Carbonara worker chain:
  - `apps/worker/bilbomd-worker-base.dockerfile`, `bilbomd-worker.dockerfile`,
    `bilbomd-openmm.dockerfile`
  - `infra/automd-saxs/Dockerfile`
  - `infra/carbonara/bilbomd-worker-carbonara.dockerfile`,
    `Dockerfile.carbonara-allatom-runtime`
  - UI/backend dockerfiles committed.
- **[FACT] CRITICAL — the Carbonara C++/Python engine source is NOT in this repo.**
  The Carbonara worker Dockerfile does `COPY Carbonara /opt/carbonara`, i.e. it expects
  the engine source to be placed into the build context by hand
  (`infra/carbonara/README.md`: `git clone <upstream-carbonara-repo> Carbonara`). The
  actual source used for the deployed images lives at **`~/carbonara-pseudoWaxsis`**, a
  **separate git repo with NO remote**, carrying local-only commits that are **not**
  upstream:
  - `d21251d` feature F (breaklink) in `setup_carbonara.py`
  - `8d09732` `Flexible_generator.cpp` buffer-overflow fix (deep-path crash)
  - `f0f941e` fail-loud guard in `generate_random_structures`
  → If this workstation is lost, **the exact engine that produced the B21 images cannot be
  rebuilt.** This is the single highest-priority handover action.
  **[DECISION]** Where should the engine fork live durably (Diamond-owned mirror of the
  Prior-Lab Carbonara with these patches as a branch, plus the bug report already written
  for upstream)?
- **[FACT] Build context staging + build scripts** used this session live under
  `/scratch/kri42825/tmp/…` (e.g. the worker build chain, overlay Dockerfiles) — ad-hoc,
  not committed. The *committed* dockerfiles are the source of truth, but the exact
  end-to-end "how the 23 GB worker was assembled" wants capturing in the DEVELOPER_GUIDE.
  > **Update (2026-11-23):** addressed — sanitised reference build script committed at
  > `infra/carbonara/build-worker-images.sh`, the deployed-image overlay recipes at
  > `infra/carbonara/overlays/`, and `infra/carbonara/sync-carbonara.sh`. The **engine
  > source** itself remains off-repo (that is the separate, still-open P1 item above).

---

## 6. Local Podman dev stack (verified) — second reproducibility gap

> **Update (2026-11-23):** this gap is now **closed**. Sanitised, parameterised launchers
> and an env template are committed under `infra/local-dev/`
> (`launch-local-dev.sh`, `launch-automd-saxs-local.sh`, `relaunch-node.sh`,
> `carbonara-dev.env.example`), and the operator tool at
> `infra/helm-ui-smoketest/cancel-bilbomd-job.sh`. Real env files (with secrets) remain
> out of Git by design. The original findings below are retained as the step-1 record.

- **[FACT] The local dev launcher and env files are NOT in the repo.** They live only on
  the personal workstation:
  - `/scratch/kri42825/tmp/bilbo-host/launch-local-dev.sh` (one-command bring-up — written
    this project, **uncommitted**)
  - `/scratch/kri42825/tmp/relaunch.sh`, `vite-relaunch.sh`
  - `/scratch/kri42825/tmp/worker.environ.updated-carbonara`, `backend.environ`
    (contain DB creds / JWT secrets — correctly kept out of git, but there is no committed
    *template* for them either)
- **[FACT] `INSTALL.md`** (committed, 300 lines) documents a *different* local path:
  upstream BilboMD via `ghcr.io` pre-built images + `docker compose`. It does **not** cover
  the Carbonara-from-source Podman workflow this project uses.
- **[REC]** The LOCAL_PODMAN handover guide must (a) commit a sanitised
  `launch-local-dev.sh` + `*.environ.example` templates into the repo, and (b) reconcile
  with `INSTALL.md` (link, don't duplicate).

---

## 7. Secrets & hygiene (verified — no leaked secrets found)

- **[FACT] No secret values found committed.** Pattern matches resolved to: `.env.example`
  templates, GitHub Actions using `${{ secrets.* }}` references, Dockerfile `ARG` names,
  and source referencing env-var *names*. `.gitignore` correctly ignores `.env*`,
  `secrets`, `helm-secrets`, kube configs.
- **[FACT] `apps/ui/.env` is committed but non-secret by design** — it holds only `VITE_*`
  public build-time config and carries an explicit "DO NOT PUT SENSITIVE INFORMATION"
  header.
- **[FACT] k8s secret model is correct:** the chart references a pre-created Secret
  `bilbomd-secrets` (`secretName`) and an image-pull Secret via `imagePullSecrets`; values
  are supplied out-of-band, not in git. Handover will document *how authorised staff
  create/obtain* these, not the values.
- **[FACT] Untracked junk to clean (not deleting without approval):**
  - `apps/worker/undefined/` — stray log dir (logger wrote to literal `./undefined/`); 16 KB, harmless, should be removed + root-caused.
  - `docs/k8s/.*.swp`, `infra/helm/.values-diamond.yaml.swp` — vim swap files.
  - Loose notes: `k8s_login_issue.txt`, `new_carbonara_notes_CLAUDE.md`,
    `docs/k8s/DEPLOY_MEETING_HANDOFF.txt`, `infra/automd-saxs/DEMO_IMAGE_RECOVERY.txt`.
  - `infra/helm-ui-smoketest/cancel-bilbomd-job.sh` — a **useful** operator tool written
    this project, currently **untracked**; recommend committing it (operator runbook will
    reference it).
  - `apps/ui/vite.config.ts` — modified (local dev-proxy port only); **must not be
    committed** (standing rule).
  **[DECISION]** Approve cleanup of the junk items above?

---

## 8. Existing documentation (verified) — consolidate, don't duplicate

Relevant existing docs found (to reuse/supersede):

| Path | What it is | Handover disposition |
|---|---|---|
| `docs/k8s/K8S_DEPLOYMENT_RUNBOOK.md` (566 lines) | Generic deploy runbook with **placeholders** (`<NAMESPACE>`, `<DIAMOND_REGISTRY>`, example ns `bilbomd`) | Supersede with a KUBERNETES_DEPLOYMENT guide using the **real** `b21-beamline` / `bilbomd-ui` / `helm-ui-smoketest` values; keep the generic one or fold in. |
| `docs/k8s/K8S_READINESS_AUDIT.md`, `K8S_PHASE2_PREP_PLAN.md`, `K8S_MEETING_CHECKLIST.md`, `CARBONARA_DEV_HANDOFF.md`, `CARBONARA_DEV_FINDINGS_HANDOFF.md`, `K8S_GIT_INTEGRATION_PROCEDURE.md`, `DAVID_QUESTIONS_ingress_auth.md` | Prep-era working notes | Mine for facts; mark superseded; link from index. |
| `docs/carbonara/UPSTREAM_REBASE_FINDINGS.md` | Upstream rebase analysis | Reuse in DEVELOPER_GUIDE (upstream-merge section). |
| `INSTALL.md` | Upstream ghcr.io + compose local install | Link from LOCAL_PODMAN; clarify it is the upstream path, not the Carbonara-from-source path. |
| `infra/carbonara/README.md`, `infra/docker-deploy-kit/README.md`, `infra/HELM_NOTES.md` | Build/offline-kit/helm notes | Reuse; cross-link. |
| `docs/bilbomd-architecture.drawio.png`, `docs/bilbomd-comp-details.drawio.png` | Existing architecture diagrams (upstream) | Extend/annotate for the Carbonara + AutoMD-SAXS additions rather than drawing from scratch. |
| `CLAUDE.md` | Repo/agent instructions | Keep; not a handover doc. |

**[REC]** Target doc set under `docs/handover/` with a single `README.md` index, linking
back to the above rather than copying them.

---

## 9. Gaps & risks (prioritised)

| # | Gap / risk | Severity | Owner candidate |
|---|---|---|---|
| 1 | Carbonara engine fork (`~/carbonara-pseudoWaxsis`, no remote) exists only on the personal workstation; required to rebuild the deployed worker image | **Critical** | Dev + Diamond IT |
| 2 | GitHub origin (`camlbrown/bilbomd`) + GitLab registry (`kri42825/…`) are personal accounts | **Critical** | Diamond IT / B21 |
| 3 | ~~Local Podman dev stack scripts + env templates not committed (only in `/scratch`)~~ **— RESOLVED 2026-11-23: committed under `infra/local-dev/`** | ~~High~~ Done | Dev |
| 4 | No release tag / version for the current work; branch authority (`feature/updated-carbonara` vs `main`/integration) unclear | High | B21 |
| 5 | Deployed k8s reality not captured in a current doc (existing runbook is a placeholder template) | High | Dev (this handover) |
| 6 | Local Carbonara-from-source workflow undocumented (INSTALL.md is the upstream path) | Medium | Dev (this handover) |
| 7 | Backup/restore responsibility for Mongo/Redis/uploads PVC undefined | Medium | B21 |
| 8 | Untracked junk + a useful untracked operator script (`cancel-bilbomd-job.sh`) | Low | Dev |
| 9 | AutoMD-SAXS k8s config is future work (correctly not deployed) — needs a clearly-labelled future guide, not an acceptance item | Medium (doc) | Dev (this handover) |

---

## 10. Decisions required from B21 / Diamond IT (collected)

- **[DECISION]** Durable home for the **source repo** (transfer to a Diamond/B21 GitHub org,
  Diamond-owned mirror, or GitLab project) — and the relationship to upstream `bl1231/bilbomd`.
- **[DECISION]** Durable home for the **Carbonara engine fork** + how our patches relate to
  the Prior-Lab upstream (a bug report is already drafted for the overflow fix).
- **[DECISION]** Durable **image registry** namespace (move off personal `kri42825/…`).
- **[DECISION]** Named **maintainer(s)** and cluster access/RBAC owners.
- **[DECISION]** **Backup/restore** ownership for Mongo, Redis and the uploads PVC.
- **[DECISION]** Canonical **branch + release/versioning** policy; protected branches.
- **[DECISION]** Fate of the second chart (`infra/helm`) and the junk/untracked files.
- **[DECISION]** Support arrangement after handover; licence review (LBL/BilboMD upstream +
  Carbonara third-party).

---

## 11. Proposed handover documentation structure

Under `docs/handover/` (single index `README.md`), consolidating existing docs:

1. `README.md` — index + project overview + architecture (extend existing diagrams)
2. `USER_GUIDE.md` — supported workflows (monomer/multimer/mixture), inputs, outputs,
   interpretation; link the tutorial videos
3. `LOCAL_PODMAN.md` — Carbonara-from-source Podman stack (commit `launch-local-dev.sh` +
   env templates); cross-link `INSTALL.md`
4. `KUBERNETES_DEPLOYMENT.md` — **real** B21 install/upgrade/rollback/smoke test
5. `KUBERNETES_INFRASTRUCTURE.md` — observed cluster reference (resources, storage,
   secrets model, config settings + how to change/validate/rollback)
6. `DEVELOPER_GUIDE.md` — architecture conventions, add-a-worker/endpoint/form, **image
   build chain**, upstream-merge policy, release workflow
7. `OPERATIONS_RUNBOOK.md` — failure playbooks (incl. the job-cancel tool), observability,
   backup/restore, retention/cleanup
8. `REPOSITORY_OWNERSHIP.md` — ownership options/trade-offs, engine-fork durability,
   registry move, tested clone-from-clean-account procedure
9. `AUTOMD_SAXS_FUTURE_K8S.md` — clearly-labelled future config guide (HPC vs k8s,
   GPU/MD/storage/checkpointing, Helm changes, validation) — **not** a current procedure
10. `HANDOVER_CHECKLIST.md` — acceptance checklist + test matrix (Carbonara k8s job;
    AutoMD-SAXS only in a verified supported environment)
11. `KNOWN_ISSUES_AND_DECISIONS.md` — technical debt + the open decisions above

---

## 12. Recommended next actions (for your approval before I proceed)

1. **Approve the doc structure** in §11 (or adjust).
2. **Prioritise the two critical reproducibility gaps** (engine fork + personal accounts) —
   these are B21/IT decisions; I will draft `REPOSITORY_OWNERSHIP.md` with options but will
   **not** execute any transfer/push/registry change without explicit approval.
3. **Approve committing** the local-dev launcher + env *templates* and the
   `cancel-bilbomd-job.sh` operator tool into the repo (improves reproducibility).
4. **Approve cleanup** of the untracked junk (§7) — I will only remove items you confirm.
5. Tell me whether I may run **read-only `kubectl`** against `b21-beamline` to capture the
   live infrastructure reference (resources, PVCs, services) for KUBERNETES_INFRASTRUCTURE,
   or whether you will paste those outputs (as we have done before).

Nothing in steps 2–5 will be actioned until you approve.
