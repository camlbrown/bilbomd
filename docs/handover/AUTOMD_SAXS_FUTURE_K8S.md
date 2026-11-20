# AutoMD-SAXS on Kubernetes — Future Configuration Guide

> **Status: NOT IMPLEMENTED.** AutoMD-SAXS is **not** deployed or configured on the B21
> Kubernetes cluster. This document is a **proposal** for what *would* be required. Nothing
> here is a tested procedure. Do not treat an AutoMD-SAXS Kubernetes job as an existing
> capability or an acceptance criterion.

---

## 1. Current reality (verified)

- The worker **image** contains the `automd-saxs` CLI (`AUTOMD_SAXS_BIN=/opt/envs/openmm/bin/automd-saxs`,
  baked via `infra/automd-saxs/Dockerfile`, build-chain step 2).
- The worker **code** registers an `automd-saxs` job type
  (`apps/worker/src/workerHandlers/bilboMdHandler.ts` → `processBilboMDAutoMDSAXSJob`,
  pipeline `apps/worker/src/services/pipelines/bilbomd-automd-saxs.ts`).
- The deployed **chart** has **no** AutoMD-SAXS Deployment/Job, **no** GPU request, and the
  worker runs **CPU-only for Carbonara**. The `AUTOMD_SAXS_BIN` env var is inert on k8s.
- AutoMD-SAXS has been exercised **locally** (Podman, incl. a GPU demo image).

---

## 2. HPC vs Kubernetes suitability (assessment)

AutoMD-SAXS runs explicit-solvent OpenMM molecular dynamics — long-running, GPU-hungry,
checkpointable batch work. That profile is a **better fit for HPC/Slurm** than for a
long-lived k8s Deployment:

| Factor | HPC/Slurm | Kubernetes |
|---|---|---|
| Long GPU MD jobs | Native (batch scheduler, time limits, checkpoint/restart) | Possible via `Job` + GPU nodes, but less natural |
| GPU scheduling | Mature on Diamond HPC | Needs GPU nodes + device plugin + quota in `b21-beamline` |
| Burst/queue | Slurm queue | BullMQ + a k8s `Job`-per-run pattern would be needed |
| Data | HPC filesystems | Would share the `bilbomd-uploads` netapp PVC |

**[REC]** Prefer **HPC execution** for AutoMD-SAXS (dispatch from the backend to Slurm,
analogous to the existing NERSC offload path `USE_NERSC`), and keep k8s for Carbonara.
Only pursue k8s AutoMD-SAXS if B21 specifically wants a single-platform deployment.

---

## 3. What a Kubernetes deployment would require (proposed, untested)

1. **GPU nodes + scheduling:** confirm GPU nodes available to `b21-beamline`, the NVIDIA
   device plugin, and a GPU allowance in `ResourceQuota b21-beamline-quota` (currently no
   GPU accounted). Add `resources.limits.nvidia.com/gpu` and a nodeSelector/toleration.
2. **Execution model:** MD runs are long and bursty — a **`Job`-per-run** (spawned by the
   worker/backend) suits better than packing MD into the always-on Carbonara worker.
   Decide: extend the existing worker to launch k8s Jobs, or a dedicated automd-saxs worker
   Deployment that consumes a separate BullMQ queue.
3. **Images/deps:** the OpenMM/automd-saxs stack is already baked (build-chain step 2); a
   GPU runtime base and CUDA/driver compatibility must be validated on the target nodes.
4. **Storage & checkpointing:** MD trajectories are large and jobs must survive
   preemption — needs a checkpoint/restart strategy and sufficient PVC/scratch (the current
   20Gi uploads PVC is sized for Carbonara, not MD trajectories).
5. **Memory/CPU/time:** size GPU memory, host memory, walltime per job; add timeouts and
   ret/retry semantics distinct from Carbonara's.
6. **Helm changes:** new values block (`automdSaxs.*`: image tag, GPU count, resources,
   queue name), a Deployment or Job template, and ConfigMap/Secret wiring. Mirror the
   Carbonara worker template but with GPU + Job semantics.
7. **Worker integration:** register/scale the `automd-saxs` queue consumer; ensure it does
   not contend with Carbonara on the same pod.
8. **Validation:** a representative MD/SAXS job end-to-end on the cluster, result retrieval,
   checkpoint-resume test, and resource-usage review against the namespace quota.

---

## 4. Explicitly out of scope now

- No k8s smoke test for AutoMD-SAXS exists or should be claimed.
- The [`HANDOVER_CHECKLIST.md`](HANDOVER_CHECKLIST.md) validates AutoMD-SAXS **only** in a
  currently-supported environment (local/HPC, if verified), never on k8s.

Cross-reference: [`KUBERNETES_INFRASTRUCTURE.md`](KUBERNETES_INFRASTRUCTURE.md) (quota/GPU),
[`DEVELOPER_GUIDE.md`](DEVELOPER_GUIDE.md) (adding a worker/queue).
