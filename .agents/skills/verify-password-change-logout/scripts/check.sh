#!/usr/bin/env bash
# One command: model-check "a password change or reset logs out every older session"
# against the auth config compiled from this checkout.
#
# Exit 0  must-hold rules pass and every known finding still reproduces as recorded.
# Exit 1  a must-hold rule broke (see holds.cfg). Real regression or model error.
# Exit 2  tooling problem, or deps moved off the versions the model was written against.
# Exit 3  a known finding no longer reproduces (fixed in code, or the model drifted). Review.
# Exit 4  (--replay) a replay of a finding against the real code no longer behaves as recorded.
#
# --replay  also run replay/password_change_replay_test.exs and the app's regression
#           tests for fixed findings (needs the test Postgres).
set -uo pipefail
REPLAY=0
[ "${1:-}" = "--replay" ] && REPLAY=1

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
cd "$ROOT"

declare -A PINNED=( [ash]=3.42.1 [ash_authentication]=4.15.4 [ash_postgres]=2.16.0 [ash_authentication_phoenix]=2.17.4 )
deps_ok=1
for dep in "${!PINNED[@]}"; do
  locked=$(grep -oE "\"$dep\": \{:hex, :$dep, \"[^\"]+\"" mix.lock | sed -E 's/.*"([^"]+)"$/\1/')
  if [ "$locked" != "${PINNED[$dep]}" ]; then
    echo "DEPS MOVED: $dep is $locked in mix.lock, model was written against ${PINNED[$dep]}." >&2
    deps_ok=0
  fi
done
if [ $deps_ok -eq 0 ]; then
  echo "Re-read the covered deps files listed in SKILL.md, update the model if a step changed, then update PINNED in scripts/check.sh." >&2
  exit 2
fi

SYNC=$(grep -oE 'Sync commit: `[0-9a-f]{40}`' "$SKILL_DIR/SKILL.md" 2>/dev/null | grep -oE '[0-9a-f]{40}')
COVERED=(lib/tengu/accounts/user.ex lib/tengu/accounts/user/preparations/recheck_password_after_sign_in.ex lib/tengu/accounts/token.ex lib/tengu_web/router.ex lib/tengu_web/controllers/auth_controller.ex mix.lock)
if [ -n "$SYNC" ]; then
  drift=$(git diff --name-only "$SYNC" -- "${COVERED[@]}" 2>/dev/null)
  if [ -n "$drift" ]; then
    echo "NOTE: covered files changed since sync commit ${SYNC:0:12}:"
    echo "$drift" | sed 's/^/  /'
    echo "  Confirm the model still describes them (see SKILL.md) before moving the sync commit."
  fi
fi

JAR=$("$SKILL_DIR/scripts/fetch_tla.sh") || exit 2
WORK=$(mktemp -d "${TMPDIR:-/tmp}/verify-password-change-logout.XXXXXX")
cp "$SKILL_DIR"/model/*.tla "$SKILL_DIR"/model/*.cfg "$WORK"/

echo "== Extracting auth config from the compiled app (MIX_ENV=test)"
if ! MIX_ENV=test mix run --no-start "$SKILL_DIR/scripts/extract_facts.exs" "$WORK/CodeFacts.tla" > "$WORK/facts.out" 2>&1; then
  cat "$WORK/facts.out" >&2
  echo "fact extraction failed (does the app compile?)" >&2
  exit 2
fi
grep -v '^\\\*' "$WORK/facts.out" | grep ' == ' | sed 's/^/  /'

run_tlc() {
  ( cd "$WORK" && java -XX:+UseParallelGC -cp "$JAR" tlc2.TLC -workers auto -cleanup \
      -metadir "$WORK/states-$1" -config "$1.cfg" PasswordChangeLogout.tla > "$WORK/$1.out" 2>&1 )
}

status=0
echo "== Must hold: TypeOK, StoredSessionsRevoked, NoStaleSession, ResetSessionUsable"
run_tlc holds; rc=$?
if [ $rc -eq 0 ]; then
  echo "  PASS ($(grep -oE '[0-9,]+ distinct states found' "$WORK/holds.out" | tail -1))"
elif [ $rc -eq 12 ]; then
  echo "  FAIL: $(grep -m1 -E 'Invariant .* is violated' "$WORK/holds.out")"
  echo "  Counterexample: $WORK/holds.out"
  status=1
else
  echo "  TLC ERROR (exit $rc): $WORK/holds.out"; tail -20 "$WORK/holds.out"; exit 2
fi

for f in finding-reset-link-reuse; do
  echo "== Known finding: $f (expected to be violated)"
  run_tlc "$f"; rc=$?
  if [ $rc -eq 12 ]; then
    echo "  STILL PRESENT: $(grep -m1 -E 'Invariant .* is violated' "$WORK/$f.out")"
  elif [ $rc -eq 0 ]; then
    echo "  NO LONGER REPRODUCES: the rule now holds. If the code was fixed, move it to holds.cfg (see SKILL.md)."
    [ $status -eq 0 ] && status=3
  else
    echo "  TLC ERROR (exit $rc): $WORK/$f.out"; tail -20 "$WORK/$f.out"; exit 2
  fi
done

if [ $REPLAY -eq 1 ]; then
  echo "== Replaying findings against the real code (mix test)"
  if mix test "$SKILL_DIR/replay/password_change_replay_test.exs" test/tengu/accounts > "$WORK/replay.out" 2>&1; then
    echo "  PASS: $(grep -E '^Result:|tests?, [0-9]+ failures?' "$WORK/replay.out" | tail -1)"
  else
    echo "  FAIL: see $WORK/replay.out"; grep -E '^\s+[0-9]+\) test' "$WORK/replay.out" | sed 's/^/  /'
    [ $status -eq 0 ] && status=4
  fi
fi

echo "== TLC outputs and the generated CodeFacts.tla: $WORK"
exit $status
