# Tengu verification map

The maintained list of user-facing behavior to verify in Tengu. Read this index, then use the matching feature file as the recipe. Commands assume `S=.claude/skills/verify-tengu` and a launched run in `$RUN_ID`.

## Baseline preconditions

- A run launched with `$S/bin/launch`, so it has its own database `tengu_verify_$RUN_ID` and port. No seed data exists.
- `$S/bin/doctor $RUN_ID` passes.
- Never drive `tengu_dev` or a server this run didn't start.

## Driving conventions

- Journeys create their own users through `/register` with unique emails `verify+<run>-<tag>-<ms>@example.com`, so no reset between journeys is needed.
- Scope auth inputs to their form id. Every auth page renders all three password forms.
- Wait for `.phx-connected` (`goLive`) before typing into a LiveView form.
- Take email links from `/dev/mailbox/json`, using only their path. The link host is `localhost:<port>`.

## Proof and skip reporting

- Each step writes a screenshot and an ARIA snapshot to `tmp/verify-tengu/$RUN_ID/evidence/<journey>/`.
- Mutations are confirmed in the database with `$S/bin/db` or by reading `server.log`, not only from a flash message.
- Report an unreachable path with the command tried and the unmet precondition. Don't call a feature verified through a different entry point.

## Feature entry contract

Each feature file has an H1, one paragraph, then exactly these H2s: `Sub-features`, `How to get to it (user POV)`, `Driving it with verify-tengu`, `Gotchas`.

## Features

- [Register](./register.md): password registration, confirmation email, duplicate email.
- [Sign in and sign out](./sign-in.md): password sign-in, wrong password, sign-out confirmation.
- [Reset password](./reset-password.md): request a reset, the reset link, the new password, revoking other sessions, single-use link.
- [GraphQL API](./graphql.md): `/gql` queries, errors, and the playground.
