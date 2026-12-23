# iumrah Business — personal account independent of company access

2026-12-23. This supersedes the signed-out entry restriction in the historical Stage 02 release gate; it does NOT supersede the company release gate.

## Root cause and change

Previously the iOS entry and transport checked `agency_access_enabled` for every identity request; the identity store required `/api/business/v1/access` immediately after email/password login or OTP registration. This blocked all independent personal accounts even though production already implements personal account routes.

Read-only inspection of the deployed Cloudflare Worker `iumrah-backend` confirmed:
- POST `/api/package/client/account/register/email/start`: email, locale; sends a verification challenge with a 10-minute lifetime through the configured email provider (Resend).
- POST `/api/package/client/account/register/email/confirm`: challengeID, code, firstName, lastName, password, device; establishes a persistent server identity and returns an account and session. Separate login is available via POST `/api/package/client/account/login` with identifier, password, device; logout via POST `/api/package/client/account/logout`. Response success status is 200.
- Server settings include an email-sender binding and the Resend secret binding. This verifies configuration exists, not actual email delivery. No real code was sent; no live account was created.
- No published company API prefix `/api/business/v1` was found. The available Rust backend snapshot has local-fixture-only company routes. Do not enable fixture mode or overwrite the deployed Worker.

Updated application:
1. Start with a blank email/password login and personal registration link; no staff identity, company requirement, or prefilled address.
2. Registration requests and verifies a real server email code, enters name and password, and accepts only a matching, time-valid server response. Sign-in and registration use the existing trusted production origin.
3. The independent personal session opens the choice “Создать компанию” / “Подключиться к компании”. It holds no tenant permission; it is never passed to global staff APIs.
4. After and only after a choice, a supported production company API can authorize a company-scoped lease. The selected action expands the relevant real company form. With company routes unavailable, the action displays an explicit service message without discarding the personal account or pretending to create/join a company. Real creation and joining require a separately published, reviewed tenant API.
5. Removed the top-left logo from the public entry; retained the existing centered orbit and its internal brand, increasing the diameter exactly 20% (154 to 184.8 points). No new design system or unrelated UI changes.

Personal credentials are kept in process memory only, as in Stage 02. Relaunch requires sign-in again; company expiry does not expire the independent personal account. Existing fail-closed tenant, verification, and commercial feature flags and all staff access restrictions remain unchanged. No signing, asset, bundle ID, build or workflow changes.

## Verification
Offline architecture regressions cover separate gates, role sequencing, visual change, and unchanged tenant constraints. Native QA covers personal registration despite unavailable company access, denied access preserving a personal login, separate expiration, scoped company identity, cancellation and UI form presence. Apple tests must run on an actual matching Xcode SDK; this Linux workspace cannot run SwiftUI or TestFlight. This is a client candidate, not an end-to-end production acceptance.

The cumulative ZIP contains previous Stage 01 and 02 fixes plus Stage 03. Use the existing unpacker. No YAML workflow is included.
