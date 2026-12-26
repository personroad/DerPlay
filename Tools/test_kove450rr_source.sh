#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d /private/tmp/carwithin-kove-source.XXXXXX)"
trap 'rm -rf "$work"' EXIT
xcrun clang -c "$root/Sources/DerPlayProtocolCrypto/TDSCarKitCrypto.c" \
  -I "$root/Sources/DerPlayProtocolCrypto/include" -o "$work/core.o"
xcrun clang -c "$root/Sources/DerPlayProtocolCrypto/DLSecp256k1.c" \
  -I "$root/Sources/DerPlayProtocolCrypto/include" -o "$work/dl.o"
xcrun swiftc -swift-version 5 -parse-as-library \
  -import-objc-header "$root/Sources/DerPlayProtocolCrypto/include/TDSCarKitCrypto.h" \
  "$root"/Sources/DerPlayProtocolCore/*.swift "$root"/Sources/DerPlayProtocolCore/Vendor/BigInt/*.swift \
  "$root/App/ProjectionAudioSession.swift" "$root"/App/Protocols/CarPlay/Media/{CarPlayAudio,CarPlayMediaSession}.swift "$root/App/Protocols/CarPlay/Transport/AudioDatagramPort.swift" "$root/App/Protocols/CarPlay/Transport/MicrophoneDatagramTransport.swift" "$root/App/Protocols/CarPlay/Transport/MediaSockets.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/ProjectionSourceLease.swift" "$root/Modules/DerPlayCore/Sources/DerPlayCore/AudioPlaybackFlow.swift" "$root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift" "$root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionStartupMilestone.swift" \
  "$root"/App/{TailingSocket,TailingProtocol,TailingDisplayProfile,Zeeho62MediaSize}.swift \
  "$root"/Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift "$root"/App/{NinebotH264Encoder,TailingH264Decoder}.swift \
  "$root"/Tools/{Kove450RRTestVideo,Kove450RRSourceSmoke}.swift "$work/core.o" "$work/dl.o" -o "$work/source-test"
"$work/source-test"
