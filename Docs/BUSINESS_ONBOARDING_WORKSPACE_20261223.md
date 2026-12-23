# iUmrah Business — Architecture & Company Branding, 23.12.2026

Base: lattice-mobile-main 5(3).zip, commit 17657bde77e1582f6ec5edb86689d9bbf8b07537.
Backend: kepler-backend-main 6.zip, commit af0a7fc668f1cad220b21d88a8236804a0587801.
This cumulative update supersedes the earlier three-step prototype. Apply only the new ZIP pair to these base revisions.

## Application architecture
- Personal Business identity stays separate from staff/client. After authorization, existing one company opens directly; zero companies exposes create or join by invitation code. Existing multi-company legacy records are not deleted.
- Eight ordered onboarding steps: introduction, company name, country/city/currency, shared subdomain label (both .iumrah.uz and .iumrah.app), company logo, accent (preset/native arbitrary picker/HEX), business contacts, review. A confirmed create receipt leads to explicit workspace entry. Logo and accent are not just local preferences: they persist on the tenant backend. A protected account-scoped journal preserves one unresolved exact command across process eviction; old small Keychain commands are still readable.
- Native SwiftUI TabView: Главная / Пакеты / Брони / Клиенты / Ещё. Dashboard uses genuine active products and departure counts, upcoming dates and incomplete-plan count. Packages opens existing tenant product/group/archive; create action opens a real product editor. Commercial pages stay gated. More contains company, branding, verification status/profile, team, catalog navigation, finance/notification status and session security.
- Owner-only versioned branding/profile mutations; team creation uses random single-use 24-hour codes with roles. Members read the company logo/accent, but not owner contact fields. Brand editing detects stale versions and will not silently overwrite.
- Original BusinessDesign geometry, typography, neutral surfaces and button styles preserved. Company HEX is scoped to the active tenant. Primary capsule fill uses exact color with contrast-aware text and spinner; selected controls/native tint and progress indicators use accessible hue. No change to staff/client app design.
- Loading: CTA spinner inside the existing capsule, placeholder initial rows, native pull-to-refresh for workspace, planning and operational list pages. Refresh retains previously confirmed overview data during transient failures. No fictitious metrics.

## Explicit boundaries
- Reservation of both address aliases is in Business database only, by a unique shared label; no DNS, TLS, host routing, website publication, or client mobile changes. Automatic publication remains the future approved product behavior.
- Verification status is read from real backend; the documents/submission and moderator workflow is NOT implemented/connected. No self-issued verified badge.
- Commercial release flags remain false. Existing sales/CRM/operations/finance/notification functions are not enabled by this update. The individual/package product editor is real planning storage, not a live booking or pricing engine. Staff-only configurator is not exposed.
- No YAML, GitHub workflow, config, schema or migration changes. Existing business10 schema must already be installed. Workspace data is persisted in existing versioned kb_draft JSON.
- Logo stored as bounded PNG (up to 256 px, may downsample further, up to 33 KB) to preserve transparency; original full-resolution image is not retained.
- No live deployment, iOS runtime rendering, Swift/Xcode or Rust compilation was performed in the available Linux environment.

## QA and installation
1. Upload only the new backend ZIP to backend repo root; use current apply/deploy YAML unchanged. Wait for the existing CI Rust/WASM compile, unit/HTTP smoke and successful deployment. The HTTP smoke was extended to test branding, codes and both addresses, but was not executed here.
2. Upload only the new Business ZIP to lattice-mobile root; use existing apply-ZIP and TestFlight workflow unchanged.
3. QA on iPhone 11/13 mini/17 and Catalyst: fresh account, eight steps, unavailable label, dropped network after create, one-company guard, code accept/retry/revoke, theme after logout and re-login, second device, white/dark contrast, large Dynamic Type, VoiceOver, slow network, pull-to-refresh.
4. Offline source/SQL QA: 450 backend Python tests passed, 484 route comparisons, 2 crypto tests; mobile 228 checks (210 passed, 18 skipped). XCTest additions shipped but not run. Do not claim production readiness until CI and device QA complete.
