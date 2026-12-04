# Business 2.0 — Block 02 (Configurator and secondary UI)

Cumulative update over the supplied lattice-mobile-main.zip plus Block 01 v2. Apply with the existing iumrah-business ZIP workflow. The app display name is Business; the original bundle ID and signing configuration remain unchanged.

## Implemented
- Business-only configurator entry: original logo, close control, no overlapping search card, existing guided flight and published flight navigation, manual editor entry, native glass search control.
- Manual editor: operational stage titles, progress and stage menu, independent package components, separate hotel-selection sheet and price-detail sheet, existing draft saving and offer/booking validation.
- Official flow review: no duplicate promotional hero photo, price chart, repeated total or marketing carousel in Business context; retains availability, price changes, components, conditions, and the existing staff review bridge. Internal price editing moves into a separate sheet; verification and local snapshots remain mandatory.
- Booking detail/itinerary: remove two outer containers around cards and give workspace controls native glass. Existing transition and payment mechanisms remain in place.
- Opaque capsule treatment for primary action surfaces in payment, checkout, flight curation, hotel monitoring, pricing and notification screens. Hotel detail page spacing adjusted. Existing chat composer and catalog components are preserved rather than rewritten.

## Verification and limits
- 230 Swift sources parsed by swiftc -frontend -parse (syntax only; not an Xcode build).
- Existing draft behavioral checks passed (six named groups). Six new source-contract tests passed.
- Full architecture suite: 56 total, 34 passed, 18 skipped (legacy Kelvin), 4 failures reproduced on Block 01 v2. No new failing test names. The failing legacy contracts concern chat default filtering, existing navigation surfaces, preview source pattern, and concierge source pattern.
- No backend, database migration, booking model, or pricing formula changes in Block 02. Networking source files are unchanged relative to Block 01 v2. The offline-monitor server processes remain unmodified; Block 01 only filtered their UI. Ignav remains intact.
- iOS Simulator and physical device/Xcode build not available here. Native glass appearance, navigation behavior, and live API outcomes still require device QA. This is a partial Block 02 implementation, not a certified complete redesign of every secondary screen. Transfer and extra services remain grouped in the existing data model; the two flows retain their separate engines and existing stage boundaries. API limits (Haramain, traveler/room counts) unchanged.
