# 0.9.9 Build003

- CarLife: distinguish unrestricted/absent FPS, report configured native FPS, forward decoder RESET to native keyframe recovery, recognize dynamic FPS requests without false acknowledgement, preserve raw media header timestamps. Native timing and live rate control remain unverified.

# 0.9.9 Build002

- Feed acknowledged EasyConn capture raster and raw FPS to native planning; no provisional report or stale FPS.
- Reuse the bounded foreground correction only for a real mismatch.
- Clarify current protocol descriptions and adapt fresh-repository deployment.
- Apple/Rust/device acceptance remains pending.

# 0.9.9 Build001

- Reset development build sequence.
- Integrate the CarPlay receiver and transport in one app source target; retire legacy provider entry files and binary ABI build modes.
- Pin four uploaded protocol source archives. Localize CarLink source dependencies.
- Preserve vehicle profiles, existing protocol behavior, authentication and third-party licensing.
- Apple build and physical-device acceptance pending.
