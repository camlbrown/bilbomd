#!/usr/bin/env bash
# relaunch-node.sh <env_file> <cwd> <node_script> <logfile>
# Minimal launcher used by launch-local-dev.sh: load a newline-delimited KEY=value
# env file into the environment, cd to <cwd>, and exec a Node script with stdout+
# stderr redirected to <logfile>. Kept tiny and dependency-free on purpose.
set -uo pipefail
ENVF="$1"; CWD="$2"; SCRIPT="$3"; LOG="$4"

set -a
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    ''|'#'*) continue ;;        # skip blanks and comments
    BASH_FUNC_*) continue ;;    # skip exported bash functions
  esac
  export "$line" 2>/dev/null || true
done < "$ENVF"
set +a

cd "$CWD" || exit 1
exec node "$SCRIPT" > "$LOG" 2>&1
