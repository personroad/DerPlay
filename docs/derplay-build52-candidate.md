# DerPlay 0.0.1 Build52 candidate

- Base: Build51 candidate.
- Scope: repair only the single generic EasyConn/PXC connection route that was incorrectly using an unverified gateway plus the retired Ford plain-handshake path.
- Generic `亿连` now uses OpenCfMoto PXC automatic profile selection, Bonjour discovery, gateway probing, same-subnet fallback scan, media pull and touch.
- Generic EasyConn canvas is aligned to PXC 16-pixel capture rounding; OpenCfMoto bridge accepts up to 3840×2160.
- Direct H.264 relay remains conditional; unsupported High-profile input or other incompatibility falls back to the existing CarWithin VideoToolbox path.
- Existing named vehicle profiles, CarWithin core, R518 shell, BMS, audio and unrelated outputs are unchanged.
- No Apple Xcode build, IPA, installation or physical dashboard acceptance is claimed.
