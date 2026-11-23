# Repository, Registry & Engine Ownership

The **highest-priority** handover concern: today, reproduction and redeployment depend on
assets under the original developer's **personal** accounts and workstation. This document
sets out what exists, the options, and a recommended durable arrangement.

> **Do not execute any transfer, mirror, registry move or push without explicit approval
> from the designated repository owners and Diamond IT.** This document is a plan, not an
> action.

---

## 1. Current state (verified)

| Asset | Location | Risk |
|---|---|---|
| Application source | GitHub `camlbrown/bilbomd` (**personal**), branch `feature/updated-carbonara` | Personal account; if access is lost, the canonical source + chart go with it |
| Upstream relationship | `upstream` = `bl1231/bilbomd` (official BilboMD, push-disabled) | Fork relationship fine; our work is not upstreamed |
| **Carbonara engine fork** | **`~/carbonara-pseudoWaxsis` on the dev workstation — NO git remote** | **Single copy.** Carries our patches (feature F, buffer-overflow fix, fail-loud guard). Required to rebuild the deployed worker image |
| Container images | GitLab `gitlab.diamond.ac.uk:5050/kri42825/bilbomd/*` (**personal GitLab namespace**) | Images are on Diamond infra but under a personal project/namespace |
| Image pull secret | `bilbomd-regcred` (GitLab deploy token) in the cluster | Token ownership/rotation unassigned |

**No submodules, no Git LFS.** The engine fork is **not** a submodule — it is copied into
the build context manually (`COPY Carbonara /opt/carbonara`), so nothing in the Git repo
records its exact commit.

---

## 2. What "durable" must guarantee

1. B21 can **clone the source** from a Diamond-owned location on a clean account.
2. B21 can **rebuild every deployed image**, including the Carbonara engine **with our
   patches**, from recorded recipes + a durably-hosted engine source.
3. B21 can **pull/push images** to a registry it owns.
4. None of the above breaks if the original developer loses access.

---

## 3. Options for the application source

| Option | How | Trade-offs |
|---|---|---|
| **A. Transfer to a Diamond/B21 GitHub org** (recommended) | GitHub repo transfer or re-home under e.g. `DiamondLightSource/bilbomd-b21` | Preserves history/issues; redirects old URLs; needs org admin + CI/secret re-pointing. Keeps `bl1231` upstream link. |
| B. Diamond-owned mirror/fork | Create a Diamond fork, push `feature/updated-carbonara`; keep personal as contributor | Lower friction; but "truth" split across two remotes until cut over |
| C. GitLab project under Diamond | Move source next to the registry on `gitlab.diamond.ac.uk` | Co-locates source + images + CI on Diamond infra; loses GitHub PR/issue ecosystem; migration effort |

**[REC]** Option A (GitHub Diamond org) if B21 uses GitHub; otherwise Option C to
consolidate on Diamond GitLab with the registry. Either way: set the new remote as
`origin`, re-point image references/CI, and verify a clean clone + build.

---

## 4. The Carbonara engine fork (most urgent)

The engine (`~/carbonara-pseudoWaxsis`) is the one irreplaceable, un-hosted asset.

**[REC] Actions (need approval):**
1. **Host it durably.** Create a Diamond-owned repository (e.g.
   `DiamondLightSource/carbonara-b21` or a GitLab project) as a **fork of**
   [Prior-Lab/carbonara](https://github.com/Prior-Lab-Durham-University/carbonara), and push
   our patches as a clearly-named branch (e.g. `b21-patches`), with the three commits:
   feature F, the `Flexible_generator.cpp` buffer-overflow fix, the fail-loud guard.
2. **Record the exact commit** the deployed image was built from, in
   `infra/carbonara/README.md` and the build script, so the image is reproducible.
3. **Upstream the fixes.** The buffer-overflow fix is genuinely upstream-relevant (a bug
   report is already drafted — see `docs/carbonara/carbonara_generate_structure_bug_report.txt`). Offer
   the fail-loud guard too. Keep B21-specific choices (feature-F defaults) as a fork branch.
4. **Pin the engine in the build** (replace `git clone <upstream>` + manual copy with a
   pinned clone of the Diamond fork at a recorded commit).

**[DECISION]** Where the engine fork is hosted, and the relationship to Prior-Lab upstream.

---

## 5. Container registry

**[REC]** Move images off the personal `kri42825/bilbomd` GitLab namespace into a
Diamond/B21-owned registry project. Update: (a) `values.yaml` `*.image.repository`,
(b) the build/push scripts in `DEVELOPER_GUIDE.md`, (c) the `bilbomd-regcred` pull secret
(new deploy token). Keep immutable dated tags; record digests where practical.
**[DECISION]** Target registry project + who owns the deploy token/rotation.

---

## 6. Branch, release & access policy (recommended)

- **Canonical branch:** promote `feature/updated-carbonara` → merge to `main` (or an
  `b21-production` branch) and make it the deployed source of truth. Protect it
  (no force-push; PR review).
- **Releases:** tag deployed states (e.g. `v-b21-2026-10-27` matching image tag
  `updated-carbonara-20261027`); maintain a short changelog. Avoid mutable `latest`.
- **Maintainers:** name ≥2 B21 maintainers with repo + cluster (RBAC) access and registry
  push rights, so no single person is a bottleneck.
- **Issues:** use the hosting platform's tracker; seed it with
  `KNOWN_ISSUES_AND_DECISIONS.md`.

---

## 7. Tested clone-from-clean-account procedure (to validate at handover)

```bash
# On a machine/account with NO prior access to personal repos:
git clone <DIAMOND_SOURCE_URL> bilbomd && cd bilbomd
git checkout <canonical-branch>
# verify chart + build recipes present:
ls infra/helm-ui-smoketest/ apps/worker/*.dockerfile infra/carbonara/*.dockerfile
# verify engine fork clones from its durable home:
git clone <DIAMOND_CARBONARA_URL> /tmp/carbonara && git -C /tmp/carbonara log --oneline -3
```

Record the result in [`HANDOVER_CHECKLIST.md`](HANDOVER_CHECKLIST.md). Until Diamond-owned
URLs exist, this step is **blocked on the decisions above**.

---

## 8. Licences

- BilboMD upstream carries an LBL licence (see upstream `LICENSE` / `203-update-lbl-license`).
- Carbonara is third-party (Prior-Lab) — confirm its licence permits Diamond redistribution
  of a patched fork and image inclusion. **[DECISION]** licence review owner.
