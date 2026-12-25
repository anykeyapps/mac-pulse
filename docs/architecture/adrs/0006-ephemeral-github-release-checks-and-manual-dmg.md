# ADR-0006: Ephemeral no-redirect GitHub release checks and manual DMG install

- **Status:** accepted
- **Tier:** Pattern
- **Date:** 2026-12-24

## Context

Mac Pulse is distributed outside the Mac App Store as a signed `MacPulse.dmg` published on GitHub Releases (`anykeyapps/mac-pulse`). Users need timely notice when a new stable version ships and quick access to release notes and the disk image.

The common macOS alternative is embedding a full auto-update framework such as **Sparkle** (with privileged installer XPC helpers, EdDSA appcast feeds, background archive downloads, and in-place bundle replacement). However, for a tiny menu bar monitor with zero external Swift package dependencies:
- Bundling a third-party updater framework and XPC installer privileges expands binary size, attack surface, and code-signing complexity.
- Background auto-downloading multi-megabyte DMGs wastes bandwidth and battery on metered connections.
- Standard `URLSession.shared` caches cookies/credentials on disk and follows arbitrary HTTP redirects if an endpoint responses with `3xx`.

## Decision

Check for updates via a lightweight, zero-dependency `UpdatePolicy` + `Updates` client against `GET https://api.github.com/repos/anykeyapps/mac-pulse/releases/latest` every `24` hours (or on manual click), and hand off DMG downloads and release notes to the user's browser for manual installation.

- Execute requests on a short-lived `URLSessionConfiguration.ephemeral` (`10 s` timeout) with `httpCookieStorage`, `urlCredentialStorage`, and `urlCache` set to `nil`, and a `NoRedirect` delegate that cancels every HTTP redirect.
- Send only `Accept: application/vnd.github+json`, `User-Agent: MacPulse`, and cached `If-None-Match: <ETag>` (zero device or usage telemetry), backing off on `403`/`429` using `Retry-After` or `X-RateLimit-Reset`.
- Accept a release in `Release.parse` only when `!draft && !prerelease`, the tag parses as strict three-part SemVer (`X.Y.Z` / `vX.Y.Z`), `html_url` matches the canonical repository tag URL, and (for enabling download) an `"uploaded"` asset named `MacPulse.dmg` (`size > 0`) matches the canonical download URL.

## Consequences

- **Zero external dependencies:** `Package.swift` and `MacPulse.xcodeproj` remain 100% first-party Swift and Apple system frameworks.
- **Tight network & security posture:** one conditional `GET` per day (`304 Not Modified` in steady state), no redirects followed, no persistent HTTP caches, and no in-app code replacement or elevated installer helpers.
- **Trade-off:** installing an update requires clicking the banner in **Settings → General** to download `MacPulse.dmg` in the browser and dragging the new `MacPulse.app` into `/Applications`.

## References

- **Sources:** `Sources/PulseCore/UpdatePolicy.swift`, `App/Updates/`, `Tests/PulseCoreTests/UpdatePolicyTests.swift`, `AppTests/BannerTests.swift`
- **Related docs:** [`../ui-surfaces-and-routing.md`](../ui-surfaces-and-routing.md), [`../../contracts/storage-widget-and-releases.md`](../../contracts/storage-widget-and-releases.md), [`../../conventions/privacy-and-process-safety.md`](../../conventions/privacy-and-process-safety.md)
