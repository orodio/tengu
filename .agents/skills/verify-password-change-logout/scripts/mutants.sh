#!/usr/bin/env bash
# Proves check.sh can still fail: applies each scratch break below to
# lib/tengu/accounts/user.ex, runs check.sh, expects exit 1 on the named
# invariant, and restores the file.
#
# Exit 0  every mutant is caught as expected.
# Exit 1  a mutant survived (check.sh passed, or failed on another invariant),
#         or a mutant's edit no longer matches user.ex (update the mutant).
# Exit 2  user.ex has uncommitted changes; commit or stash them first.
#
# Run from anywhere in the repo:
#   .claude/skills/verify-password-change-logout/scripts/mutants.sh
set -uo pipefail

SKILL_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(git -C "$SKILL_DIR" rev-parse --show-toplevel)"
cd "$ROOT"
USER_EX=lib/tengu/accounts/user.ex

if ! git diff --quiet HEAD -- "$USER_EX"; then
  echo "$USER_EX has uncommitted changes; mutants.sh edits and restores it, so commit or stash first." >&2
  exit 2
fi

BACKUP=$(mktemp)
cp "$USER_EX" "$BACKUP"
trap 'cp "$BACKUP" "$USER_EX"; rm -f "$BACKUP"' EXIT

status=0

# mutant NAME EXPECTED PERL_SUBSTITUTION
# EXPECTED is the invariant check.sh must report, or several joined by "/".
# TLC stops at the first violation it finds, so a break that violates two
# invariants lists both. Substitutions match code, never comments, so that
# editing a comment in user.ex does not make a mutant stale.
mutant() {
  local name=$1 expected=$2 subst=$3
  cp "$BACKUP" "$USER_EX"
  perl -0pi -e "$subst" "$USER_EX"
  if cmp -s "$BACKUP" "$USER_EX"; then
    printf 'STALE     %-45s edit no longer matches user.ex\n' "$name"
    status=1
    return
  fi
  local out rc got
  out=$("$SKILL_DIR/scripts/check.sh" 2>&1)
  rc=$?
  got=$(grep -m1 -oE 'FAIL: Error: Invariant [A-Za-z]+' <<<"$out" | awk '{print $4}')
  if [ $rc -eq 1 ] && [[ "/$expected/" == *"/$got/"* ]]; then
    printf 'CAUGHT    %-45s exit 1, %s violated\n' "$name" "$got"
  else
    printf 'SURVIVED  %-45s exit %s, expected %s, got %s\n' "$name" "$rc" "$expected" "${got:-no violation}"
    status=1
  fi
}

# Blank and comment lines between two code lines.
GAP='(?:[ \t]*(?:#[^\n]*)?\n)*'

mutant "exclude user tokens from log-out" StoredSessionsRevoked \
  's/(log_out_everywhere do\n)/$1        exclude_purposes ["revocation", "user"]\n/'
mutant "keep sign-in tokens through log-out" NoStaleSession \
  's/(log_out_everywhere do\n)/$1        exclude_purposes ["revocation", "sign_in"]\n/'
mutant "drop the recheck from sign_in_with_password" NoStaleSession \
  "s/(prepare AshAuthentication\\.Strategy\\.Password\\.SignInPreparation\\n)$GAP[ \\t]*prepare Tengu\\.Accounts\\.User\\.Preparations\\.RecheckPasswordAfterSignIn\\n/\$1/"
mutant "reset logs out after issuing its token" ResetSessionUsable \
  "s/([ \\t]*change \\{AshAuthentication\\.AddOn\\.LogOutEverywhere\\.OnPasswordChange,\\n[ \\t]*hashed_password_field: :hashed_password\\}\\n)($GAP[ \\t]*change AshAuthentication\\.GenerateTokenChange\\n)/\$2\$1/"
mutant "global log-out also runs on reset" ResetSessionUsable \
  's/,\n *where: negate\(action_is\(:reset_password_with_token\)\)//'
mutant "global log-out watches confirmed_at" ResetSessionUsable/StoredSessionsRevoked \
  's/(OnPasswordChange,\n *hashed_password_field: ):hashed_password(\},\n *on: \[:update\])/$1:confirmed_at$2/'
mutant "drop the global log-out change" StoredSessionsRevoked \
  's/\n  changes do\n(?:(?!\n  end\n).)*?OnPasswordChange.*?\n  end\n//s'

exit $status
