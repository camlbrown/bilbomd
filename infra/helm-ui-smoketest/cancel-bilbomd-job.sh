#!/usr/bin/env bash
# cancel-bilbomd-job.sh — safely cancel (or list) a stuck BilboMD/Carbonara job
# on the Kubernetes deployment, without hand-writing long kubectl/node commands.
#
# A "Running" job is greyed out in the UI and the app's own delete uses
# Job.remove(), which refuses a locked/active job — hence this helper. It talks to
# the live BullMQ queue through the backend pod (which already has bullmq + the
# Redis connection) and does the safe dance: pause -> remove -> resume. It then
# marks the job's MongoDB record 'Cancelled' (the UI reads status from Mongo, not
# BullMQ, so removing only the queue job would leave it stuck showing "Running").
#
# USAGE
#   ./cancel-bilbomd-job.sh --list [queueName]          # show jobs (default queue: bilbomd)
#   ./cancel-bilbomd-job.sh <uuid | title | bullmqId>   # cancel a job on the bilbomd queue
#   ./cancel-bilbomd-job.sh <needle> <queueName>        # cancel on another queue (scoper/multimd)
#   FORCE=1 ./cancel-bilbomd-job.sh <needle>            # also restart the worker to unlock an
#                                                       # ACTIVE (currently-running) job, then remove it
#
# SAFETY
#   * Pauses the queue before removing so a retry can't re-pick the job mid-cancel,
#     and ALWAYS resumes the queue before exiting (so normal processing continues).
#   * Without FORCE it will NOT touch a job that is actively running — it tells you
#     to re-run with FORCE=1. FORCE restarts the worker deployment (which also stops
#     any OTHER job currently running on that worker — usually there is only one).
#   * Only ever removes the ONE job matching your needle (by bullmq id, uuid, or title).
#
# ENV OVERRIDES (defaults suit the B21 deployment)
#   BILBOMD_NS=b21-beamline            k8s namespace
#   BILBOMD_BACKEND_DEPLOY=bilbomd-backend   backend deployment (runs the node helper)
#   BILBOMD_WORKER_DEPLOY=bilbomd-worker     worker deployment (restarted only with FORCE=1)

set -euo pipefail

NS="${BILBOMD_NS:-b21-beamline}"
BACKEND="${BILBOMD_BACKEND_DEPLOY:-bilbomd-backend}"
WORKER="${BILBOMD_WORKER_DEPLOY:-bilbomd-worker}"

# ---- run the embedded node helper inside the backend pod -------------------
# args: MODE(list|cancel)  QUEUE  NEEDLE  KEEP_PAUSED(0|1)
remote() {
  kubectl -n "$NS" exec -i "deploy/$BACKEND" -- sh -s -- "$1" "$2" "$3" "$4" <<'REMOTE'
set -e
MODE="$1"; QUEUE="$2"; NEEDLE="$3"; KP="$4"
AQ=$(find /app -path "*dist/controllers/admin/allQueues.js" 2>/dev/null | head -1)
[ -z "$AQ" ] && AQ=$(find / -path "*dist/controllers/admin/allQueues.js" 2>/dev/null | head -1)
if [ -z "$AQ" ]; then echo "ERROR: could not find allQueues.js in the backend pod" >&2; exit 3; fi
# Also locate the Job model so we can mark the Mongo record Cancelled (the UI reads
# status from Mongo, not BullMQ — removing the queue job alone leaves it "Running").
SCH=$(find /app -path "*@bilbomd/mongodb-schema/dist/index.js" 2>/dev/null | head -1)
[ -z "$SCH" ] && SCH=$(find / -path "*@bilbomd/mongodb-schema/dist/index.js" 2>/dev/null | head -1)
cat > /tmp/bmcancel.mjs <<'MJS'
// Imports the app's own queue registry by absolute path so bullmq/ioredis
// resolve from the backend's node_modules (a bare import from /tmp would not).
const allq = (await import(process.env.ALLQUEUES_PATH)).allQueues
const [, , mode, queueName, needle] = process.argv
const q = allq[queueName]
if (!q) {
  console.log(`ERROR: no such queue "${queueName}" (have: ${Object.keys(allq).join(', ')})`)
  process.exit(2)
}
// Never scan 'completed' (can be huge, and completed jobs need no cancelling).
const states = ['active', 'waiting', 'delayed', 'paused', 'prioritized', 'failed']

if (mode === 'list') {
  const jobs = await q.getJobs(states, 0, 200)
  const live = jobs.filter(Boolean)
  if (!live.length) console.log(`(no live jobs in queue "${queueName}")`)
  for (const j of live) {
    const st = await j.getState()
    console.log(
      ['id=' + j.id, 'state=' + st,
       'title=' + (j.data?.title ?? j.name ?? '?'),
       'uuid=' + (j.data?.uuid ?? '?'),
       'attempts=' + j.attemptsMade].join('  ')
    )
  }
  process.exit(0)
}

// cancel mode
const keepPaused = process.env.KEEP_PAUSED === '1'
await q.pause()
console.log(`queue "${queueName}" PAUSED`)
const jobs = (await q.getJobs(states, 0, -1)).filter(Boolean)
const match = jobs.filter(
  (j) => String(j.id) === needle || j.data?.uuid === needle || j.data?.title === needle || j.name === needle
)
if (!match.length) {
  console.log(`no job matching "${needle}" -> nothing to cancel`)
  await q.resume(); console.log('queue RESUMED')
  console.log('STATUS=gone'); process.exit(0)
}
let anyActive = false
const removedUuids = []
for (const j of match) {
  const st = await j.getState()
  console.log(`match id=${j.id} title=${j.data?.title ?? j.name} state=${st} attempts=${j.attemptsMade}`)
  if (st === 'active') {
    anyActive = true
    console.log('  ACTIVE/locked -> a worker is running it; cannot remove while locked')
  } else {
    if (j.data?.uuid) removedUuids.push(j.data.uuid)
    await j.remove()
    console.log('  removed id=' + j.id)
  }
}
if (anyActive && keepPaused) {
  console.log('queue left PAUSED (force mode will restart the worker next)')
  console.log('STATUS=active'); process.exit(0)
}
await q.resume(); console.log('queue RESUMED')

// Mark the removed jobs' Mongo records Cancelled so the UI stops showing them as
// Running. Best-effort: a Mongo hiccup must not undo the (successful) BullMQ cancel.
if (removedUuids.length && process.env.SCHEMA_PATH) {
  try {
    const schema = await import(process.env.SCHEMA_PATH)
    const Job = schema.Job ?? schema.default?.Job
    if (Job) {
      const m = Job.base
      const { MONGO_USERNAME, MONGO_PASSWORD, MONGO_HOSTNAME, MONGO_PORT, MONGO_DB, MONGO_AUTH_SRC } = process.env
      const url = `mongodb://${MONGO_USERNAME}:${MONGO_PASSWORD}@${MONGO_HOSTNAME}:${MONGO_PORT}/${MONGO_DB}?authSource=${MONGO_AUTH_SRC}`
      m.set('strictQuery', false)
      await m.connect(url)
      const r = await Job.updateMany(
        { uuid: { $in: removedUuids }, status: { $nin: ['Completed', 'Cancelled'] } },
        { $set: { status: 'Cancelled' } }
      )
      console.log(`mongo: marked ${r.modifiedCount} job(s) Cancelled`)
      await m.disconnect()
    } else {
      console.log('mongo: Job model not found; skipped status update')
    }
  } catch (e) {
    console.log('mongo: status update failed (BullMQ cancel still succeeded): ' + e.message)
  }
}
console.log(anyActive ? 'STATUS=active' : 'STATUS=removed')
process.exit(0)
MJS
ALLQUEUES_PATH="$AQ" SCHEMA_PATH="$SCH" KEEP_PAUSED="$KP" node /tmp/bmcancel.mjs "$MODE" "$QUEUE" "$NEEDLE"
REMOTE
}

# ---- argument handling ----------------------------------------------------
if [ "${1:-}" = "--list" ] || [ "${1:-}" = "-l" ]; then
  remote list "${2:-bilbomd}" "" 0
  exit 0
fi
if [ -z "${1:-}" ] || [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  sed -n '2,40p' "$0"   # print the header/usage block
  exit 0
fi

NEEDLE="$1"
QUEUE="${2:-bilbomd}"
FORCE="${FORCE:-0}"

echo ">> cancelling job matching '$NEEDLE' on queue '$QUEUE' (namespace $NS)"
out="$(remote cancel "$QUEUE" "$NEEDLE" "$([ "$FORCE" = 1 ] && echo 1 || echo 0)")"
echo "$out"
status="$(printf '%s\n' "$out" | sed -n 's/^STATUS=//p' | tail -1)"

if [ "$status" = active ]; then
  if [ "$FORCE" = 1 ]; then
    echo ">> job is ACTIVE and FORCE=1: restarting the worker to release the lock"
    echo ">> (NOTE: this also stops any other job currently running on $WORKER)"
    kubectl -n "$NS" rollout restart "deploy/$WORKER"
    kubectl -n "$NS" rollout status "deploy/$WORKER" --timeout=600s
    echo ">> waiting 60s for the stalled job to leave 'active'..."
    sleep 60
    echo ">> removing now that the lock is released"
    out2="$(remote cancel "$QUEUE" "$NEEDLE" 0)"
    echo "$out2"
    status2="$(printf '%s\n' "$out2" | sed -n 's/^STATUS=//p' | tail -1)"
    if [ "$status2" = active ]; then
      echo ">> STILL active (it was re-picked faster than expected). Re-run: FORCE=1 $0 $NEEDLE $QUEUE"
      exit 1
    fi
    echo ">> done — job cancelled, queue resumed."
  else
    echo ">> job is RUNNING (active). It was left untouched and the queue is resumed."
    echo ">> To force-cancel it (restarts the worker): FORCE=1 $0 $NEEDLE $QUEUE"
    exit 1
  fi
fi
