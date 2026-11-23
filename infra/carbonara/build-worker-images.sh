#!/usr/bin/env bash
# build-worker-images.sh — build the full "updated Carbonara" image set from source:
# the 3-step worker chain (branch worker → +AutoMD-SAXS → +Carbonara) plus backend
# and UI. This is the concrete companion to docs/handover/DEVELOPER_GUIDE.md §5.
#
# Reference build script committed for handover. Paths/tags are parameterised via
# the environment (defaults are placeholders — set them for your machine). The
# cluster never builds code; you build here with Podman, then push + helm upgrade
# (see docs/handover/KUBERNETES_DEPLOYMENT.md).
#
# PREREQUISITES
#   * REPO points at this repository checkout.
#   * WT points at the build context for the AutoMD-SAXS layer (step 2).
#   * CB points at the Carbonara build context (step 3) — it MUST contain:
#       - Carbonara/  : the patched engine source (our fork; record the commit!)
#       - the wrapper scripts from this repo's infra/carbonara/*.py
#       - infra/carbonara/bilbomd-worker-carbonara.dockerfile
#     See infra/carbonara/README.md and REPOSITORY_OWNERSHIP.md §4 (engine-fork homing).
set -euo pipefail

: "${REPO:?set REPO=/path/to/this/repo checkout}"
: "${WT:?set WT=/path/to/automd-saxs build context (step 2)}"
: "${CB:?set CB=/path/to/carbonara build context (step 3, contains Carbonara/ + wrappers)}"
: "${TAG:?set TAG=updated-carbonara-YYYYMMDD (immutable dated tag; never :latest)}"
: "${REGISTRY:=localhost}"                       # e.g. gitlab.diamond.ac.uk:5050/<ns>/bilbomd
export TMPDIR="${TMPDIR:-/tmp}"

cd "$REPO"
echo "###### WORKER 1/3: branch worker ($(date)) ######"
podman build -f apps/worker/bilbomd-worker.dockerfile \
  -t "$REGISTRY/bilbomd-worker-branch:$TAG" .

echo "###### WORKER 2/3: + AutoMD-SAXS ($(date)) ######"
podman build -f "$REPO/infra/automd-saxs/Dockerfile" \
  --build-arg BASE_IMAGE="$REGISTRY/bilbomd-worker-branch:$TAG" \
  -t "$REGISTRY/bilbomd-worker-combined:$TAG" "$WT"

echo "###### WORKER 3/3: + Carbonara (engine + wrappers) ($(date)) ######"
cd "$CB"
podman build -f bilbomd-worker-carbonara.dockerfile \
  --build-arg BASE_IMAGE="$REGISTRY/bilbomd-worker-combined:$TAG" \
  -t "$REGISTRY/bilbomd-worker:$TAG" .
cd "$REPO"

echo "###### BACKEND ($(date)) ######"
podman build -f apps/backend/bilbomd-backend.dockerfile -t "$REGISTRY/bilbomd-backend:$TAG" .

echo "###### UI ($(date)) ######"
podman build -f apps/ui/bilbomd-ui.dockerfile -t "$REGISTRY/bilbomd-ui:$TAG" .

echo "###### BUILD COMPLETE ($(date)) ######"
podman images | grep "$TAG" || true
echo "For a small change, prefer a thin overlay instead of a full rebuild —"
echo "see infra/carbonara/overlays/ and DEVELOPER_GUIDE.md §5."
