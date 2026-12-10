# Business — Trip Details 2.0 (2026-12-10)

Base: `lattice-mobile-main 2.zip` plus `iumrah-business-90129-hotfix-cumulative-20261207.zip`.

## Deployment
1. For the currently updated Business repository, upload only `iumrah-business-trip-details-20261210.zip` to the root of main; wait for Apply ZIP to finish. The cumulative archive is an alternative for the older base, not an additional install. It can overwrite newer independent changes, so use the small patch if already updated.
2. Run the existing **Deploy iumrah backend** workflow on main, wait for successful publication. This is required: `GET /api/admin/offers/:id` now returns additive staff-only `tripDetails`. No destructive migration, new secrets or separate worker required.
3. Run the existing iOS TestFlight workflow on main with upload enabled; do not replace its YAML, Bundle ID, signing or version numbering.
4. Open Trips > Offers > a saved package. The Trip workspace shows full component cards inline, not links. Verify the current package and a newly saved package; Client, Finance and History remain available. Old app works with extra response key; new app reports missing details if server is not upgraded.

## Data behavior and safety
- Old packages: render stored selectionDetails, room IDs, dates, guest counts, public component prices; missing numbers, classes, room names or identity are not reconstructed. No live inventory substitution. Round-trip price shown once, not split artificially.
- New/revised guest packages: persist bounded display metadata from the existing trace inside private cost_json (selected segments, hotel room name and room meals where provided); verified quote/pricing, public snapshot and ownership checks unchanged. Display metadata is not supplier verification. No guest PII collected. Existing linked booking profile can be displayed using the authorized booking endpoint. Staff-entered contacts are labeled draft data.
- Existing guest-package update/accept restrictions remain: no in-place edits or forced conversion without verified requote. No new client account linking, historical identity recovery, or full unification of existing concierge and booking screens in this patch. No new customer-side app bundle needed for fields already sent; future richer metadata requires client payload support.
- No modifications to Ignav, navigation root, TestFlight, other business logic or DB schema.

## Validation
- Swift parse: 236 source files, success; model typecheck: success.
- Node tests: business-trip-details, core-runtime, trip-summary-v2, business-configurator-v2 (27/27 pass). Endpoint staff authorization and public isolation covered.
- No Xcode build/device test or production deployment in this environment.
