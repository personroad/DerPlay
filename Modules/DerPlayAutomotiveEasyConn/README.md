# DerPlay Automotive EasyConn Adapter Module

This package contains the DerPlay-owned automotive EasyConn compatibility and policy adapter previously compiled directly from `App/DerPlay/AutomotiveEasyConn/AutomotiveEasyConnAdapter.swift`.

## Ownership boundary

- This is DerPlay integration code, not CarWithin upstream core.
- It contains automotive compatibility policy, input parsing helpers, canvas validation, persisted per-network profile bindings, and conservative Ford-plain compatibility helpers.
- It does **not** own the shared CarPlay/PXC receiver lifecycle, Bonjour listener, OpenCfMoto discovery engine, H.264 decode path, or HID session.
- The application imports this package through a narrow public API; protocol/session orchestration remains in the existing host while later migrations are reviewed.

## Validation

Run:

```sh
swift test --package-path Modules/DerPlayAutomotiveEasyConn
```

The tests cover service-name matching, payload rejection, output geometry bounds, canvas fitting, and black-bar touch rejection.
