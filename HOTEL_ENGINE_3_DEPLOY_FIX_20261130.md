# Hotel Engine 3.0 — deployment fix, 2026-11-30

GitHub Actions run logs_125707862038.zip: 261 passed, 4 failed in Test unified backend, exit 1, before deployment.
Root cause: kelvin.js in the supplied Business snapshot lacked wiring for the existing Care, memory records and strategy modules. Restored authenticated routes and conditional snapshot selection. No test disabled; no Cloudflare configuration or secrets changed; no hotel source changes relative to Hotel Engine 3.0.

Local verification (Node 22.16.0, npm run check): unified backend 267/267; flight module 40/40; package runtime 149/149; migration Python tests 20/20. TypeScript and JS checks completed. Total 476 tests. Added two router regression tests covering owner/token isolation, revocation, fail-closed Care when unconfigured, read-only strategy actions and conditional snapshots. Existing Python ResourceWarning for unclosed test database connections did not fail the suite.

Cumulative ZIP contains the earlier four Hotel Engine 3.0 files unchanged plus kelvin.js, the additional router tests and this release note/manifest. Apply using existing Business ZIP workflow; wait for it to commit, then manually run Deploy iumrah backend. Verify successful deployment before testing Beta. Based on supplied Business snapshot; no live GitHub, Cloudflare, Nuitee, macOS Kelvin or iOS tests performed. Not a complete Kelvin upgrade. If Kelvin source was changed separately since the supplied snapshot, merge those changes instead of blindly overwriting kelvin.js.
