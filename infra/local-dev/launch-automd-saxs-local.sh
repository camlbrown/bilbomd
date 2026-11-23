#!/usr/bin/env bash
# launch-automd-saxs-local.sh — bring up the LOCAL Podman stack configured for the
# AutoMD-SAXS worker (the MD/SAXS path). This is the SAME host stack as
# launch-local-dev.sh (backend :3500 + worker :3000 + vite UI :3002 + podman
# mongo/redis); the only difference is the worker is pointed at the AutoMD-SAXS CLI
# shim and (optionally) a GPU.
#
# AutoMD-SAXS is NOT a Kubernetes workload — it runs locally (or on HPC). See
# docs/handover/AUTOMD_SAXS_FUTURE_K8S.md. The worker invokes the committed shim
# infra/automd-saxs/automd-saxs-run, which runs the automd-saxs CLI inside the
# AutoMD-SAXS runtime image (apps/worker/AUTOMD_SAXS_RUN.md documents the shim).
#
# Reference launcher committed for handover: parameterised via the environment, no
# hardcoded personal paths or secrets. Full guide: docs/handover/LOCAL_PODMAN.md.
#
# Usage:
#   WORKER_ENV=/path/to/worker.env BACKEND_ENV=/path/to/backend.env \
#   AUTOMD_SAXS_IMAGE=localhost/bilbomd-automd-saxs:dev AUTOMD_SAXS_GPU=1 \
#   infra/local-dev/launch-automd-saxs-local.sh
#   # CPU-only: AUTOMD_SAXS_GPU=0 … ;  skip the dist rebuild: SKIP_BUILD=1 …
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- parameters (override via environment) --------------------------------
: "${REPO:=$(git -C "$HERE" rev-parse --show-toplevel 2>/dev/null || echo "$HERE/../..")}"
: "${WORK_DIR:=${TMPDIR:-/tmp}/bilbomd-local-dev}"
: "${WORKER_ENV:?set WORKER_ENV to your worker env file}"
: "${BACKEND_ENV:?set BACKEND_ENV to your backend env file}"
: "${NODE_BIN_DIR:=}"
: "${MONGO_C:=bilbomd-local-mongodb-1}"
: "${REDIS_C:=bilbomd-local-redis-1}"
: "${MONGO_PORT:=28017}"
: "${REDIS_PORT:=7379}"
: "${UI_PORT:=3002}"
# AutoMD-SAXS specifics:
: "${AUTOMD_SAXS_BIN:=$REPO/infra/automd-saxs/automd-saxs-run}"   # committed shim
: "${AUTOMD_SAXS_IMAGE:=localhost/bilbomd-automd-saxs:dev}"        # runtime image
: "${AUTOMD_SAXS_GPU:=1}"                                          # 1=GPU, 0=CPU
: "${DEMO_EMAIL:=automd.saxs.demo@example.com}"
: "${DEMO_OTP:=automd-saxs-demo-view}"
LOGS="$WORK_DIR/logs"
[ -n "$NODE_BIN_DIR" ] && export PATH="$NODE_BIN_DIR:$PATH"
mkdir -p "$LOGS" "$WORK_DIR/pids"

log() { printf '  %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
wait_port() { local p="$1" t="${2:-45}" i=0; while [ "$i" -lt "$t" ]; do ss -ltn 2>/dev/null | grep -q ":$p\b" && return 0; sleep 1; i=$((i+1)); done; return 1; }
kill_by_match() { local m="$1" pid; pid=$(ps -eo pid,cmd | grep -F "$m" | grep -v grep | awk '{print $1}' | head -1); [ -n "$pid" ] && { kill "$pid" 2>/dev/null; log "killed $m ($pid)"; }; }
env_get() { grep -E "^$2=" "$1" 2>/dev/null | head -1 | cut -d= -f2-; }

[ -f "$WORKER_ENV" ]  || die "WORKER_ENV not found: $WORKER_ENV"
[ -f "$BACKEND_ENV" ] || die "BACKEND_ENV not found: $BACKEND_ENV"
[ -x "$AUTOMD_SAXS_BIN" ] || log "note: AUTOMD_SAXS_BIN not executable yet: $AUTOMD_SAXS_BIN"

# ---- backing containers ----
log "ensuring mongo/redis containers…"
podman start "$MONGO_C" >/dev/null 2>&1 || true
podman start "$REDIS_C" >/dev/null 2>&1 || true
wait_port "$MONGO_PORT" 30 || die "mongo (:$MONGO_PORT) did not come up"
wait_port "$REDIS_PORT" 30 || die "redis (:$REDIS_PORT) did not come up"

# ---- build dist (skippable) ----
if [ "${SKIP_BUILD:-0}" != "1" ]; then
  log "building dist (SKIP_BUILD=1 to skip)…"
  ( cd "$REPO" && for p in bilbomd-types mongodb-schema md-utils worker backend; do
      pnpm -F "@bilbomd/$p" build || exit 1
    done ) >"$LOGS/build.log" 2>&1 || die "build FAILED — see $LOGS/build.log"
fi

# ---- stop previous host services ----
kill_by_match "apps/worker/dist/worker.js"
kill_by_match "apps/backend/dist/server.js"
kill_by_match "vite/bin/vite"
sleep 3

# ---- launch backend + worker (worker gets the AutoMD-SAXS env) ----
setsid bash "$HERE/relaunch-node.sh" "$BACKEND_ENV" "$REPO/apps/backend" "$REPO/apps/backend/dist/server.js" "$LOGS/backend.log" </dev/null >/dev/null 2>&1 &
# Export the AutoMD-SAXS vars so the worker (loaded from WORKER_ENV) sees them too.
AUTOMD_SAXS_BIN="$AUTOMD_SAXS_BIN" AUTOMD_SAXS_IMAGE="$AUTOMD_SAXS_IMAGE" AUTOMD_SAXS_GPU="$AUTOMD_SAXS_GPU" \
  setsid bash "$HERE/relaunch-node.sh" "$WORKER_ENV" "$WORK_DIR" "$REPO/apps/worker/dist/worker.js" "$LOGS/worker.log" </dev/null >/dev/null 2>&1 &

# ---- fresh vite UI ----
rm -rf "$REPO/apps/ui/node_modules/.vite"
( cd "$REPO/apps/ui" && setsid env -i HOME="$HOME" PATH="$PATH" \
    BILBOMD_UI_PORT="$UI_PORT" GIT_HASH="$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo dev)" \
    node node_modules/vite/bin/vite.js --force </dev/null >"$LOGS/vite.log" 2>&1 & )

# ---- readiness ----
wait_port 3000 45 && log "worker ready on :3000"       || die "worker did NOT come up — see $LOGS/worker.log"
wait_port 3500 45 && log "backend ready on :3500"      || die "backend did NOT come up — see $LOGS/backend.log"
wait_port "$UI_PORT" 60 && log "UI ready on :$UI_PORT" || die "UI did NOT come up — see $LOGS/vite.log"

# ---- seed demo login (DEV ONLY; creds read from backend env, never hardcoded) ----
MU="$(env_get "$BACKEND_ENV" MONGO_USERNAME)"; MP="$(env_get "$BACKEND_ENV" MONGO_PASSWORD)"
MDB="$(env_get "$BACKEND_ENV" MONGO_DB)"; MDB="${MDB:-bilbomd}"
if [ -n "$MU" ] && [ -n "$MP" ]; then
  podman exec "$MONGO_C" mongosh "mongodb://$MU:$MP@localhost:27017/$MDB?authSource=admin" --quiet --eval "
    db.users.updateOne({email:\"$DEMO_EMAIL\"},
      {\$setOnInsert:{username:\"automd_saxs_demo\",roles:[\"User\",\"Admin\"],refreshToken:[],apiTokens:[],oauth:[],previousEmails:[],status:\"Active\",active:true,createdAt:new Date(),jobs:[]},
       \$set:{otp:{code:\"$DEMO_OTP\",expiresAt:new Date(\"2027-12-31T00:00:00Z\"),attempts:0}}},{upsert:true});
    print(\"OTP seeded\");" 2>&1 | grep -i seeded || log "OTP seed skipped (check mongo)"
else
  log "skipped OTP seed (MONGO_USERNAME/PASSWORD not in $BACKEND_ENV)"
fi

cat <<EOF

AutoMD-SAXS local dev stack is up.
  UI:        http://localhost:$UI_PORT
  Login:     http://localhost:$UI_PORT/auth/$DEMO_OTP   (demo user $DEMO_EMAIL)
  worker CLI: $AUTOMD_SAXS_BIN  (image $AUTOMD_SAXS_IMAGE, GPU=$AUTOMD_SAXS_GPU)
  logs:      $LOGS/{backend,worker,vite}.log
EOF
