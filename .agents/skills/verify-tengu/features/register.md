# Register

A visitor creates an account with email and password, is signed in right away, receives a confirmation email, and confirms the address from the link.

## Sub-features

- `register-password` creates a user from the register form and signs the browser in.
- `register-confirm-email` sends "Confirm your email address". Its link confirms the account.
- `register-duplicate` rejects an email that is already registered.

## How to get to it (user POV)

- Open `/register`, or open `/sign-in` and choose `Need an account?`.
- Choose the link in the "Confirm your email address" email (`/confirm_new_user/<token>`), then press the confirm button.

## Driving it with verify-tengu

Preconditions:

- Doctor passes. The email used is not registered yet (journeys generate a fresh one).

- **Fill and submit.** In `#user-password-register-with-password`, fill `Email`, `Password` (exact), `Password Confirmation`, then press `Register`. The browser lands on `/` with the flash `You are now signed in`.
- **Session.** Visit `/sign-in`. You are redirected to `/`.
- **Stored.** `$S/bin/db "select confirmed_at from users where email='<addr>'"` returns one row with `confirmed_at` null.
- **Confirm.** Open the path of the link from the newest "Confirm your email address" mail to `<addr>` in `/dev/mailbox/json` and press the confirm button. You land on `/` with the flash `Your email address has now been confirmed`, and `confirmed_at` is now set.
- **Duplicate.** In a fresh browser context, register the same email. The page stays on `/register`, and the users count for that email stays 1.
- **Run it.** `$S/bin/drive register $RUN_ID`

## Gotchas

- Registration signs the user in before confirmation (`require_interaction? true` only gates the confirm link).
- The duplicate case shows a form error, not a flash. Assert on the URL and the database, not on wording.
- The mailbox is in memory per server. A relaunch empties it.
