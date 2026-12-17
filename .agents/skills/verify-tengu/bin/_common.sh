ROOT=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)
SKILL_DIR="$ROOT/.claude/skills/verify-tengu"
RUNS_DIR="$ROOT/tmp/verify-tengu"

usable() {
  local base=$1 bad=0
  curl -fsS "$base/sign-in" 2>/dev/null | grep -q 'id="user-password-sign-in-with-password"' \
    || { echo "GET /sign-in does not render the sign-in form"; bad=1; }
  local js
  js=$(curl -s -o /dev/null -w '%{http_code}' "$base/assets/app.js")
  [[ $js == 200 ]] || { echo "GET /assets/app.js -> $js (LiveView forms need it)"; bad=1; }
  return $bad
}

load_run() {
  local id=${1:-${RUN_ID:-}}
  if [[ -z "$id" ]]; then
    id=$(ls -1t "$RUNS_DIR" 2>/dev/null | head -1)
  fi
  if [[ -z "$id" || ! -f "$RUNS_DIR/$id/env" ]]; then
    echo "no verify-tengu run found (looked for '${id:-<newest>}' in $RUNS_DIR)" >&2
    return 1
  fi
  # shellcheck disable=SC1090
  source "$RUNS_DIR/$id/env"
}
