#!/usr/bin/env bash
# sync-carbonara.sh — READ-ONLY report of how a fresh upstream Carbonara checkout
# differs from (a) the source the worker image is built from and (b) our vendored
# BilboMD wrapper/helpers. Use it when the Carbonara author ships an update to see
# exactly which engine files changed, so you know what to re-mount (to validate)
# and then rebuild into the image.
#
# It NEVER copies or overwrites anything.
#
# Reference script committed for handover. Paths are parameterised via the
# environment — set them for your machine (defaults are placeholders). See
# docs/handover/DEVELOPER_GUIDE.md §8 (upstream merges) and
# docs/handover/REPOSITORY_OWNERSHIP.md §4 (engine-fork homing).
set -uo pipefail

# A tracked git clone of the UPSTREAM Carbonara (Prior-Lab) you want to compare in.
: "${CLONE:?set CLONE=/path/to/upstream/carbonara (a git checkout to pull+compare)}"
# The engine source the worker image is built FROM (our patched fork's working copy).
: "${IMG_SRC:?set IMG_SRC=/path/to/Carbonara (what bilbomd-worker-carbonara.dockerfile COPYs)}"
# Our vendored BilboMD wrapper/helpers (source of truth) — this repo's infra/carbonara.
: "${VENDORED:=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"

echo "== Pulling latest upstream into $CLONE =="
if git -C "$CLONE" rev-parse --git-dir >/dev/null 2>&1; then
  before=$(git -C "$CLONE" rev-parse --short HEAD 2>/dev/null)
  git -C "$CLONE" pull --ff-only 2>&1 | sed 's/^/  /'
  after=$(git -C "$CLONE" rev-parse --short HEAD 2>/dev/null)
  echo "  HEAD: $before -> $after"
else
  echo "  WARNING: $CLONE is not a git repo — can't pull. Re-clone it."
fi

diff_count() { # $1 base $2 new -> "+A -D" | "identical" | "absent-in-target"
  [ -f "$1" ] || { echo "absent-in-target"; return; }
  local a d
  a=$(diff "$1" "$2" 2>/dev/null | grep -cE '^>')
  d=$(diff "$1" "$2" 2>/dev/null | grep -cE '^<')
  if [ "$a" = 0 ] && [ "$d" = 0 ]; then echo "identical"; else echo "+$a -$d"; fi
}

echo ""
echo "== Engine files: upstream clone vs IMAGE BUILD SOURCE ($IMG_SRC) =="
echo "   (changed ones need re-mount to validate, then an image rebuild to bake in)"
for f in CarbonaraDataTools.py setup_carbonara.py setup_carbonara_allAtom.py \
         watch_and_backmap.py monitor_utils.py backmap_cli.py \
         backmapping_funcs.py backmapping_funcs_with_cg2all_v2.py fittingAnalysis.py \
         run_frontend.py; do
  [ -f "$CLONE/$f" ] || continue
  printf "  %-42s %s\n" "$f" "$(diff_count "$IMG_SRC/$f" "$CLONE/$f")"
done

echo ""
echo "== Vendored wrapper/helpers: upstream clone vs OUR copy ($VENDORED) =="
echo "   (BilboMD-owned; we maintain them — do not blindly overwrite)"
for f in carbonara_bilbomd_runner_refined.py carbonara_initfoxs.py; do
  [ -f "$CLONE/$f" ] || { printf "  %-42s upstream-absent (ours only)\n" "$f"; continue; }
  printf "  %-42s %s\n" "$f" "$(diff_count "$VENDORED/$f" "$CLONE/$f")"
done

echo ""
echo "== New files upstream not in the image source =="
comm -23 <(ls "$CLONE" 2>/dev/null | sort) <(ls "$IMG_SRC" 2>/dev/null | sort) | sed 's/^/  /'

echo ""
echo "Done. Mount changed engine files via CARBONARA_*_MOUNT (local dev) to validate,"
echo "then rebuild the worker image once proven."
