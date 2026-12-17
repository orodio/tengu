---
name: verify-password-change-logout
description: "Model-checks (TLA+) Tengu's promise that a password change or reset logs out every session issued under the old password. It covers sign-in/token issuance, change_password, reset_password_with_token, log_out_everywhere and token revocation. Use before merging any change to lib/tengu/accounts/user.ex or token.ex (the authentication block, tokens, password strategy, log_out_everywhere, reset or sign-in actions), to the auth plugs in router.ex or auth_controller.ex, or to ash / ash_authentication versions in mix.lock."
---

# Verify: a password change logs out every older session

**Promise.** Once a password change or password reset of a user commits, no session token issued on the strength of the old password can still authenticate that user.

**Harm if broken.** The owner changes or resets their password because someone else knows it or holds their session, and that person stays signed in.

The check is a TLA+ model of the real steps, checked by TLC over every interleaving of concurrent requests. Its constants come from the compiled `Tengu.Accounts.User`, so config changes in `user.ex` reach the model without anyone editing it.

## Run it

From the repo root:

```sh
.claude/skills/verify-password-change-logout/scripts/check.sh            # ~5 s
.claude/skills/verify-password-change-logout/scripts/check.sh --replay   # + replays findings on the real code (needs test Postgres)
```

The first run downloads the pinned `tla2tools.jar` v1.8.0 (sha256 checked) into `tools/tla/` (gitignored). It needs Java on `PATH` and a compiling app (`MIX_ENV=test`).

| Exit | Meaning | Do |
| --- | --- | --- |
| 0 | Every rule in `holds.cfg` holds, and each known finding still reproduces | Nothing. |
| 1 | A must-hold rule broke | Read the trace. It is either a real regression or a model error. See below. |
| 2 | Tooling error, or deps moved off the versions the model describes | Re-read the covered deps files, update the model, then update `PINNED` in `check.sh`. |
| 3 | A known finding no longer reproduces | Either the code fixed it (move the rule into `holds.cfg`, delete its `finding-*.cfg`, and update the table below) or the model drifted. |
| 4 | `--replay`: a replay test of a finding failed | The real code no longer behaves as recorded. Compare it with the model. |

Read every TLC result (`<workdir>/*.out`, path printed at the end) with the pstack **/statechart** skill. For each violation it gives the shortest path in plain words, and when the check passes it charts how the system moves between states. Give it `model/PasswordChangeLogout.tla`, the generated `CodeFacts.tla` from the workdir, and the `.cfg` in question.

## Does my change touch this?

Yes, if it changes any of these:
- `lib/tengu/accounts/user.ex`: `authentication do` (tokens, `log_out_everywhere`, password/resettable, `remember_me`), the `changes` block (it, not `apply_on_password_change?`, wires log-out on password change), the actions `sign_in_with_password`, `sign_in_with_token`, `change_password`, `reset_password_with_token`, `request_password_reset_token`, or adds update actions that change `hashed_password`.
- `lib/tengu/accounts/token.ex`: any action, especially `store_token`, `revoke_token`, `revoke_all_stored_for_subject`, `revoked?`, `get_token`.
- `lib/tengu_web/router.ex`: the `load_from_session` / `load_from_bearer` plugs, or a new auth entry point such as `sign_in_with_remember_me`.
- `lib/tengu_web/controllers/auth_controller.ex`: `success/4` (which token goes into the session).
- `mix.lock`: `ash`, `ash_authentication`, `ash_postgres`, `ash_authentication_phoenix`.
- `lib/tengu/accounts/user/preparations/recheck_password_after_sign_in.ex`.
- Any new code that mints session tokens (`AshAuthentication.Jwt.token_for_user`) or changes a password. A new sign-in action needs `RecheckPasswordAfterSignIn` as its last preparation, and a model step.

`check.sh` prints the covered files that changed since the sync commit.

## What the model says, in the code's words

One user. Each model action is one indivisible step in the code. Postgres is at READ COMMITTED. Password transactions serialize on the `users` row lock.

| Model action | Code |
| --- | --- |
| `PasswordChecked` | `Strategy.Password.SignInPreparation`: reads the user, then bcrypt `valid?`, with no transaction |
| `TokenStored` | `Jwt.token_for_user` → `maybe_store_token` → `TokenResource.Actions.store_token`, its own autocommit insert. Purpose `user` (controller/GraphQL) or `sign_in` (LiveView form). With `SignInRechecks` the client does not get the token yet |
| `SignInRecheck` | `Tengu.Accounts.User.Preparations.RecheckPasswordAfterSignIn`, the last after_action of `sign_in_with_password`: `SELECT hashed_password … FOR SHARE` (waits while a password transaction holds the `users` row lock), compare with the hash the check read; if different, `TokenResource.revoke` and fail, else hand the token to the client |
| `ExchangeVerifies` / `ExchangeReads` / `ExchangeConsumes` / `ExchangeIssues` / `ExchangeRecheck` | `SignInWithTokenPreparation`: before_action `Jwt.verify`, the user SELECT, then `TokenResource.revoke(single_use?: true)` (conditional upsert, waits on a row locked by revoke-all), then `Jwt.token_for_user`, then `RecheckPasswordAfterSignIn` as above, compared with the hash the SELECT read |
| `ChangeUpdatesHash` → `ChangeRevokesAll` → `ChangeCommits` | `change_password` transaction: `HashPasswordChange`, then the global `LogOutEverywhere.OnPasswordChange` after_action → `LogOutEverywhere.Action` → bulk `revoke_all_stored_for_subject` (one `UPDATE tokens SET purpose='revocation' WHERE subject=… AND purpose NOT IN exclude_purposes`), then commit |
| `ResetValidatesLink` | `Password.Actions.reset` `Jwt.verify` + `ResetTokenValidation`, both before the transaction |
| `ResetUpdatesHash` → `ResetRevokesAll` → `ResetIssuesSession` → `ResetRevokesLink` → `ResetCommits` | `reset_password_with_token` transaction: hash, then the action's own `OnPasswordChange` (listed before `GenerateTokenChange`; the global one excludes this action) revoke-all, then `GenerateTokenChange` stores the new session, then `TokenResource.revoke(reset link)`, then commit. With `ResetRevokeBeforeIssue` false the model takes the old order: issue, then revoke-all |
| `Live(j)` | `Plug.Helpers.authenticate_resource_from_session` / `retrieve_from_bearer`: `Jwt.verify` (no `revocation` row), no `act` claim, and with `require_token_presence_for_authentication?`, `get_token(jti, purpose "user")` |

Facts read from the compiled app by `scripts/extract_facts.exs` into `CodeFacts.tla`: `ChangePasswordRevokes`, `ResetRevokes` (an `OnPasswordChange` watching `hashed_password` runs for the action: listed in the action, or global with a `where` that admits it; any `where` other than `negate(action_is(...))` fails extraction), `ResetRevokeBeforeIssue` (in the order Ash runs the reset's changes, action changes then admitted global ones, a log-out runs before `GenerateTokenChange` and none runs after it, whatever field it watches), `SignInRechecks` / `ExchangeRechecks` (the action's last preparation is `RecheckPasswordAfterSignIn` and there are no global preparations), `ExcludedPurposes`, `IncludeAllPurposes`/`IncludedPurposes`, `StoreAllTokens`, `RequireTokenPresence`, `ResetIssuesToken`, `SignInTokensEnabled`.

The model takes on trust one thing it cannot read from the compiled app: that the recheck's read is a locking `FOR SHARE` read. Without the wait, `NoStaleSession` fails: the change updates the hash, the sign-in checks the old password, revoke-all runs, the token is stored, the recheck reads the still-uncommitted old hash and passes, and the change commits. `test/tengu/accounts/sign_in_password_change_race_test.exs` shows the wait on the real database.

Rules:
- `StoredSessionsRevoked`, **must hold**: every session minted before the latest committed password change reached its revoke-all is dead.
- `NoStaleSession`, **the promise, must hold**: no live session rests on a password check older than the committed password.
- `ResetSessionUsable`, **must hold**: right after a reset commits, the session it handed back works.
- `ResetLinkSingleUse`, known finding: a reset link changes the password at most once.

Bounds: 2 concurrent sign-ins (each may take either flow), 2 concurrent resets sharing one link, 1 `change_password`, plus one session that existed beforehand. About 290k states, under 10 s.

## Known findings (current code violates these; the check expects it)

1. **`ResetLinkSingleUse`: two concurrent submits of one reset link both succeed.** Trace: r1 and r2 both pass `ResetTokenValidation` (it runs before the transaction), r1 commits (revoking the link), then r2 gets the `users` lock and commits as well, with no recheck. Submits made after the first commit are rejected. This is low severity: only holders of the link can do it. Replayed by `replay/password_change_replay_test.exs`.

Fixes need product changes, so the user must ask for them first. They are outside this skill. When one lands, the check exits 3. Promote the rule as described in the table above, and turn its replay into a regression test under `test/tengu/accounts/`.

### Fixed

- **`NoStaleSession`** (a sign-in that raced a password change outlived it). Fixed by `RecheckPasswordAfterSignIn` on `sign_in_with_password` and `sign_in_with_token`. Regression tests: `test/tengu/accounts/password_change_logout_test.exs` (the change commits between check and store) and `test/tengu/accounts/sign_in_password_change_race_test.exs` (the change is in flight; the sign-in waits on the row lock).
- **`ResetSessionUsable`** (the session a reset returned was already revoked). Fixed by running `OnPasswordChange` inside `reset_password_with_token` ahead of `GenerateTokenChange`, and excluding that action from the global one. Regression test: `test/tengu/accounts/password_change_logout_test.exs`.

## Real bug or model error?

When a rule breaks, replay the trace on the real code, one model action per code step. `replay/password_change_replay_test.exs` shows how. It pauses a request at Ash's own telemetry span `[:ash, :accounts, <kind>, :start]`, matched on `action`, which opens before the action's transaction. Run it with `mix test .claude/skills/verify-password-change-logout/replay/password_change_replay_test.exs`. If the code does not behave as the trace says, the model is wrong. Fix the model, not the rule. Never weaken a rule or drop an interleaving to make the check pass.

## Updating after an intended change

1. Re-read the changed code and every row of the table above that it touches. If a step's atomicity, order or filter changed, edit `model/PasswordChangeLogout.tla`. If a config fact the model needs is not extracted yet, add it to `scripts/extract_facts.exs`.
2. Run `check.sh --replay`. Results must match the findings list, or you must update the list with replayed evidence.
3. Prove the check can still fail: run `scripts/mutants.sh`. It applies each scratch break to `user.ex` (log-out excluding `user` tokens, no recheck on `sign_in_with_password`, the reset logging out after issuing its token, the global log-out also running on reset or watching `confirmed_at`, no global log-out at all), expects `check.sh` to exit 1 on the named invariant, and restores the file. Every line must read `CAUGHT`. A `STALE` line means the code moved and the mutant's edit needs updating; a `SURVIVED` line means the model no longer sees that break. When the change adds a way to break the promise, add a mutant for it.
4. Only then move the sync commit below to the new `git rev-parse HEAD`, and update `PINNED` in `check.sh` if deps moved.

## Coverage record

Sync commit: `f4837d7403baf07107f83c90d4076192552806bf`

- `lib/tengu/accounts/user.ex`: `authentication` (tokens, `log_out_everywhere`, `password`/`resettable`), actions `sign_in_with_password`, `sign_in_with_token`, `change_password`, `reset_password_with_token`, the global `changes` block
- `lib/tengu/accounts/user/preparations/recheck_password_after_sign_in.ex`: the whole module
- `lib/tengu/accounts/token.ex`: `store_token`, `revoke_token`, `revoke_all_stored_for_subject`, `revoked?`, `get_token`
- `lib/tengu_web/router.ex`: `load_from_session`, `load_from_bearer`
- `lib/tengu_web/controllers/auth_controller.ex`: `success/4`
- deps (ash_authentication 4.15.4, ash 3.42.1, ash_postgres 2.16.0, ash_authentication_phoenix 2.17.4):
  - `ash_authentication/lib/ash_authentication/add_ons/log_out_everywhere/{on_password_change,action,transformer}.ex`
  - `ash_authentication/lib/ash_authentication/token_resource/{revoke_all_stored_for_subject,store_token_change,is_revoked,get_token_preparation,actions}.ex`
  - `ash_authentication/lib/ash_authentication/jwt.ex` (`token_for_user`, `verify`) and `jwt/config.ex` (`validate_jti`)
  - `ash_authentication/lib/ash_authentication/plug/helpers.ex` (`authenticate_resource_from_session`, `retrieve_from_bearer`)
  - `ash_authentication/lib/ash_authentication/strategies/password/{sign_in_preparation,sign_in_with_token_preparation,reset_token_validation,actions}.ex` (`reset/3`)
  - `ash_authentication/lib/ash_authentication/generate_token_change.ex`
  - `ash/lib/ash/changeset/changeset.ex` (`run_action_changes`: action changes before global ones; after_action hooks run in that order)
  - `ash/lib/ash/actions/update/update.ex` (atomic upgrade of `reset_password_with_token` through `Update.Bulk`)

## Not covered

- API keys (`api_key` strategy, `valid_api_keys`): a password change does not revoke them, and the model does not include them. That is by design in AshAuthentication, but a user may expect otherwise.
- `remember_me` sign-in: tokens are revoked by revoke-all like any other. The `sign_in_with_remember_me` plug is not in the router, so the exchange path is not modeled. If you add it, model it like `sign_in_with_token` (verify, then issue). It has the same race and no single-use consume step.
- Magic link, OAuth and other strategies, multi-tenancy, token expiry, `expunge_expired`, sign-out, confirmation tokens, and LiveView sockets that are already connected. A LiveView that mounted before the change keeps its socket until it reconnects. The model only covers request-time authentication.
- Failures and rollbacks (no transaction aborts), and more than one user. Each bound is a bound. A pass covers this model at these sizes, not the whole system.
