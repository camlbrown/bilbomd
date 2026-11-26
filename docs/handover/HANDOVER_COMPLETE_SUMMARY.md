# Handover Complete — Summary & Sign-off

**Project:** BilboMD extended with the Carbonara worker (+ AutoMD-SAXS, local/HPC only),
deployed on Diamond B21 Kubernetes.
**Prepared by:** the departing developer, as the final close-out of the handover.
**Date:** 2026-11-26.

This is the one-page summary of what has been handed over and what remains for B21 to
decide. The detail behind every line is in `docs/handover/` — start at
[`TAKEOVER_START_HERE.md`](TAKEOVER_START_HERE.md).

---

## 1. What you are inheriting (status: working)

- **Carbonara is live on B21 Kubernetes** — namespace `b21-beamline`, Helm release
  `bilbomd-ui`, all components on image tag `updated-carbonara-20261027`. It runs the
  monomer, multimer and mixture workflows, with all-atom reconstruction and the
  flexibility aids (auto-flex, PAE, PDBFixer, Guinier) and the opt-in feature-F toggle.
- **AutoMD-SAXS** is **not** on Kubernetes — it is local/HPC only, documented as future
  work. Do not expect it on the cluster.
- The application code, Helm chart, build recipes and full documentation are in one Git
  repository; the Carbonara science **engine** is a separate third-party fork (preserved —
  see §2).

## 2. What has been secured for the transition

| Item | Where it now lives |
|---|---|
| Application source + chart + all handover docs | Public fork `github.com/camlbrown/bilbomd`, branch `feature/updated-carbonara` (clone it); plus an offline `bilbomd-app-repo.bundle` on the shared drive |
| **Carbonara engine fork** (the one asset not in the repo) | Offline `carbonara-engine-fork.bundle` (+ tarball + README) on the shared drive — the authoritative copy until Diamond hosts it |
| Deployed container images (offline) | `HANDOVER_images/` on the shared drive — integrity-verified gzipped `podman save` of the 3 live images (~12 GB), with load/re-push commands |
| Image-pull token + credentials explainer | Secure credentials note handed over separately (not in Git); app secrets remain in-cluster and are freshly-generated/unique |
| Cluster access | Confirmed for the incoming maintainer(s) |
| Tutorial videos | Hosted; linked from the user guide |

## 3. Documentation delivered (`docs/handover/`)

`TAKEOVER_START_HERE.md` (new-maintainer entry point) · `README.md` (index + architecture)
· `USER_GUIDE.md` · `LOCAL_PODMAN.md` · `KUBERNETES_DEPLOYMENT.md` ·
`KUBERNETES_INFRASTRUCTURE.md` · `DEVELOPER_GUIDE.md` · `OPERATIONS_RUNBOOK.md` ·
`REPOSITORY_OWNERSHIP.md` · `AUTOMD_SAXS_FUTURE_K8S.md` · `HANDOVER_CHECKLIST.md` ·
`KNOWN_ISSUES_AND_DECISIONS.md` · `00_AUDIT_AND_GAP_REPORT.md`. Reproducibility assets
(`infra/local-dev/`, `infra/carbonara/build-worker-images.sh`, `infra/carbonara/overlays/`,
the job-cancel tool) are committed too.

## 4. What is NOT done — decisions for B21 / Diamond IT

These are deliberately left to you (detail + options in `REPOSITORY_OWNERSHIP.md` and
`KNOWN_ISSUES_AND_DECISIONS.md`). None stop the system running today.

1. **Durable homes** for the source repo, the Carbonara engine fork, and the container
   registry — all currently under personal accounts. *(Top priority. Recommended:
   consolidate on a Diamond-owned GitLab/GitHub location; restore the engine from the
   bundle into a Diamond fork and pin the build to a recorded commit.)*
2. **MongoDB/Redis persistence + backups** — currently ephemeral (`emptyDir`); job/user
   records would not survive a pod reschedule. Step-by-step migration + backup instructions
   are in `KUBERNETES_INFRASTRUCTURE.md` §5a–5b. Assign a backup owner + do a restore test.
3. **Production UI access** — currently port-forward + demo login; a public URL needs
   Ingress + TLS + real authentication.
4. **Named maintainers** (≥2) with repo + cluster + registry access.
5. **Licence review** — the engine is CC BY-NC-SA (third-party, Prior-Lab); confirm terms
   for Diamond use before any redistribution/public hosting.
6. **Branch/release policy** — promote the working branch, protect it, tag releases.

## 5. Residual risks to be aware of (none blocking)

- Until §4.1 is done, rebuilding the deployed worker depends on the offline engine bundle.
- Until §4.2 is done, treat cluster DB content as disposable.
- Full-job BullMQ retry on a late failure is costly for long fits (`KNOWN_ISSUES` T3).
- Carbonara can produce compact/overlapping models (an upstream-engine characteristic, left
  to the Carbonara authors — `KNOWN_ISSUES` T5).

## 6. How to proceed (first days)

1. Read [`TAKEOVER_START_HERE.md`](TAKEOVER_START_HERE.md).
2. Confirm you can clone the repo + reach the cluster (`kubectl -n b21-beamline get pods`).
3. Secure the engine bundle (restore it, host it in a Diamond fork).
4. Operate it / run a Carbonara job (`KUBERNETES_DEPLOYMENT.md`, `OPERATIONS_RUNBOOK.md`).
5. Work through the decisions in §4 with Diamond IT; validate with
   [`HANDOVER_CHECKLIST.md`](HANDOVER_CHECKLIST.md).

## 7. Sign-off

| Role | Name | Date |
|---|---|---|
| Departing developer | | 2026-11-26 |
| B21 maintainer(s) | | |
| Diamond IT (repo / registry / RBAC) | | |

Recommended: a short live walkthrough where a B21 maintainer follows
`TAKEOVER_START_HERE.md` end-to-end, before final sign-off.
