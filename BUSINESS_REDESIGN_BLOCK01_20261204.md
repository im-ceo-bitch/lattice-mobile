# iUmrah Business 2.0 — Block 01 · 2026-12-04

Base: exact user-uploaded `lattice-mobile-main.zip` (December 3 source snapshot). Overlay ZIP for existing `.github/workflows/apply-zip.yml` (`iumrah-business-*.zip`). No production deployment was performed.

## Scope
- Five native tabs: Overview, Trips, Messages, Catalogs, Account; iPad/Mac sidebar and notifications route to Catalogs. Original iUmrah logo and app icon restored. Display name changed to Business (Block 01 revision 2). Existing `com.iumrah.root` bundle identity and signing retained. Kelvin application code replaced with empty compatibility files because the overlay installer does not delete files. Obsolete brand artwork neutralized; no Kelvin execution remains in Sources. Shared server endpoints and history are untouched.
- Shared opaque Capsule CTA (54 pt minimum), light canvas, independent cards, existing native glass components preserved. New layout in all five main tabs. Trips retain requests/offers/booking filters, operations queue, drafts, manual builder, notifications. Messages retain application and Telegram care chat, search, pin/archive, unread counters. Catalogs retain actual flights/hotels/ziyarats/eSIM, add guide-filtered team editor and a read-only existing transfer fleet with link to builder (no invented transfer CRUD). Account retains administration and security.
- Ignav usage moved to API section; monitor and history display Ignav only, while unified iUmrah API continues to deliver the existing flight catalog. No exact standalone Knav integration found in the supplied source. Other existing service endpoints (hotel Nuitee, eSIM etc.) are preserved. Legacy offline monitor providers hidden in app only; server cron, schedules, historical data and external Kelvin backend not changed.
- Secondary pages: shared CTA style propagates, targeted changes to flight/hotel catalogs and selected primary buttons. Full secondary-screen redesign remains Block 02.

## Validation
- Swift syntax parse: 110 source files, passed (Linux Swift compiler; not a SwiftUI typecheck or Xcode build).
- New source architecture contracts: 6/6 passed.
- Existing Swift Foundation draft tests: all six reported groups passed (draft behavior, configurator, price preview, flexible prices, bridge, component price).
- Ignav-only presentation policy: 10 cases passed.
- All architecture discovery: 50 tests, 28 passed, 4 failed, 18 skipped. The four failures also occurred in the original archive: chat default assertion, legacy header assertion, old rail price-preview assertion, old concierge contract assertion. Old Kelvin-only tests explicitly retired because functionality is intentionally removed. Baseline architecture discovery: 44 tests, 6 failures, 1 error. Chat cache harness cannot compile under this environment because it imports Apple CryptoKit/SwiftUI. Xcode/SwiftUI full build, simulator and physical device validation are not available here.
- No changes to Backend, ClientConfigurator, Signing, existing workflows, booking models, or other API client files; verified byte-for-byte against uploaded archive. No database migrations, no live API calls and no production deployment.

## Install and acceptance
Upload ONLY the delivered `iumrah-business-redesign-block01-v2-20261204.zip` to repository root as a new commit, or apply to a clean local copy of the exact base. The existing overlay workflow recognizes the name. Before production/TestFlight distribution, run the existing Xcode compile/archive workflow and visually check iPhone 11 / 13 mini, iPad and Mac Catalyst. Do not treat this archive as a fully accepted release until that check. Verify login/lock, every tab, booking creation and details, pricing, payment, chat, push deep links, all catalogs, and Ignav usage. No need to change signing identifiers.
