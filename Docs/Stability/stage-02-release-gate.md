# iumrah Business — cumulative stabilization 01–02

Date: 2026-12-22. This package is a cumulative **client candidate**, not a claimed verified production release.

## Included
- Stage 01 startup/navigation fix for build 1045, cancellation, bounded network payloads, financial/data validation, patch preflight.
- Stage 02 validates the personal server-issued identity and returned email, rejects invalid server deadlines/IDs, limits leases by both wall clock and continuous clock, closes revoked sessions and retains no personal passwords or session tokens on disk.
- OTP registration is explicit; if a confirmation is interrupted there is no automatic resend. Server user ID, not a staff identity or personal display ID, scopes organization access.
- Company creation retains one exact unresolved request UUID/name/slug per server UID in a device-only, non-synchronizing Keychain journal. Writes are refused if the command cannot be retained; no automatic replay. Completion requires an owner organization in the refreshed server list matching the receipt ID and requested slug. A subsequent optional team/draft fetch cannot invalidate a confirmed receipt. Explicit discard requires a loaded directory; unknown outcomes remain unresolved.
- OSLog records only fixed auth lifecycle event names, without credentials, PII, tenant identifiers or payloads.
- Debug-only dependency injection into the actual identity store supports deterministic hosted XCTest without real accounts; it is not reachable through the UI or included in Release. The Release UI suite launches the actual app 20 times and tests background/foreground and rotation. Debug hosted tests check login, invalid account/denial/expiry, duplicate submission and cancellation, OTP registration, foreground expiry, and journal isolation.
- The separate XcodeGen QA schemes and standalone script do not change the existing Intel/Apple Silicon YAML, their runner labels, signing, secrets, archive scheme, build numbering or upload.

## Checks performed in the current Linux workspace
- 216 architecture checks: 198 passed, 18 skipped (existing retired/unsupported checks).
- Design baseline: 273 original protected files unchanged; three existing explicit deltas retained.
- Foundation source-only check, shell syntax, changed Swift syntax trees, YAML structure, cumulative archive integrity and known preimages.
- Native Swift type checking, Xcode build, simulator XCTest and device TestFlight were **not** run here: Xcode/macOS/Simulator are not available.

## Required Apple acceptance
On a Mac with the matching Xcode SDK, XcodeGen and iOS simulators:
```bash
xcrun simctl list devices available
bash scripts/verify_business_stability_apple.sh IPHONE_SIMULATOR_UDID IPAD_SIMULATOR_UDID
```
The script persists source hashes, Xcode version, logs and xcresult bundles in a temporary results folder; the build copy is removed. Its symbol file is from the simulator build, NOT the distribution build 1045 dSYM. Record the actual TestFlight binary UUID and retain the matching distribution dSYM separately. The script does not publish, sign or run GitHub Actions. Test minimum supported iOS separately, as well as the OS of the 1045 incident, physical iPhone and iPad and the update from the previous version. Check slow/offline networking, background recovery, keyboard, orientation, and no global admin autofill in a clean installation. No crash-free guarantee outside the tested matrix.

## Production auth gate — NOT accepted
Read-only inspection of deployed Cloudflare worker `iumrah-backend` returned client login route text but no literal `/api/business/v1` prefix or fixture flag in its returned script content. This is consistent with the previous deployment audit but is not a live registration test. The checked-in backend contract is local-fixture-only (`production_accepted=false`), and the six agency feature flags remain false. No blind activation, staff fallback, invented refresh/password-reset endpoint, or mocked production authentication is shipped. The installed app will show the safe service-unavailable entry until the backend is independently accepted and authorized configuration is updated. Process death requires a new login; session privileges are never extended locally.

Required server acceptance before opening production:
1. Deploy the actual Rust personal identity + organization routes with persistent storage and real verified email delivery, abuse controls and primary-device recovery (not fixture mode).
2. Test independent user registration, wrong/expired passwords and OTP, logout/revocation, network failures, replay of the same creation UUID and server-side tenant isolation with at least two real test accounts. Verify owner/admin/operator/viewer permission boundaries and unverified company restrictions.
3. Confirm a supported recovery contract and client/server session renewal policy separately; do not persist passwords or invent endpoints.
4. Only then enable the agreed feature flags in a reviewed release and rerun the physical-device matrix. Do not turn on additional commercial/sandbox features automatically.

## Applying the ZIP
Use the existing ZIP unpacker for the cumulative package (both stages). Before applying to a checkout containing the known baseline, use the read-only verifier from the archive:
```bash
python3 scripts/verify_stability_patch.py iumrah-business-stability-01-02-cumulative.zip --root /path/to/checkout
```
If the verifier reports an unknown edited preimage, reconcile before applying. No workflow or signing files are contained in the ZIP.
