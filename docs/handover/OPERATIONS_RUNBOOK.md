# Operations Runbook (B21)

Day-to-day operation and failure recovery for the BilboMD Carbonara stack on B21. Commands
assume namespace `b21-beamline`, release `bilbomd-ui`. Read-only diagnostics are safe;
destructive steps are marked ⚠.

**If something is broken right now**, skip to §2 (Failure playbooks) and find the symptom
that matches — each has a short diagnose-then-fix recipe. §1 explains where to look in the
first place; §3 onward covers routine upkeep.

---

## 1. Observability — where to look

| Signal | Command |
|---|---|
| Pod health | `kubectl -n b21-beamline get pods | grep bilbomd` |
| Worker activity | `kubectl -n b21-beamline logs deploy/bilbomd-worker -f` |
| Backend/API | `kubectl -n b21-beamline logs deploy/bilbomd-backend -f` |
| Backend health | port-forward + `curl localhost:3500/healthcheck` → `{"app":"healthy","mongo":"connected"}` |
| A job's progress | worker log stage markers (below) + UI job panel + Mongo `Job.status` |
| Deployed images | `kubectl -n b21-beamline get deploy -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.spec.template.spec.containers[0].image}{"\n"}{end}'` |

**Job identifiers:** every job has a Mongo `uuid` and a BullMQ job id; files live under the
uploads PVC at `/bilbomd/uploads/<uuid>/…`. Carbonara worker stage markers:
`start carbonara-validate` → `start carbonara-prepare` → `start carbonara-run` →
`end carbonara-run` → `start carbonara-results` → `start carbonara-reconstruct` →
`reconstruction: N model(s)` → `Finished job`.

**User-visible vs infrastructure errors:** a job that fails validation or science shows an
error in the UI with a message (user-facing). A pod crash / image-pull / OOM is
infrastructure — the UI may just show the job stuck `Running`.

---

## 2. Failure playbooks

### 2.1 Stuck / stalled job (UI shows "Running" forever)
Usually the worker was killed mid-job (lock lost) or a late-stage error left the Mongo
status non-terminal. Use the committed operator tool:

```bash
cd infra/helm-ui-smoketest
./cancel-bilbomd-job.sh --list                 # find by title/uuid/bullmq-id + state
FORCE=1 ./cancel-bilbomd-job.sh <uuid|title>   # if ACTIVE: restarts worker to release lock, removes job, marks Mongo 'Cancelled'
```
The tool pauses the queue before removing (so a retry can't re-pick mid-cancel), always
resumes it, and sets the Mongo `status` to `Cancelled` so the UI clears. Full behaviour in
the script header. Requires a valid cluster login first (refresh if you see
`get-token … EOF`).

### 2.2 Worker OOMKilled (Exit 137)
Carbonara memory scales with `fit_n_times` (all fits run as parallel processes). A large
mixture/fit count can exceed the 32Gi limit.
- Confirm: `kubectl -n b21-beamline describe pod -l app=bilbomd-worker | grep -A3 "Last State"` → `OOMKilled`.
- Mitigate: advise smaller `fit_n_times`; or raise the worker memory limit in `values.yaml`
  (bounded by the node — 32Gi only fits on 48Gi nodes serv-01/02) and `helm upgrade`.
- Note: an OOM fails the BullMQ job; `attempts: 3` re-runs the whole job (see §2.6).

### 2.3 ImagePullBackOff
- Confirm: `kubectl -n b21-beamline describe pod <pod> | grep -iA3 pull`.
- Causes: new tag not pushed; `bilbomd-regcred` missing/expired; wrong `repository`.
- Fix: verify the tag exists in the registry, (re)create `bilbomd-regcred`
  (see `KUBERNETES_DEPLOYMENT.md` §5), re-run the upgrade.

### 2.4 Stalled queue / nothing processing
- Check the worker pod is `Running` and draining: `kubectl logs deploy/bilbomd-worker --tail=20`.
- Check Redis is up: `kubectl -n b21-beamline get pod -l app=bilbomd-redis`.
- The queue may be **paused** (the cancel tool pauses then resumes; an interrupted run could
  leave it paused). Resume via the tool (it resumes on exit) or re-run a cancel that finds
  "nothing to cancel" (it resumes).

### 2.5 Database / Redis problems
- Backend `healthcheck` shows `mongo` not connected → check `bilbomd-mongo` pod + the
  `MONGO_*` config + the `bilbomd-secrets` `MONGO_PASSWORD`.
- ⚠ **Data loss:** Mongo/Redis are `emptyDir` (P1/T1) — a reschedule wipes users + job
  records. If the mongo pod restarted, expect an empty user table; reseed users and treat
  historical jobs as lost. (Persistence fix is the deferred T1 item.)

### 2.6 A job keeps restarting from scratch
BullMQ `attempts: 3`: any thrown error re-runs the **entire** job. For long fits this looks
like "it restarted after hours". Find the real error in the worker log at the first failure
(search the `uuid`), fix the cause, then cancel the job (§2.1) so it stops retrying. Known
example fixed this project: a 60-model mixture backmap hit `spawn E2BIG` (now fixed).

### 2.7 Login / cluster access (`get-token … EOF`)
Your kubectl token expired and the login prompt couldn't read input (e.g. inside a pipe).
Re-authenticate interactively first: `kubectl -n b21-beamline get pods` (enter
credentials), then re-run the intended command.

---

## 3. Routine operations

| Task | Command |
|---|---|
| Restart a tier | `kubectl -n b21-beamline rollout restart deploy/bilbomd-worker` |
| Upgrade image | see `KUBERNETES_DEPLOYMENT.md` §2 (`helm upgrade … --set *.image.tag=…`) |
| Roll back | `helm -n b21-beamline rollback bilbomd-ui <rev>` |
| Exec into worker | `kubectl -n b21-beamline exec -it deploy/bilbomd-worker -- bash` |
| Inspect a job's files | `kubectl -n b21-beamline exec deploy/bilbomd-worker -- ls /bilbomd/uploads/<uuid>` |

---

## 4. Backup & restore (⚠ gaps — decisions D4/D7)

| Data | Current | Action needed |
|---|---|---|
| `bilbomd-uploads` PVC (netapp, 20Gi, RWX, kept on uninstall) | Persisted; **no defined backup** | Assign backup owner; back up per netapp policy; **run a restore test** |
| MongoDB (users, job records) | **emptyDir — not persisted** (T1) | Move to a PVC, then schedule `mongodump`; until then it is disposable |
| Redis / BullMQ state | **emptyDir** | Ephemeral by design; queue is reconstructable from pending Mongo jobs |

**Step-by-step instructions** for a future maintainer to (a) give MongoDB persistent
storage and (b) back up Mongo + the uploads PVC are in
[`KUBERNETES_INFRASTRUCTURE.md` §5a–5b](KUBERNETES_INFRASTRUCTURE.md). The original
developers are not making this change — it is documented for B21 to action when ready.

---

## 5. Retention & cleanup (⚠ shared quota)

The namespace storage quota is shared (netapp 500Gi; uploads PVC is 20Gi). Job dirs under
`/bilbomd/uploads/<uuid>/` accumulate (uploads + results + logs). There is **no automated
retention** configured.
- Monitor: `kubectl -n b21-beamline exec deploy/bilbomd-worker -- df -h /bilbomd/uploads`.
- Clean old jobs: delete their Mongo `Job` doc (via the app) and the matching
  `/bilbomd/uploads/<uuid>` dir ⚠ (confirm the job is no longer needed first).
- **[DECISION]** retention policy (age/size) + whether to add a cleanup CronJob. Also prune
  old image tags in the registry periodically.

---

## 6. Escalation / dependencies

- **Scientific behaviour** (overlap penalty, fit quality): Carbonara engine — Prior-Lab
  (see `KNOWN_ISSUES_AND_DECISIONS.md` T5). Do not change the science in this repo.
- **Cluster/registry/RBAC**: Diamond IT + named maintainers (D6).
- **Upstream BilboMD**: `bl1231/bilbomd`.
