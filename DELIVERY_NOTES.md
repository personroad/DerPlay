# Build025 LockScreenUI

- Lock-screen-inspired control card: 174pt regular / 150pt compact; 32pt corner radius. Mode title opens existing mode selection, star and gear actions retain their 52pt targets, 150pt target width and 80pt height red/green center capsule. Preview/status retain adaptive geometry.
- Progress is phase-based, not an actual percentage. Local video readiness or external sender telemetry / explicit peer acknowledgement controls the flowing highlight; sending does not prove the remote display is visible.
- Background photo picker and image color rendering are implemented. The public MPNowPlayingInfoCenter is scoped to the application's own available Now Playing metadata, not a general reader of other music apps. Cross-app album artwork is NOT implemented/verified. A selected fallback photo (or the previous crimson theme) remains usable.
- This is a visual approximation, not Apple's private lock-screen UI implementation. On-device appearance and layout need verification.
- Linux cannot build the full iOS project: earlier swift build stopped on missing CommonCrypto/CommonCryptor.h. Swift parsing and targeted checks do not substitute for Xcode. No IPA or remote dispatch.
- Source version remains 0.9.9 Build025, not Build026 (the previous raw ZIP name was incorrect).
