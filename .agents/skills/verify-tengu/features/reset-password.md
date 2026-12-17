# Reset password

A user who forgot their password requests a reset email, sets a new password from its link, and then signs in with the new password. Every other session they had is logged out, and the link can't be reused.

## Sub-features

- `reset-request` sends "Reset your password" for a registered email.
- `reset-apply` sets the new password from `/password-reset/<token>` and signs the user in.
- `reset-old-password` makes the old password stop working and the new one work.
- `reset-logout-everywhere` revokes sessions that were signed in before the reset (`log_out_everywhere apply_on_password_change? true`).
- `reset-single-use` makes a second use of the same link fail.

## How to get to it (user POV)

- From `/sign-in`, choose `Forgot your password?` (`/reset`), enter the email, and submit.
- Open the link in the "Reset your password" email, enter the new password twice, and submit.

## Driving it with verify-tengu

Preconditions:

- Doctor passes. A user exists and a second browser context is signed in as that user (the journey sets both up).

- **Request.** In `#user-password-request-password-reset-token`, fill `Email` and press the reset button. A "Reset your password" mail to the address appears in `/dev/mailbox/json`.
- **Apply.** Open the mail link path, fill `Password` (exact) and `Password Confirmation`, and press the reset button. You land on `/` with the flash `Your password has successfully been reset`, and you are signed in.
- **Old and new password.** Signing in with the old password stays on `/sign-in`. The new password lands on `/`.
- **Other session.** In the second browser, `/sign-in` renders (signed out).
- **Single use.** Submitting the same link again doesn't sign in.
- **Run it.** `$S/bin/drive reset-password $RUN_ID`

## Gotchas

- `reset-apply` and `reset-logout-everywhere` are one transaction: `server.log` shows the `UPDATE "tokens" ... 'revocation'` for the subject *before* the INSERT of the new session token. If that order flips, the reset hands back a revoked session and `reset signs the user in` fails.
- A successful reset also sets `confirmed_at` (`auto_confirm_actions`).
- Requesting a reset for an unknown email looks the same to the user (no enumeration). Don't assert on an error.
