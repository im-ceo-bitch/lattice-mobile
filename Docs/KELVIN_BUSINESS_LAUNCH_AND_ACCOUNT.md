# iUmrah Business — Native Launch & Kelvin Account

Apply this `iumrah-business-*.zip` at the lattice-mobile repository root using the existing apply-zip workflow. The update changes neither signing, project.yml, CRM backend, booking operations, client configurator code, nor business authentication. Existing Bundle ID com.iumrah.root and current app display name are preserved.

## Experience
- Native iUmrah splash: six transparent layers of the exact original 1568 × 425 logo asset, split into four symbol rings, wordmark and BUSINESS. Composite is pixel-identical to the original; tint is adaptive, reduced motion is supported. Animation lasts at least 1.28 seconds for normal motion and waits for the authentication check to complete. No video or WebView.
- Overview is the default tab (including after sign-out). Primary navigation: Overview / Trips / Messages / Kelvin / Account. Kelvin is restricted to superadmin; other users see the other four tabs. The system tab bar stays visible in messages and Kelvin text chat, and hides for Kelvin's full-screen voice mode.
- The original overview, recent bookings, security and push tools, unread counts and manual drafts remain. The existing native client configurator is reached from Create trip (also via Trips +). It opens in a native modal without replacing Overview, and request consumption prevents replay on desktop navigation.
- Business briefing uses actual loaded count data (requests, pending payment, active trips, unread chats). Missing data is displayed as a dash or no data. Stale values after a failed refresh are explicitly labeled. It is a current snapshot, not a since-last-visit report or generated analysis. Selecting Discuss with Kelvin appends the snapshot to the existing chat draft; it never sends automatically. Existing business transport and history are preserved.
- Native Forma uses the personal app's original geometry and idle motion. Voice mode retains the existing voice engine.

## Kelvin Account
Deploy the separate Kelvin update and its existing backend workflow before linking. In the personal app, You > iUmrah Business > Create connection code. Paste the single-use code into Business > Account > Kelvin Account (also accessible via the Kelvin drawer). Access is restricted to the unlocked business owner. Business session tokens are stored in device-only Keychain per business login. The status must be verified against the server, not inferred from the existing Mac connection. The personal token is never shared. Disconnect revokes only the business session; revocation of the parent session also invalidates the business session.

Important: this version links account identity, not unified chat history, runtime authorization, or business data access from personal Kelvin. The existing Business Bridge remains necessary for real chat/voice requests. The API has no implemented unified runtime or cross-client chat synchronization endpoints. No private memory or client data is automatically copied to Kelvin Account.

## Validation
- Swift syntax parsing: changed files passed.
- Architecture suite: 37 passed of 44. The same six failures and one error were reproduced on the unmodified original archive (historical source-contract assertions in unrelated CRM, Telegram and Kelvin paths). Five expectations for the intentionally changed navigation/overview were updated; four new launch/account/navigation checks were added and passed.
- Logo pixel reconstruction checked against source, all six layers use original canvas.
- Apple SDK/Xcode and actual devices unavailable: device builds, visual acceptance and production deployment/linking have not been performed. Check cold launch light/dark/reduced-motion, sign-in lock, notifications routing, tab switching inside conversations, keyboard/composer, configurator presentation/dismissal, account pairing/revoke and expired codes.


### Business app icon restoration
Original 1024px iUmrah icon recovered from bundled esim-store-006 archive, byte-for-byte. Restored legacy iOS sizes; macOS sizes resampled from original. Existing catalog filenames KelvinIconLight/Dark retained for compatibility, both now contain the original Business icon. Same white-background original in both appearances.
