# Handover Acceptance Checklist & Test Matrix

Evidence-based sign-off. A maintainer independent of the original developer should work
through this. **Do not mark a test passed unless it was run and observed.** Statuses:
✅ pass · ❌ fail · ⛔ blocked · ⬜ not yet attempted.

> **AutoMD-SAXS is NOT part of the Kubernetes acceptance set** — it is not deployed on k8s.
> Validate AutoMD-SAXS only in a currently-supported environment (local/HPC) **if** that is
> independently verified; otherwise mark its row ⛔ (not applicable to this handover).

---

## 1. Acceptance checklist

| # | Item | How to verify | Evidence/notes | Status |
|---|---|---|---|---|
| 1 | Clean clone from a Diamond-owned source | `REPOSITORY_OWNERSHIP.md` §7 on a fresh account | Repo is publicly clonable from GitHub + offline `bilbomd-app-repo.bundle` on handover storage; a **Diamond-owned** home still pending (D1) | ⛔ |
| 2 | Engine fork clonable from a durable home | clone the Diamond Carbonara fork at the recorded commit | Offline `carbonara-engine-fork.bundle` exists on handover storage (restorable now); a **durable Diamond home** still pending (D2/T2) | ⛔ |
| 3 | Local Podman install + smoke test | `LOCAL_PODMAN.md` §2–5; run a small Carbonara monomer | committed stack `infra/local-dev/` | ⬜ |
| 4 | Worker/UI/backend images rebuildable | `DEVELOPER_GUIDE.md` §5 build chain | recipes committed; engine source external (T2) | ⬜ |
| 5 | k8s deploy/upgrade | `KUBERNETES_DEPLOYMENT.md` §2; `helm upgrade … --set` | release `bilbomd-ui` rev 19 live on `updated-carbonara-20261027` | ✅ (observed 2026-11-19) |
| 6 | k8s rollback | `rollback` to previous revision + `rollout status` | procedure documented; not re-tested this handover | ⬜ |
| 7 | **Representative Carbonara job on Kubernetes** | submit via UI (port-forward); reaches results + all-atom | prior session ran Carbonara jobs (monomer/mixture) on B21 | ⬜ (re-run for sign-off) |
| 8 | Result retrieval | download results tar / view analysis in UI | — | ⬜ |
| 9 | Logs & job IDs accessible | `OPERATIONS_RUNBOOK.md` §1 | documented | ⬜ |
| 10 | Stuck-job cancel works | `cancel-bilbomd-job.sh` on a test job | tool committed + exercised this project | ✅ (observed, local + k8s) |
| 11 | AutoMD-SAXS job in a supported env | local/HPC only, if verified | **not an acceptance requirement**; k8s N/A | ⛔ |
| 12 | Backup/restore of persistent data | restore test of uploads PVC (and Mongo once on a PVC) | blocked on D4/D7/T1 | ⛔ |
| 13 | Secrets provisioning documented | `KUBERNETES_DEPLOYMENT.md` §5 | documented; values out-of-band | ✅ (doc) |

Items 3,4,6,7,8,9 are ready to execute now and should be run by the receiving maintainer to
capture fresh evidence. Items 1,2,12 are **blocked on B21 ownership/persistence decisions**.

---

## 2. Test matrix (fill in during the live walkthrough)

| Test | Procedure | Expected | Actual | Date | Env | Status |
|---|---|---|---|---|---|---|
| Local smoke | `infra/local-dev/launch-local-dev.sh`; monomer job | UI up; job → Completed; all-atom produced | | | local Podman | ⬜ |
| Worker image build | build-chain step 3 (`DEVELOPER_GUIDE.md` §5) | image builds; `carbonara-python` OK | | | dev host | ⬜ |
| k8s upgrade | `helm upgrade … --set` + `rollout status` | all 3 deploys on intended tag | all on `20261027` | 2026-11-19 | B21 | ✅ |
| k8s Carbonara job | UI monomer job (port-forward) | reaches results; χ² + models downloadable | | | B21 | ⬜ |
| k8s mixture job | UI mixture (same-topology conformers) | ensemble + weights + χ² | | | B21 | ⬜ |
| Rollback | `helm rollback` to prior rev | previous image live | | | B21 | ⬜ |
| Cancel stuck job | `FORCE=1 cancel-bilbomd-job.sh <uuid>` | BullMQ removed + Mongo `Cancelled` | worked in-session | (prev) | B21 | ✅ |
| Restore test | restore uploads PVC (+ Mongo when persisted) | data recovered | | | B21 | ⛔ |

---

## 3. Sign-off

Handover is **provisionally complete for the Carbonara Kubernetes path** (deployed,
documented, operable). It is **not** final until the P1 items are resolved:

- **D1/D2/D3/T2** — source, engine fork and registry moved to durable Diamond-owned homes,
  with a verified clean-clone + rebuild (checklist items 1,2,4).
- **D4/D7/T1** — Mongo persistence + backup/restore ownership and a tested restore
  (items 12) — *deferred item, to be revisited.*
- **D5/D6** — production access (ingress/auth) and named maintainers.

**[REC]** Hold a **live walkthrough** where a B21 maintainer independently follows
`LOCAL_PODMAN.md`, `KUBERNETES_DEPLOYMENT.md` and `OPERATIONS_RUNBOOK.md`, filling in the
matrix above; incorporate their feedback before final sign-off.

| Role | Name | Date | Signature |
|---|---|---|---|
| Original developer | | | |
| B21 maintainer(s) | | | |
| Diamond IT (repo/registry/RBAC) | | | |
