# Open sign-up for the TestFlight beta (2026-12-10)

**Status: proposed, the owner confirms in review.**

## Context

A beta tester needed two invitations: Apple's TestFlight invitation and a Hasala invite
code. While the app ships only through TestFlight, the TestFlight invitation already decides
who can install Hasala, so the code adds a step and nothing else. But `api.hasala.app` is
public, and the Google OAuth consent is not verified (100 users at most), so sign-up must not
become unlimited. The App Store release will need the invite gate again.

## Decision

`hasalad` has one sign-up setting, `HASALA_SIGNUP` (Nix `services.hasala.signup`):

- `invite`, the default: each new account needs an invite code, as before.
- `open`: a new account needs no invite code. The email code, the passkey or password, the
  recovery phrase and the step-ups do not change. A code that is sent is still checked and
  redeemed, so a review invite still makes a review account and an emailed invite link still
  proves the address. An invalid code is refused, as in `invite` mode.

In `open` mode a sign-up with no code stops at `HASALA_SIGNUP_MAX_ACCOUNTS` accounts
(Nix `services.hasala.signupMaxAccounts`, default 100). The server counts all accounts. It
checks the count when the sign-up begins, so no email code is sent, and again in the
transaction that creates the account, under a transaction lock, so two sign-ups at once
cannot both pass the limit. The refusal is HTTP 403 `signup_full`, and the app shows a plain
message. A sign-up with an invite code is not stopped by the limit: the operator chose it.

`GET /api/v1/meta` reports the mode as `"signup"`. The app reads it when the person taps
**Get started**. In `open` mode it goes to name and email and offers **I have an invite code**.
In `invite` mode, or when it cannot read the mode, it shows the invite flow.

The invite feature stays whole: mint, list, revoke, `--review`, `--email`, the waitlist, the
console and the audit rows. A sign-up without a code stores no invite hash
(`signup_ceremonies.invite_code_hash` is nullable, an additive migration).

## To turn the gate on again

Set `services.hasala.signup = "invite"` on the host and deploy. The app follows `/meta`.
