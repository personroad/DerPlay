# DerPlay

DerPlay is an independent iPhone vehicle connectivity and projection product. It combines its own UI, settings, vehicle presentation and lightweight runtime coordination with mature projection engine capabilities, without duplicating established protocol implementations.

[简体中文](README.md) · [Product requirements](docs/development/PRODUCT.md) · [Architecture](docs/development/ARCHITECTURE.md) · [Active backlog](docs/development/TASKS.md) · [Engineering](docs/development/ENGINEERING.md) · [AI handoff](AGENTS.md)

## Development baseline

0.0.1 Build142 is a development candidate, not a release. Main app: iOS/iPadOS 16.0+; live activity extension: iOS 16.2+. Bundle ID `com.personroad.derplay`. Current priorities are ABI stability, concurrency, protocol safety, and build efficiency. No new product features are being introduced before those gates are met.

Existing capabilities include local projection and touch, fullscreen/OEM/layout, browser and compatible vehicle output paths, BLE/BMS presentation, media routing, and recovery. See [vehicle reference](docs/development/VEHICLES.en.md); historical compatibility labels are not current physical acceptance.

## Build and test

Use the Windows delivery launcher for either Intel or Apple Silicon quick/full CI, or see [source build](SOURCE-BUILD.md) for macOS. Portable Swift/C/Python tests on Linux do not certify iOS binaries. The delivery contains no signed IPA or signing material. Use authorized accessory identities and legal signing; perform vehicle testing while parked on trusted networks.

## License

See [LICENSE](LICENSE), [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt), and component notices. Existing attribution and license obligations remain intact.

Reference projects: CarWithin, TDSCarKit.
