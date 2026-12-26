#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d /private/tmp/tds-carkit-listener.XXXXXX)"
trap 'rm -rf "$work_dir"' EXIT
export CLANG_MODULE_CACHE_PATH=/private/tmp/tds-carkit-native-cache/clang
xcrun clang -c "$project_root/Sources/DerPlayProtocolCrypto/TDSCarKitCrypto.c" \
  -I "$project_root/Sources/DerPlayProtocolCrypto/include" -o "$work_dir/crypto.o"
xcrun swiftc -O -parse-as-library -swift-version 5 \
  -module-cache-path /private/tmp/tds-carkit-native-cache/swift \
  -import-objc-header "$project_root/Sources/DerPlayProtocolCrypto/include/TDSCarKitCrypto.h" \
  "$project_root"/Sources/DerPlayProtocolCore/*.swift \
  "$project_root"/Sources/DerPlayProtocolCore/Vendor/BigInt/*.swift \
  "$project_root/App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift" "$project_root/App/Protocols/CarPlay/Receiver/NativeReceiver.swift" \
  "$project_root/App/WiFiCredentials.swift" "$project_root/App/Protocols/CarPlay/Authentication/AirPlayCredentials.swift" \
  "$project_root/App/DerPlay/Models/FullscreenSafeAreaGeometry.swift" "$project_root/App/DerPlay/Models/DerPlayPhysicalSafeAreaPolicy.swift" \
  "$project_root/App/DerPlayDockPosition.swift" "$project_root/App/ProjectionDisplayCompatibility.swift" "$project_root/App/Protocols/CarPlay/Capabilities/CarPlayInfo.swift" "$project_root/App/Protocols/CarPlay/Capabilities/CarPlayInfoBuilder.swift" "$project_root/App/Protocols/CarPlay/Media/CarPlayMediaSession.swift" "$project_root/App/Protocols/CarPlay/Transport/MediaSockets.swift" \
  "$project_root/App/ProjectionAudioSession.swift" "$project_root/App/Protocols/CarPlay/Media/CarPlayAudio.swift" "$project_root/App/Protocols/CarPlay/Transport/AudioDatagramPort.swift" "$project_root/App/Protocols/CarPlay/Transport/MicrophoneDatagramTransport.swift" "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/AudioPlaybackFlow.swift" "$project_root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionAudioPolicy.swift" "$project_root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionStartupMilestone.swift" \
  "$project_root/Tools/ListenerSmoke.swift" "$work_dir/crypto.o" -o "$work_dir/listener-test"
"$work_dir/listener-test" "$project_root/.local/Identity"
