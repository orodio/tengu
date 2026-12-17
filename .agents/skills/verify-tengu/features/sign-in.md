# Sign in and sign out

A registered user signs in with email and password, is refused with a wrong password, and signs out through the confirmation page.

## Sub-features

- `signin-password` signs in with the right password.
- `signin-wrong-password` refuses a wrong password and leaves the user signed out.
- `signout` signs out after the user confirms on `/sign-out`.

## How to get to it (user POV)

- Open `/sign-in` and use the email and password form.
- Open `/sign-out` and press `Sign out`. (`DELETE /sign-out` is the form's target. Users never call it directly.)

## Driving it with verify-tengu

Preconditions:

- Doctor passes. A user exists (the journey registers one through `/register`).

- **Sign out.** Open `/sign-out`. The page shows the heading `Sign out` and the question "Are you sure you want to sign out?". Press `Sign out`. You land on `/` with the flash `You are now signed out`, and `/sign-in` now renders instead of redirecting.
- **Wrong password.** In `#user-password-sign-in-with-password`, fill `Email` and a wrong `Password`, then press `Sign in`. You stay on `/sign-in` and remain signed out.
- **Right password.** Same form, correct password. You land on `/` with the flash `You are now signed in`, and `/sign-in` redirects to `/`.
- **Run it.** `$S/bin/drive sign-in $RUN_ID`

## Gotchas

- `GET /sign-out` doesn't sign out by itself. It's a LiveView confirm page.
- The home page shows no signed-in state. Use the `/sign-in` redirect as the signed-in signal.
- The sign-in LiveView checks the password first and then redirects through `/auth/user/password/sign_in_with_token`. Wait for the URL to become `/`.
