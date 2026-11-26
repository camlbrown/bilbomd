# Known Issues, Technical Debt & Outstanding Decisions

Living list for maintainers. Priorities: **P1** (address before/at production handover),
**P2** (should fix), **P3** (nice to have). "Owner" = suggested, to be confirmed by B21.

---

## A. Outstanding decisions for B21 / Diamond IT

| # | Decision | Why it matters | Owner |
|---|---|---|---|
| D1 | Durable home for the **application source** (off personal `camlbrown/bilbomd`) | Survives developer losing access | B21 + IT |
| D2 | Durable home for the **Carbonara engine fork** (`~/carbonara-pseudoWaxsis`, no remote) + upstream relationship | **Only copy** of the patched engine that builds the deployed worker | B21 + Prior-Lab |
| D3 | Durable **image registry** (off personal `kri42825` GitLab namespace) + deploy-token owner | Image rebuild/push after handover | B21 + IT |
| D4 | **Mongo/Redis persistence + backup** (currently emptyDir) | Data loss on pod reschedule | B21 |
| D5 | **Ingress/DNS/TLS + real auth** for the UI (currently port-forward + demo OTP) | Production user access | B21 |
| D6 | Named **maintainers** (≥2) with repo + cluster RBAC + registry rights | No single point of failure | B21 |
| D7 | **Backup/restore ownership** for the `bilbomd-uploads` PVC (netapp) | Result/upload durability | B21 |
| D8 | **Branch/release policy**, protected `main`, release tags | Change control | B21 |
| D9 | **Licence review** (LBL upstream + Prior-Lab Carbonara fork redistribution) | Legal to ship | B21 |
| D10 | Fate of the **second Helm chart** (`infra/helm`) vs the deployed `infra/helm-ui-smoketest` | Avoid confusion | Dev + B21 |
| D11 | Whether to pursue **AutoMD-SAXS on k8s** or keep it HPC | Platform strategy | B21 |

---

## B. Technical debt / known issues

| # | Pri | Issue | Detail | Suggested fix | Owner |
|---|---|---|---|---|---|
| T1 | **P1** | **Mongo + Redis on `emptyDir`** | B21 Mongo/Redis are ephemeral; a pod reschedule loses all users + job records (uploads PVC survives). Verified 2026-11-19. **Deferred item to revisit.** | Move Mongo (±Redis) to netapp PVCs in the chart; define backup schedule | B21 + Dev |
| T2 | **P1** | **Engine fork not hosted** | The patched engine is spread across **several** workstation locations (`~/carbonara-pseudoWaxsis` has the patch commits + no remote; the image has historically been built from copies under `~/carbonara-container-dev/Carbonara` / `/scratch/.../carb-build-rebase/Carbonara`). Deployed worker can't be rebuilt if the box is lost, and the canonical copy is ambiguous | Consolidate to ONE Diamond-hosted fork; pin the build to a recorded commit (see `REPOSITORY_OWNERSHIP.md` §4) | Dev + B21 |
| T3 | P2 | **Full-job retry on any late failure** | BullMQ `attempts: 3` re-runs the *entire* job from scratch on a post-fit error — very costly for ~10 h fits | Make reconstruction/analysis failures degrade to partial success (keep coarse results); or checkpoint | Dev |
| T4 | P2 | **`redis` alias Service workaround** | `deleteBilboMDJobsWorker` hardcodes hostname `redis` instead of reading `REDIS_HOST`; needs the extra alias Service | Fix backend to use `REDIS_HOST`, drop the alias | Dev |
| T5 | P2 | **Carbonara overlap penalty is weak** | Engine accepts compact/overlapping fits (greedy, near-free overlap term). Not introduced by us (baseline-identical). Feature F is a minor amplifier, now **opt-in default-off** | Upstream Carbonara engine change — **left to the Carbonara developer** (do not alter the science here) | Prior-Lab |
| T6 | P3 | **`helm upgrade` reuses old image tag** | Plain `helm upgrade .` has reused the deployed tag; must pass `--set *.image.tag` | Investigate values precedence / use `--reset-values`; documented in deploy guide | Dev |
| T7 | P3 | **Worker image is ~23 GB** | Slow pulls; `pullPolicy: IfNotPresent` used to avoid re-pull | Slim the image (multi-stage, prune build deps) | Dev |
| T8 | P3 | **Generic k8s runbook is placeholder-only** | `docs/k8s/K8S_DEPLOYMENT_RUNBOOK.md` predates the real deploy | Superseded by `docs/handover/KUBERNETES_DEPLOYMENT.md`; mark old one | Dev |
| T10 | P2 | **Secret-looking values in Git history (inherited from public upstream)** | Old env files (`.env.development`, `.env.production`, `infra/.env-hyperion.dev`) contain JWT/Mongo values in history. Verified these commits are on `remotes/upstream/*` — i.e. inherited from the long-public `bl1231/bilbomd`, not introduced here; current tree is clean. This repo is a public fork (GitHub can't privatise a fork anyway). | Ensure the **deployed `bilbomd-secrets` are unique**, not reused from these public values; rotate any that match. Privatising/history-scrub not required. See `TAKEOVER_START_HERE.md` §2a | B21 |
| T9 | P3 | **Loose untracked notes remain** | `docs/k8s/DEPLOY_MEETING_HANDOFF.txt`, `infra/automd-saxs/DEMO_IMAGE_RECOVERY.txt`, `new_carbonara_notes_CLAUDE.md`, `CLAUDE_handoff.md`. (The upstream bug report has since been committed at `docs/carbonara/carbonara_generate_structure_bug_report.txt`.) | Fold useful facts into handover docs, then remove (per user) | Dev |

---

## C. Single points of failure / personal-account dependencies (summary)

- Source on personal GitHub (D1), images on personal GitLab namespace (D3), engine fork
  only on the dev workstation (D2/T2), cluster/registry tokens owned by one person (D3/D6).
- Local dev stack now committed (`infra/local-dev/`), removing that earlier SPOF.

---

## D. Unsupported / caveated scientific behaviour (be explicit with users)

- **Mixture** requires species to share topology (residue + chain layout); flexibility is
  defined once (Structure 1) and applied to all species — see `USER_GUIDE.md`.
- **All-atom reconstruction** (cg2all) holds disulfide cysteines close but does **not**
  write explicit SSBOND records.
- **Feature F (breaklink)** is opt-in, default off; enabling it adds sampling freedom that
  can yield more compact models — users should check outputs for steric clashes.
- Carbonara fits can produce compact/overlapping models (T5) — interpret χ² alongside
  structural plausibility.
