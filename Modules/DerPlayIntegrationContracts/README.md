# DerPlay Integration Contracts

This local Swift package is the first stable API seam between DerPlay-owned application/integration code and the CarWithin receiver/core.

## Included contracts

- `ProjectionModeProviding` / `ProjectionModeDescriptor`: UI-neutral mode registration.
- `ProjectionCanvas`: validated pixel geometry.
- `ProjectionVideoFrameSourcePort` / `ProjectionVideoFrame`: media frame boundary.
- `ProjectionTouchSinkPort` / `ProjectionTouchContact`: normalized input boundary.
- `ProjectionSessionPort`: lifecycle boundary.
- `ProjectionGeometryPort`: negotiated canvas boundary.

The Build61 architecture bootstrap only wires `MotorcycleProfile` through the mode descriptor contract. Existing receiver, PXC and HID runtime paths remain unchanged. The session/media/input ports are deliberately introduced before moving those implementations; they are not yet used to replace `NativeReceiver` or `PxcConnection`.

## Compatibility rules

- Stable mode identifiers are string-backed and must not be changed when menu labels change.
- Coordinates crossing the touch port are normalized after geometry/crop/letterbox transforms.
- Video timestamps are nanoseconds in the source presentation timeline.
- Adapters own queue/thread marshalling and retain the existing CarWithin lifecycle until a dedicated migration is reviewed.
