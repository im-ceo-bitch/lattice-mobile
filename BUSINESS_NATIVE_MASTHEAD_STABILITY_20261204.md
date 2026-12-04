# Business 2.0 — Native masthead & configurator stability

Cumulative patch based on `lattice-mobile-main.zip` + `iumrah-business-quick-access-cumulative-20261204.zip`. Apply only this archive using the existing ZIP workflow. No backend, migrations, signing, bundle ID, price formulas or provider credentials changed.

## Changes
- Five primary roots share the existing client IumrahWorldDotsHeaderBackground, native Metal shader and ordinary IumrahHeaderPills. Brand logo, Quick Access and actual refresh callbacks are retained. Header participates in root scrolling. First cards on Overview, Catalogs and Account overlap the curved lower edge by 10 pt. Other roots have their search within the header to avoid layout collisions.
- Configurator entry is an independent page in the app shell, not a sheet. Own NavigationStack with all four existing client state objects above the stack, stable close callback and no underlying tab-bar interaction. Manual flow hides the tab bar too. Optional edit/checkout sheets still exist. Duplicate price codes are rejected instead of trapping; duplicate flight cache keys no longer trap. No financial formulas changed.
- Booking detail shows the existing list summary immediately (explicitly marked as last list data). Details have retry/error states, a 25-second request timeout and 30-second cooperative deadline. No mutation or financial controls are exposed before authoritative detail returns. Existing authenticated endpoint and decoding retained.
- Notification preview sizes to content, with no fixed height; audience rows no longer contain nested surface cards. Employees are standalone cards with existing profile data and larger avatars. Account is a scrolling profile and grouped administrative sections.

## Verification
- 234 Swift files: frontend syntax parse passed. This is NOT Xcode type-checking or an iOS build.
- 6 groups of draft/price behavior checks passed; 14 navigation-overlay motion tests passed.
- 67 source architecture checks: 45 passed, 4 failed (same failures reproduced on previous cumulative baseline), 18 skipped (old Kelvin checks). Six new source contracts passed. Four legacy contracts updated for the new intended navigation/header implementation.
- No iPhone or simulator, crash log, or authenticated live API access here. The exact reported flight-to-hotel crash and server-side booking delay are not confirmed resolved. The server source does perform upstream bookings fetch and sequential stale eSIM usage refresh during detail assembly; no server change made in this patch. A TestFlight crash stack and live booking API status/timing are needed if the issue persists.
- Native safe-area, scrolling, map animation, all transitions and overlapping card geometry require visual verification on iPhone 11 and 13 mini.
