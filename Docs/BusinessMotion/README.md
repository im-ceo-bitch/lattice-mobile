# iumrah Business Motion System 1.0

Native, reusable SwiftUI components for the existing iOS 17+ / iPadOS / Mac Catalyst application.
No additional frameworks, media assets, dependency downloads, Metal shader or deployment changes.

## Integration

- Public email login/registration/account entry, staff login and local app unlock keep the original Orbit geometry and platform blue.
- The center Orbit wordmark uses the exact supplied transparent PNG (wordmark without the 21-dot emblem). The system template uses its alpha mask to produce black on light and white on dark, without drawing a black rectangle from the supplied white-on-black JPEG. The old Logo asset is untouched.
- Company onboarding welcome uses platform Orbit; company accent editor (onboarding and existing company) has an interactive Orbit preview driven by the selected HEX color. Company scope comes from the existing `agencyBrand` environment, not a global setting. Invalid/incomplete HEX falls back to blue. The automatic palette adapts tonal stops to the background and uses a legible black or white SF Symbol on agency bubbles.
- Native Organic uses the 21-dot brand emblem, seven service symbols, dark/light inversion, a quintic (C²) reveal curve and a spatial neighbor displacement. It restores the mark between activations. Default Organic is 180% linear scale; optional Fluid 210% (small overshoot) and Focus 240%.
- The existing launch mark retains the layered wordmark blur/offset and original RootView duration. Only the emblem is replaced by Organic for a one-shot of 1.12 seconds. No new startup delay is introduced.
- The company creation/retry screen displays Organic only while the existing journaled server request runs. No fake progress, new requests, mutation of credentials, or change in success/failure behavior. The already existing progress guard disables other editing during the request.
- Public website publication is explicitly a separate release in this snapshot, so no fake publication loader was added. Organic can be used in a real publication screen when that feature exists.

## Component API

```swift
// Platform ring, independent of a tenant's colors
BusinessOrbit(diameter: 240, paletteMode: .platform)

// Company-scoped blue fallback / validated accent
BusinessOrbit(diameter: 180)
    .agencyBrand(AgencyBrandPalette("#176B52"))

// Reusable brand animation on a real in-flight screen
BusinessOrganic(diameter: 180, profile: .organic, isActive: operationRunning)

// Optional stronger preset and explicit dark custom surface
BusinessOrganic(diameter: 180, profile: .fluid, lightOnDark: true)

// One-shot: no delay or completion dependency for the host
BusinessOrganic(diameter: 120, playback: .once, cycleDuration: 1.12,
                symbols: ["briefcase"])
```

Both components use native Canvas, a system TimelineView animation schedule (no hardcoded 60 Hz cap), and native SF Symbols. Actual display refresh is governed by the OS and hardware. Neither starts a network operation or intercepts touches. Reduce Motion stops Organic and makes Orbit static; hidden/inactive scene animations pause. The profile curve is sampled by the system display schedule rather than an independent timer. One-shot Organic stops when complete; give the view a new identity to replay it on purpose. Custom dark/light surfaces may pass `lightOnDark`.

## Verification

- The ZIP is an incremental overlay for the supplied lattice-mobile-main snapshot. Upload the ZIP to repository root using the existing apply-zip workflow. No workflow or project.yml modifications.
- Local source contracts and numeric geometry mirror verified: all 3 profiles, 5 anchor positions, 106 expansion samples each (1,590 samples), no dot overlap or clipping including conservative overshoot. Native XCTest for geometry, reset, Reduce Motion, scoped palettes and contrast is included in the existing hosted test target.
- Run `python3 -B -m unittest discover -s Tests/Architecture -p 'test_business_motion.py'` for repeatable source/numeric checks.
- Native verification on Apple hardware: `xcodegen generate`, then run BusinessStabilityQA with a supported simulator or Xcode configured test destination. Inspect light/dark, focus/resume, reduced motion, changing accent, signup/registration, one-shot splash, actual creation success/failure/retry, iPad and Catalyst.
- Linux workspace does not provide Swift/Xcode, so native compilation, real-device animation timing, actual refresh rate and screenshots are not verified here.
- Existing brand verification already reported two unrelated protected source files (`BusinessRootMasthead.swift` and `Design.swift`) as changed before this patch. They are preserved, and the verifier is not weakened to accept their drift. The motion delta is separately preimage-checked.
