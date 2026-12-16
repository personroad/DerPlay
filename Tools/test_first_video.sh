#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/carwithin-first-video.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT
xcrun clang -c Sources/CTDSCarKitCrypto/TDSCarKitCrypto.c -I Sources/CTDSCarKitCrypto/include -o "$test_dir/crypto.o"
xcrun clang -c Sources/CTDSCarKitCrypto/DLSecp256k1.c -I Sources/CTDSCarKitCrypto/include -o "$test_dir/dl.o"
xcrun swiftc -swift-version 5 -import-objc-header Sources/CTDSCarKitCrypto/include/TDSCarKitCrypto.h \
  Sources/TDSCarKitCore/*.swift Sources/TDSCarKitCore/Vendor/BigInt/*.swift \
  App/ProjectionAudioSession.swift Engines/CarWithin/Source/{CarPlayAudio,CarPlayMediaSession}.swift Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/AudioDatagramPort.swift Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/MicrophoneDatagramTransport.swift Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/MediaSockets.swift Modules/DerPlayCore/Sources/DerPlayCore/AudioPlaybackFlow.swift Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionStartupMilestone.swift Tools/FirstVideoSmoke.swift \
  "$test_dir/crypto.o" "$test_dir/dl.o" -o "$test_dir/test"
"$test_dir/test"
