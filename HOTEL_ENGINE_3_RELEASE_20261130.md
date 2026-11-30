# iumrah Hotel Engine 3.0 — coordinated update candidate (2026-11-30)

## Installation and release gate
- Business update applies to lattice-mobile-main 7.zip; Beta is cumulative from kepler-ios-main 11.zip (includes earlier room consistency update). Do not apply both the earlier Beta patch and this one in parallel.
- First apply Business to its repository using the existing apply workflow. The backend deploy workflow runs npm run check. **Release blocker:** four pre-existing Kelvin test failures (kelvin-care / kelvin-strategy) reproduced with the original Nuitee adapter. Do not bypass tests. Resolve this existing repository problem, then deploy and verify the backend. Only then apply the Beta patch and run TestFlight.
- The supplied Business ZIP was truncated at its last nested archive and lacks central directory. 1,097 complete files recovered with CRC verification, including the active package-engine adapter, workflow and tests. No full recovered Business repository is being distributed; only the intended changed files.

## Client
- Preserves existing card design, 3-photo collage, name, category, verified rating and count. Shows approximate straight-line mosque distance from valid coordinates; otherwise city. Price spinner is isolated from static content.
- Static city and detail disk caches. City fallback up to seven days; ordinary local city read 24 hours. Detail cache language-specific, 24h fresh / seven days fallback. Existing image cache and lazy list preserved.
- A separate 15-minute display-only price/room summary uses exact hotel/stay/occupancy and sandbox provenance. No supplier Offer ID persisted by this new cache. Full offers stay in memory; server D1 supplies live/full offers. Selection continues to require a fresh actual offer. Older summaries are not availability guarantees. Check supplier storage permissions before production rollout.
- Shared actor limits concurrent full room requests to four (three catalogue, one reserved for detail); identical scope joins current task. Progressive dynamic refill with no batch head-of-line wait. Fixed card identity and order retained. Bounded API URLSession resource deadline 60s; supplier HTTP request 45s; one jittered retry only on busy. The old legacy search paths remain compatible.
- User-facing neutral wording: «Цена и наличие будут повторно проверены после оформления заявки, до оплаты.» No red price-warning styling. Existing selection, quote, commission and payment validation rules unchanged.
- Canonical English tariff request avoids translation delay; provider room/rate text may remain original if no static localized metadata is available. Full offer data is not persisted on the client.

## Server
- Active source is Backend/IumrahBackend/package-engine/src/nuitee-hotels.ts (imported by unified Worker). Old duplicate adapter deliberately untouched.
- Complete existing D1 city snapshots return without waiting for the supplier; scheduled refresh still owns metadata updates. Cold catalogue requires provider response. Full room cache timestamp retained; exact hotel/date/children echoed. Positive rate TTL five minutes, explicitly confirmed empty 60s; ambiguous empty never cached as sold-out. Legacy routes retained.
- Atomic D1 room-search lease (existing cache table, no destructive schema migration): cap 4 full room searches, max 3 catalogue searches; exclusive exact-stay lease, owner-safe release, 75s expiry. Limit applies to full-room endpoint, not all legacy or prebook calls. Duplicate cross-isolate new-client requests may receive busy; no second supplier call while lease held. Existing provider 429 shared cooldown preserved; not a new complete multi-failure circuit breaker.
- 45s supplier network timeout for rates; existing scheduled catalog refresh and booking verification remain. No production API credentials used.

## Verification
- Backend package-engine 149/149 runtime tests incl. SQLite lease SQL, original observation time, exact occupancy, static fallback. Unified test command: 261/265 pass; four Kelvin failures also reproduced unchanged on baseline (27/31 in focused baseline test). Deploy gate remains blocked.
- Client preflight: 356 Swift files parsed, 409 language switches, 96 assets/plists; room cache/scope/sandbox, catalogue streaming incl. blocked first hotel, pagination, daily cache, room titles, review cache, photo fingerprints pass. Two pre-existing unassigned asset warnings. No Xcode/iOS simulator, real FPS, live Worker, Nuitee response time, payment or end-to-end production test in this environment.
- Initial timeouts, caps and TTLs are conservative engineering defaults, not measured SLAs. Test production-like delays, cold/warm startup, scrolling on iPhone 11 and 13 mini, supplier rules and actual deployment before calling this production-ready.
