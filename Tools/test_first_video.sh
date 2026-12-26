#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
test_dir="$(mktemp -d "${TMPDIR:-/tmp}/carwithin-first-video.XXXXXX")"
trap 'rm -rf "$test_dir"' EXIT
xcrun clang -c Sources/DerPlayProtocolCrypto/TDSCarKitCrypto.c -I Sources/DerPlayProtocolCrypto/include -o "$test_dir/crypto.o"
xcrun clang -c Sources/DerPlayProtocolCrypto/DLSecp256k1.c -I Sources/DerPlayProtocolCrypto/include -o "$test_dir/dl.o"
xcrun swiftc -swift-version 5 -import-objc-header Sources/DerPlayProtocolCrypto/include/TDSCarKitCrypto.h \
  Sources/DerPlayProtocolCore/*.swift Sources/DerPlayProtocolCore/Vendor/BigInt/*.swift \
  App/ProjectionAudioSession.swift App/Protocols/CarPlay/Media/{CarPlayAudio,CarPlayMediaSession}.swift App/Protocols/CarPlay/Transport/AudioDatagramPort.swift App/Protocols/CarPlay/Transport/MicrophoneDatagramTransport.swift App/Protocols/CarPlay/Transport/MediaSockets.swift Modules/DerPlayCore/Sources/DerPlayCore/AudioPlaybackFlow.swift Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionStartupMilestone.swift Tools/FirstVideoSmoke.swift \
  "$test_dir/crypto.o" "$test_dir/dl.o" -o "$test_dir/test"
"$test_dir/test"
