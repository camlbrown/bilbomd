# Taking over BilboMD · Carbonara on B21 — START HERE

**To:** the B21 scientist(s) / maintainers inheriting this project.
**From:** the departing developer (contract ending — this is written so you can take over
with no further input from them).
**Date:** 2026-11-26.

Read this page first. It tells you what you've inherited, the one urgent thing to do, how
to keep it running, and the decisions you need to make — each with options and a
recommendation. Everything here links to detailed guides in `docs/handover/`.

---

## 1. The situation in 60 seconds

- **BilboMD with the Carbonara worker is LIVE on the B21 Kubernetes cluster** (namespace
  `b21-beamline`, Helm release `bilbomd-ui`). It works today; you are inheriting a running
  system, not a half-finished one.
- **AutoMD-SAXS** (a second, MD-heavy worker) is **not** on Kubernetes — it's local/HPC
  only, documented as future work. Don't expect it on the cluster.
- The code, the deployment chart, and full documentation are all in **one Git repository**
  (this repo). A clone gives you everything **except** the Carbonara science **engine**,
  which is third-party and lives separately (see §2 — this is the one urgent item).
- Nothing here needs the original developer to keep running. The risks are about **long-term
  ownership** moving off their personal accounts (§4).

**Your map:** [`README.md`](README.md) is the index to all the detailed docs. The most
useful day-one reads are [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md) and
[`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md).

---

## 2. ⚠ DO THIS FIRST — secure the Carbonara engine

The Carbonara **engine** (the C++/Python science code that the worker image is built from)
is a **patched fork** that currently exists only as a handover backup, not in a shared Git
remote. If it is lost, the deployed worker **cannot be rebuilt**. The running cluster is
fine in the meantime, but you must home this safely before doing anything else.

The departing developer has left you a complete, portable copy (a Git bundle + tarball +
README) — confirm you have received it and can open it:

```bash
# from the handover backup folder they gave you:
git clone carbonara-engine-fork.bundle carbonara
cd carbonara && git log --oneline -6     # you should see commits incl. feature F, buffer-overflow fix, fail-loud guard
```

Then **host it durably** (see the recommended route in §4b). Until you do, keep the backup
copy safe (it is the only authoritative source).

> **Licence note:** the engine is **CC BY-NC-SA** (see its `LICENSE-CC-BY-NC-SA.txt`). It is
> third-party (Prior-Lab, Durham). Do **not** make it public without their agreement; share
> it privately within Diamond/B21 only. NonCommercial academic use should be fine — confirm
> with them if in doubt.

---

## 2a. 🔐 SECURITY — live-secret hygiene (the repo is a public fork, by design)

This repository is a **public fork of the public upstream `bl1231/bilbomd`** — that is
normal and expected. (GitHub does not allow making a public fork private via settings; you
would have to duplicate it into a new standalone private repo. You do **not** need to.)

Its Git **history** contains some secret-looking values in old environment files
(`.env.development`, `.env.production`, `infra/.env-hyperion.dev`). These were **inherited
from the long-public upstream history** — they have been world-readable on `bl1231/bilbomd`
regardless, so privatising this fork would not change anything. The current working tree is
clean (those files are untracked now).

**The only control that matters:** make sure the **deployed B21 secrets are unique**, not
reused from those public values.
- Confirm `bilbomd-secrets` (`ACCESS_TOKEN_SECRET`, `REFRESH_TOKEN_SECRET`, `SESSION_SECRET`,
  `MONGO_PASSWORD`, `HASH_IP_SALT`) were generated fresh for B21. If `bilbomd-secrets` was
  created with its own generated values, you are already fine.
- **If any live value matches a historical one → rotate it**: recreate the Secret (see
  [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md) §5) then
  `kubectl -n b21-beamline rollout restart deploy/bilbomd-backend deploy/bilbomd-worker`.

No need to privatise the fork or rewrite history — unique live secrets are the whole fix.

---

## 3. Keeping it running (you don't need to change anything to operate it)

- **See/use the UI:** there is no public URL yet — access is via a port-forward.
  `infra/helm-ui-smoketest/launch-ui.sh` does it for you, or
  `kubectl -n b21-beamline port-forward svc/bilbomd-ui 8080:80` then open `http://localhost:8080`.
- **Watch jobs / logs:** `kubectl -n b21-beamline logs deploy/bilbomd-worker -f`.
- **Cancel a stuck job:** `infra/helm-ui-smoketest/cancel-bilbomd-job.sh --list` then
  `FORCE=1 …/cancel-bilbomd-job.sh <uuid|title>`.
- **Redeploy / roll back / smoke test:** [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md).
- **When something breaks:** [`OPERATIONS_RUNBOOK.md`](OPERATIONS_RUNBOOK.md) §2 has a
  symptom-by-symptom playbook.

If you change nothing, it keeps running as-is. The decisions in §4 are about making it
**durable and yours**, not about keeping the lights on this week.

---

## 4. Decisions you need to make (with options)

These are genuinely yours (and Diamond IT's) to make. For each: the options, a
recommendation, and where the detail lives. Full background:
[`REPOSITORY_OWNERSHIP.md`](REPOSITORY_OWNERSHIP.md) and
[`KNOWN_ISSUES_AND_DECISIONS.md`](KNOWN_ISSUES_AND_DECISIONS.md).

### 4a. Where the application source + images should live
Today both are under the departing developer's **personal** accounts (GitHub for the code,
a personal GitLab namespace for the container images). You need a Diamond-owned home.

| Option | What it means | Trade-off |
|---|---|---|
| **A. Diamond GitLab (consolidate)** — *recommended if you use Diamond GitLab* | Source + engine fork + image registry all on `gitlab.diamond.ac.uk` | One platform, one login, one owner, all on Diamond infra. Some migration effort. |
| B. Diamond GitHub org + GitLab registry | Source on a Diamond GitHub org; images stay on Diamond GitLab | Keeps GitHub issues/PRs; two platforms to manage. |

**Recommendation:** if your team lives on Diamond GitLab, **Option A** is cleanest — it
removes every personal-account dependency in one move. Either way, once moved: update the
image `repository:` values in `infra/helm-ui-smoketest/values.yaml`, the build scripts, and
the cluster's image-pull secret (`bilbomd-regcred`) to point at the new registry.

### 4b. Where the Carbonara engine fork should live
**Recommendation: host it as a Diamond-owned *fork* of the upstream Carbonara**
(`https://github.com/Prior-Lab-Durham-University/carbonara`), with our 3 patches on a branch
(e.g. `b21-patches`). This keeps your changes *and* lets you pull future Carbonara releases
cleanly. The how-to (two-remote model + `fetch upstream → rebase → rebuild`) is in
[`REPOSITORY_OWNERSHIP.md`](REPOSITORY_OWNERSHIP.md) §4 and
[`DEVELOPER_GUIDE.md`](DEVELOPER_GUIDE.md) §5/§8. Restore the engine from the handover
bundle (§2), push it to the new Diamond fork, and record the commit the deployed image was
built from.

### 4c. Database persistence + backups (recommended before wider production use)
On the cluster, **MongoDB and Redis currently use ephemeral storage** — a pod reschedule
would lose all user and job records (uploaded files on the `bilbomd-uploads` PVC survive,
but their DB records don't). Step-by-step instructions to move Mongo onto a persistent
volume and to back up Mongo + the uploads PVC are in
[`KUBERNETES_INFRASTRUCTURE.md`](KUBERNETES_INFRASTRUCTURE.md) §5a–5b. **Decide who owns the
backup schedule and do a restore test.**

### 4d. Production access (UI auth) + named maintainers
There is no public URL / real user authentication yet (access is port-forward + a demo
login). If you want external users, you'll need an Ingress + TLS + proper auth — a Diamond
IT task. Also **name at least two maintainers** with repo + cluster + registry access so the
project never depends on one person again.

---

## 5. What you've been handed (inventory)

| Asset | Where | Notes |
|---|---|---|
| Application source + chart + docs | This Git repo (branch `feature/updated-carbonara`) | A full clone has everything here |
| **Carbonara engine fork** | Handover backup folder (bundle + tarball + README) | **The one thing not in the repo** — host it (§2/§4b) |
| Container images (live) | `gitlab.diamond.ac.uk:5050/<…>/bilbomd/{ui,backend,worker}:updated-carbonara-20261027` | Currently a personal namespace — move per §4a. Rebuildable from source + engine if needed |
| Container images (offline tarballs) | Handover storage, `HANDOVER_images/` (gzipped `podman save`, ~12 GB total) | `podman load` + re-push to a Diamond registry; load/re-push commands in that folder's `README.txt` |
| Handover documentation | `docs/handover/` (this folder) | Operate, deploy, develop, troubleshoot, decisions |
| Upstream bug report | `docs/carbonara/carbonara_generate_structure_bug_report.txt` | Offer the buffer-overflow fix back to Prior-Lab |
| Tutorial videos | (provided separately by the developer) | Host durably + link from `USER_GUIDE.md` |

---

## 6. Who to contact

- **Carbonara engine / science** — the Prior-Lab Carbonara team, Durham University (the
  engine's authors). Send them the bug report in `docs/carbonara/`.
- **Upstream BilboMD** — the LBL `bl1231/bilbomd` project (this is a fork of it).
- **Cluster / registry / accounts / RBAC** — Diamond IT.

---

## 7. Suggested order for your first days

1. **Confirm you have the engine backup and can clone it** (§2). Nothing else matters if
   this is lost.
2. **Confirm you can access the repo and the cluster** (clone the repo; `kubectl -n
   b21-beamline get pods`). If not, Diamond IT for cluster, and see §4a for the repo.
3. **Keep it running / learn to operate it** — port-forward the UI, run a small Carbonara
   job, read the runbook (§3).
4. **Make it yours (durable):** host the engine fork (§4b), move source + images to Diamond
   ownership (§4a), name maintainers (§4d).
5. **Harden for production when ready:** DB persistence + backups (§4c), UI auth (§4d).
6. **Validate:** work through [`HANDOVER_CHECKLIST.md`](HANDOVER_CHECKLIST.md) to confirm
   you can clone, build, deploy, run a job, and roll back independently.

You can do all of this without the original developer. Good luck — the detailed docs in
this folder should answer the "how" for each step.
