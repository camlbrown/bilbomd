# End-User Guide — Carbonara on BilboMD

For scientists running Carbonara jobs through the BilboMD UI. Covers the supported
workflows, inputs, options, outputs and how to read the results. (AutoMD-SAXS is not
covered as a Kubernetes workflow — it is not deployed there.)

You don't need to know anything about the underlying software to use it — this guide
assumes only that you have a structure and a SAXS curve and want to fit them. If you get
stuck, the "Common errors" table near the end lists the usual culprits and what to do.

---

## 1. Access & login

Open the UI (on B21 via the port-forward in [`KUBERNETES_DEPLOYMENT.md`](KUBERNETES_DEPLOYMENT.md)
§3; locally at `http://localhost:3002`). The production authentication model for real users
is an outstanding B21 decision — the current deployment uses a one-time-link login.

---

## 2. Supported Carbonara workflows

Choose the **oligomeric state** when setting up a Carbonara job:

| Workflow | Use when | Inputs |
|---|---|---|
| **Monomer** | One structure, one chain/assembly | 1 structure (PDB/CIF) + 1 SAXS `.dat` |
| **Multimer** | A single oligomer whose chains you merge/treat together | 1 structure + SAXS; multimer/chain-merge options |
| **Mixture** | The sample is a **mixture of conformations/species** coexisting in solution | 1 structure fitted as N copies, **or** several uploaded structures (species 2…n) + SAXS |

**Mixture requirement (important):** all species must share the **same topology** (identical
residue count *and* chain layout). Upload structures that differ in topology will be rejected
by the worker with a "must share the same topology" error. "Mixture" means the *same molecule*
in different conformations (e.g. open vs closed), not unrelated proteins.

---

## 3. Inputs

- **Structure**: PDB or CIF. A built-in check flags numbering gaps, short/dropped chains,
  missing/duplicate Cα, etc. when you select a file; a **Fix** step can repair missing
  internal residues (PDBFixer).
- **SAXS data**: a `.dat` file (q, I, error). An initial scattering check (FoXS) and a
  Guinier analysis panel are available as aids.
- **Full sequence (FASTA)** — optional but recommended; flags residues present in the SAXS
  sequence but missing from the structure (advisory only).

---

## 4. Form options

- **Flexibility** — which regions may move during the fit. Three modes:
  - *Auto* — Carbonara's automatic flexible-linker detector (sheet-safe selection).
  - *Manual* — you pick residue ranges (editable in the 3D viewer).
  - *PAE* (aid) — derive flexible regions from an AlphaFold PAE matrix, then send them to
    the Manual editor to refine.
  - **Mixture note:** flexibility is defined for **Structure 1 only** and applied to all
    species (an on-screen notice explains this). Selections made while viewing species 2…n
    are not submitted — a consequence of the engine using one shared fingerprint per mixture.
- **Mixture → number of species** (`mixture_n`) and, under **advanced settings**, an optional
  manual **number of weight combinations** (how many population ratios are tried; higher =
  finer sampling but slower; the automatic value suits most jobs).
- **Advanced settings → "Split long flexible linkers (breaklink)"** (feature F) — **opt-in,
  default off.** Breaks long disordered linkers (>~15 residues) into shorter flexible segments
  joined by rigid pseudo-helix separators, giving the fitter more hinge points. Useful for
  very long disordered linkers that are hard to sample as one piece. ⚠ The extra freedom can
  produce more compact models — check outputs for steric clashes.
- **Distance constraints** — optional residue–residue restraints (upload a file or enter
  pairs), drawn in the 3D viewer.
- **Flexible disulfides** — opt-in; lets disulfide-containing linkers flex while holding each
  S–S bond as a distance constraint.
- **All-atom reconstruction** — reconstructs atomic models from the coarse fit (cg2all) and
  scores each with FoXS χ². Enabled automatically for mixtures.
- **Fit controls** — number of fits (`fit_n_times`), steps, q-range (`min_q`/`max_q`).

---

## 5. Submitting & monitoring

Submit the job; it is validated, queued and run by the worker. The job panel shows progress.
A large mixture / high fit count / all-atom run can take a long time (fits run in parallel;
all-atom reconstruction adds per-model cg2all + FoXS). If a job appears stuck, contact an
operator (there is a safe cancel tool — see the runbook).

---

## 6. Outputs & interpretation

Results (downloadable + shown in the UI):

- **Per-run final models** — one coarse model per fit, ranked **best-first by fit score**.
- **All-atom predictions** — one atomic PDB per run (when all-atom is on), each with a
  **FoXS χ²**. The predictions table sorts by χ² ascending (best first) and shows RMSD/TM to
  the original for every model.
- **Mixture results** — the best-fitting ensemble: the species, their **weights**, and the
  overall χ².
- **Analysis** — histograms (Rg, pairwise RMSD/TM, vs-original), convergence curves, and the
  best model's FoXS fit curve.

**Reading χ²:** lower = better agreement with the SAXS data. But judge χ² **together with
structural plausibility** — Carbonara can produce compact or mildly self-overlapping models
that fit the low-resolution SAXS well (a known engine characteristic). For mixtures, a single
conformer sometimes fits better than a multi-state ensemble; that is a real result, not an
error. Inspect the top models in the 3D viewer.

**Caveats to be aware of:**
- All-atom reconstruction holds disulfide cysteines close but does not write explicit SSBOND
  records.
- Feature F (if enabled) increases compaction risk — check for clashes.

---

## 7. Common errors

| Symptom | Likely cause | Action |
|---|---|---|
| "must share the same topology" | Mixture structures differ in residue/chain count | Use conformers of the same molecule |
| PDB check warnings | numbering gaps / missing residues | Use the Fix step, or supply a cleaner structure |
| Job fails near the start | invalid SAXS (too few positive points) or out-of-range parameters | Check the `.dat` file and fit parameters |
| Job stuck "Running" | worker was interrupted | Ask an operator to cancel (runbook §2.1) |

---

## 8. Tutorials

Video walkthroughs of the monomer, multimer and mixture workflows have been recorded by the
developer. **[DECISION/REC]** host these at a durable Diamond location and link them here;
until then they are external to this repo. (Placeholders — fill in at handover.)
