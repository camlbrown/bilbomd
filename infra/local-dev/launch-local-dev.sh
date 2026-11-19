#!/usr/bin/env bash
# launch-local-dev.sh — one-command bring-up of the LOCAL Podman BilboMD dev stack
# (Carbonara built from source), for developing/testing the same code that runs on
# the B21 Kubernetes cluster. The ONLY intended difference from k8s is the Carbonara
# exec mode: locally Carbonara runs in nested Podman containers (CARBONARA_EXEC=podman);
# on k8s it runs in-process (CARBONARA_EXEC=inprocess).
#
# Brings up (all from local source in this repo):
#   * mongo + redis  Podman containers
#   * backend  :3500  node apps/backend/dist/server.js
#   * worker   :3000  node apps/worker/dist/worker.js
#   * vite UI  :3002  pnpm/vite dev server (fresh .vite cache each start)
#
# This is a REFERENCE TEMPLATE committed for handover. It is parameterised via the
# environment variables below — set them (or edit the defaults) for your machine.
# The full walkthrough, including how to create the env files and the demo login,
# is in docs/handover/LOCAL_PODMAN.md.
#
# Usage:
#   infra/local-dev/launch-local-dev.sh              # full (rebuilds dist first)
#   SKIP_BUILD=1 infra/local-dev/launch-local-dev.sh # skip the dist rebuild (faster)
#
# Required env files (NOT committed — contain DB creds/JWT secrets; see
#   infra/local-dev/carbonara-dev.env.example + infra/.env.example):
#   WORKER_ENV, BACKEND_ENV  — newline-delimited KEY=value files
#
# Stop: kill the worker/backend/vite processes (this script stops previous ones on
#   each run) and `podman stop` the mongo/redis containers.

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ---- parameters (override via environment) --------------------------------
: "${REPO:=$(git -C "$HERE" rev-parse --show-toplevel 2>/dev/null || echo "$HERE/../..")}"
: "${WORK_DIR:=${TMPDIR:-/tmp}/bilbomd-local-dev}"      # scratch for logs/pids
: "${WORKER_ENV:?set WORKER_ENV to your worker env file (see carbonara-dev.env.example)}"
: "${BACKEND_ENV:?set BACKEND_ENV to your backend env file (see infra/.env.example)}"
: "${NODE_BIN_DIR:=}"                                   # optional: prepend a node/bin to PATH
: "${MONGO_C:=bilbomd-local-mongodb-1}"                 # mongo container name
: "${REDIS_C:=bilbomd-local-redis-1}"                   # redis container name
: "${MONGO_PORT:=28017}"                                # host port mongo is published on
: "${REDIS_PORT:=7379}"                                 # host port redis is published on
: "${UI_PORT:=3002}"
: "${DEMO_EMAIL:=carbonara.demo@example.com}"           # local demo login user
: "${DEMO_OTP:=carbonara-demo-view}"                    # local demo login OTP (dev only)
LOGS="$WORK_DIR/logs"
[ -n "$NODE_BIN_DIR" ] && export PATH="$NODE_BIN_DIR:$PATH"
mkdir -p "$LOGS" "$WORK_DIR/pids"

log() { printf '  %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

wait_port() {  # $1 port  $2 timeout_s
  local port="$1" timeout="${2:-45}" i=0
  while [ "$i" -lt "$timeout" ]; do
    ss -ltn 2>/dev/null | grep -q ":$port\b" && return 0
    sleep 1; i=$((i+1))
  done
  return 1
}
kill_by_match() {  # $1 substring of the process cmdline
  local m="$1" pid
  pid=$(ps -eo pid,cmd | grep -F "$m" | grep -v grep | awk '{print $1}' | head -1)
  [ -n "$pid" ] && { kill "$pid" 2>/dev/null; log "killed $m (pid $pid)"; }
}
# read a KEY from a newline-delimited KEY=value env file (no secret echoed)
env_get() { grep -E "^$2=" "$1" 2>/dev/null | head -1 | cut -d= -f2-; }

[ -f "$WORKER_ENV" ]  || die "WORKER_ENV not found: $WORKER_ENV"
[ -f "$BACKEND_ENV" ] || die "BACKEND_ENV not found: $BACKEND_ENV"

# ---- 0) backing containers (mongo/redis) ----
log "ensuring mongo/redis containers…"
podman start "$MONGO_C" >/dev/null 2>&1 || true
podman start "$REDIS_C" >/dev/null 2>&1 || true
wait_port "$MONGO_PORT" 30 || die "mongo (:$MONGO_PORT) did not come up"
wait_port "$REDIS_PORT" 30 || die "redis (:$REDIS_PORT) did not come up"

# ---- 1) rebuild dist so backend/worker match current source (skippable) ----
if [ "${SKIP_BUILD:-0}" != "1" ]; then
  log "building dist (SKIP_BUILD=1 to skip)…"
  ( cd "$REPO" && for p in bilbomd-types mongodb-schema md-utils worker backend; do
      pnpm -F "@bilbomd/$p" build || exit 1
    done ) >"$LOGS/build.log" 2>&1 || die "build FAILED — see $LOGS/build.log"
fi

# ---- 2) stop any previous host worker/backend/vite ----
kill_by_match "apps/worker/dist/worker.js"
kill_by_match "apps/backend/dist/server.js"
kill_by_match "vite/bin/vite"
sleep 3

# ---- 3) launch worker + backend via relaunch-node.sh (each sources its env file) ----
setsid bash "$HERE/relaunch-node.sh" "$WORKER_ENV"  "$WORK_DIR"          "$REPO/apps/worker/dist/worker.js"  "$LOGS/worker.log"  </dev/null >/dev/null 2>&1 &
setsid bash "$HERE/relaunch-node.sh" "$BACKEND_ENV" "$REPO/apps/backend" "$REPO/apps/backend/dist/server.js" "$LOGS/backend.log" </dev/null >/dev/null 2>&1 &

# ---- 4) launch a FRESH vite (clear the .vite cache to dodge stale-cache issues) ----
rm -rf "$REPO/apps/ui/node_modules/.vite"
( cd "$REPO/apps/ui" && setsid env -i \
    HOME="$HOME" PATH="$PATH" \
    BILBOMD_UI_PORT="$UI_PORT" GIT_HASH="$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo dev)" \
    node node_modules/vite/bin/vite.js --force </dev/null >"$LOGS/vite.log" 2>&1 & )

# ---- 5) wait for readiness ----
wait_port 3000 45 && log "worker ready on :3000"       || die "worker did NOT come up — see $LOGS/worker.log"
wait_port 3500 45 && log "backend ready on :3500"      || die "backend did NOT come up — see $LOGS/backend.log"
wait_port "$UI_PORT" 60 && log "UI ready on :$UI_PORT" || die "UI did NOT come up — see $LOGS/vite.log"

# ---- 6) seed a long-lived demo login OTP (DEV ONLY) ----
# Mongo admin creds are read from the backend env file, never hardcoded.
MU="$(env_get "$BACKEND_ENV" MONGO_USERNAME)"
MP="$(env_get "$BACKEND_ENV" MONGO_PASSWORD)"
MDB="$(env_get "$BACKEND_ENV" MONGO_DB)"; MDB="${MDB:-bilbomd}"
if [ -n "$MU" ] && [ -n "$MP" ]; then
  podman exec "$MONGO_C" mongosh \
    "mongodb://$MU:$MP@localhost:27017/$MDB?authSource=admin" \
    --quiet --eval "
    db.users.updateOne(
      {email:\"$DEMO_EMAIL\"},
      {\$setOnInsert:{username:\"carbonara_demo\",roles:[\"User\",\"Admin\"],refreshToken:[],
        apiTokens:[],oauth:[],previousEmails:[],status:\"Active\",active:true,
        createdAt:new Date(),jobs:[]},
       \$set:{otp:{code:\"$DEMO_OTP\",expiresAt:new Date(\"2027-12-31T00:00:00Z\"),attempts:0}}},
      {upsert:true});
    print(\"OTP seeded\");" 2>&1 | grep -i seeded || log "OTP seed step skipped (check mongo)"
else
  log "skipped OTP seed (MONGO_USERNAME/PASSWORD not in $BACKEND_ENV)"
fi

cat <<EOF

BilboMD local dev stack is up.
  UI:       http://localhost:$UI_PORT
  Login:    http://localhost:$UI_PORT/auth/$DEMO_OTP   (demo user $DEMO_EMAIL)
  backend:  http://localhost:3500/healthcheck
  logs:     $LOGS/{worker,backend,vite}.log
EOF
