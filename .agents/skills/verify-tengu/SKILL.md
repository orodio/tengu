---
name: verify-tengu
description: Drive the Tengu Phoenix app (browser auth UI, email flows, GraphQL) the way a user does and capture proof. Use to prove a change to sign-in, registration, password reset, email confirmation, sessions/tokens, the GraphQL endpoint, or any page or LiveView works in the real running app, not just in tests.
---

# Verify Tengu

Tengu is a Phoenix 1.8 + Ash 3 app. What a user touches today:

- **Browser UI** (primary): AshAuthentication.Phoenix LiveViews at `/sign-in`, `/register`, `/reset`, `/password-reset/:token`, `/confirm_new_user/:token`, `/sign-out`, plus the static home page `/`.
- **Email**: confirmation and reset mails go to the Swoosh local adapter and appear at `/dev/mailbox` (JSON at `/dev/mailbox/json`). This is per server instance and in memory.
- **GraphQL**: `POST /gql`, GraphiQL at `/gql/playground`.
- Not covered yet: `/rpc/run` and `/rpc/validate` (ash_typescript, no actions exposed), `/ash-typescript` SPA page, and `/oban` and `/dev/dashboard`, which are dev-only.

Every run gets its **own Postgres database** (`tengu_verify_<run_id>`, selected by `TENGU_DEV_DB` in `config/dev.exs`), its **own free port**, and its own LiveDebugger port (`TENGU_LIVE_DEBUGGER_PORT`; the default 4007 would collide with any other dev server). Runs never touch `tengu_dev` or a dev server on :4000, and two runs can go side by side. The Postgres server is the user's existing container on `127.0.0.1:5432`. Never stop or recreate it.

All commands run from the repo root. `S=.claude/skills/verify-tengu`.

## Launch

```bash
RUN_ID=$($S/bin/launch)            # or: $S/bin/launch myrun   (id must match [a-z0-9_]+)
```

What it does: picks a free port, runs `mix ash.setup` against a fresh `tengu_verify_$RUN_ID` (creates the DB and runs migrations; there's no seed data, and journeys create their own users through the UI), and starts `mix phx.server` in its own process group (`setsid`). It's ready when `/sign-in` renders the `#user-password-sign-in-with-password` form **and** `/assets/app.js` is served, because the LiveView forms are inert without JS. Allow about 30 s on a warm build and up to 3 minutes cold. It writes `tmp/verify-tengu/$RUN_ID/env` (`BASE_URL`, `PORT`, `LD_PORT`, `TENGU_DEV_DB`, `SERVER_PID`, `GIT_REV`) plus `setup.log` and `server.log`.

If launch fails: read `tmp/verify-tengu/$RUN_ID/setup.log` (DB or migrations) or `server.log` (compile or boot), then run `$S/bin/cleanup $RUN_ID` before retrying.

## Doctor

```bash
$S/bin/doctor $RUN_ID              # no arg = newest run
```

Read-only. Checks that the server pid is alive, that the port is owned by *our* process group, that the server's environment has *our* `TENGU_DEV_DB`, that the instance is usable by the same test launch waits on (the sign-in form renders and `/assets/app.js` is served), and that the launch revision matches HEAD. It warns on `[error]` lines in `server.log`. Exits non-zero on any FAIL. `bin/drive` runs it first and refuses to drive an instance that fails it. Run it yourself whenever anything looks off.

## Drive

```bash
$S/bin/drive <journey> $RUN_ID     # journeys: register, sign-in, reset-password, graphql
$S/bin/db "select email::text, confirmed_at from users" $RUN_ID   # read-only SQL, JSON rows
```

Journeys are Playwright scripts (`harness/journeys/<name>.mjs`, `playwright-core` pinned in `harness/package.json`, installed on first drive) running headless system Chrome (`/usr/bin/google-chrome`, override with `CHROME_PATH`; `HEADED=1` to watch). Shared helpers are in `harness/lib.mjs`: `goLive` waits for `.phx-connected`, plus `registerUser`, `signIn`, `signOut`, `signedIn`, `mailLink` (reads `/dev/mailbox/json`), `db`, `proof`, and `mustHold` (stops the journey) and `softCheck` (records a failure and goes on). Each journey prints `ok`/`FAIL` per assertion and ends in `PASS` or `FAIL` with a non-zero exit.

To verify something new, write a new journey next to the others from the same helpers, and add a feature file (see below). Stable handles to use:

- Forms by id: `#user-password-sign-in-with-password`, `#user-password-register-with-password`, `#user-password-request-password-reset-token`. All three are in the DOM on every auth page, so scope inputs to the form.
- Inputs by accessible name: `Email`, `Password` (use `exact: true` on register, which also has `Password Confirmation`). Buttons: `Sign in`, `Register`, `Sign out`, and `/reset/i`, `/confirm/i`.
- Signed-in test: visit `/sign-in`. A signed-in session is redirected to `/` (`live_no_user`). The home page itself shows no user.
- Flash text: `You are now signed in`, `You are now signed out`, `Your email address has now been confirmed`, `Your password has successfully been reset`, `Incorrect email or password`.

The feature map in `features/README.md` lists what to cover and how. A change that touches a mapped feature is proven only when every entry point the map lists for it was driven.

## Evidence

Everything goes under `tmp/verify-tengu/$RUN_ID/` (gitignored), and cleanup keeps it:

- `evidence/<journey>/NN-<step>.png` + `.aria.txt`: screenshot and ARIA snapshot (with URL) for each step, including a `failure` step when a journey breaks.
- `evidence/<journey>/mail-*.json`: the exact email a flow consumed.
- `evidence/graphql/*.json`: request results.
- `server.log`: every request and SQL statement, the best place to prove side effects and to explain failures.

Proof standards: drive the real user path (forms, links from emails). Never call Ash actions, insert rows, or mint tokens to stand in for a step. Capture the action and the resulting state. Check side effects with `bin/db` (rows, `confirmed_at`, `tokens.purpose`) as well as what the page shows. Don't weaken an assertion to make a journey pass. A real failure is a finding: report it with the evidence path.

## Cleanup

```bash
$S/bin/cleanup $RUN_ID
```

Sends TERM, then KILL, to the run's process group (only what launch started; never kills by name), drops `tengu_verify_$RUN_ID` (refuses any other name), and writes `tmp/verify-tengu/$RUN_ID/cleaned`. Evidence and logs stay. Run it after every run, failed ones included. To find leftover runs: `ls tmp/verify-tengu/*/env` without a matching `cleaned` file.

## Known findings

- **`GET /magic_link/:token` → 500.** The router mounts `magic_sign_in_route(... :magic_link ...)`, but `Tengu.Accounts.User` has no magic_link strategy (`RuntimeError No strategy named :magic_link`). No page links to it.

Keep this map honest as the app changes: `/pstack:maintain-verification-skill`.
