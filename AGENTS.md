# Development gates
- Keep the app native Swift/AppKit/SwiftUI and independent of proprietary/reference source.
- Do not use private window/Space APIs, privileged helpers, SIP/consent bypass or input logging.
- Permissions optional and explicit. Native UI and user data must never be used as a test fixture.
- Native workflows only by explicit owner-approved staged-candidate push or manual dispatch. Run one job per candidate; avoid duplicate dispatches and observe the owner's hosted-build concurrency limit. Exact artifact hashes and actual screenshot review before release; don't alter Gatekeeper.
- Preserve idle CPU/RAM (no poll/capture timer), bound window/image work, measure real process metrics instead of estimating.
- RU/EN for new UI. User-facing release notes and screenshot(s) from synthetic fixture.
