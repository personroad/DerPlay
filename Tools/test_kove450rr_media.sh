#!/bin/bash
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
work_dir="$(mktemp -d /private/tmp/carwithin-kove-media.XXXXXX)"
trap 'rm -rf "$work_dir"' EXIT
swiftc -swift-version 5 "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/AutomotiveEasyConnAdapter.swift" "$project_root/Modules/DerPlayAutomotiveEasyConn/Sources/DerPlayAutomotiveEasyConn/FordPlainProtocol.swift" \
  "$project_root"/Sources/DerPlayProtocolCore/{Binary,VideoCodec,AnnexB,Localization}.swift \
  "$project_root"/App/{TailingSocket,TailingProtocol,TailingDisplayProfile,Zeeho62MediaSize,TailingH264Decoder,TailingIdentity}.swift \
  "$project_root"/App/{EryaProtocol,EryaConnection,Kove450RRProtocol,Kove450RRConnection,Kove450RRRecovery}.swift \
  "$project_root/Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/ProjectionOutputFlow.swift" \
  "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/VideoOutputFlow.swift" \
  "$project_root/Modules/DerPlayCore/Sources/DerPlayCore/ProjectionSourceLease.swift" \
  "$project_root"/App/{YunmoProtocol,YunmoConnection,ThinkerRideProtocol,ThinkerRideConnection,ShouquProtocol,ShouquConnection}.swift \
  "$project_root"/Modules/DerPlayNinebotProtocol/Sources/DerPlayNinebotProtocol/NinebotProtocol.swift "$project_root"/App/{NinebotH264Encoder,MotorcycleProfile,MotorcycleOutput}.swift \
  "$project_root/App/DerPlay/Adapters/ProjectionVideoDiagnostics.swift" "$project_root/App/DerPlay/Adapters/OutputPictureFormatEvidence.swift" \
  "$project_root"/Tools/{Kove450RRTestVideo,Kove450RRMediaSmoke,Kove450RRRecoverySmoke}.swift -o "$work_dir/kove-media-test"
"$work_dir/kove-media-test" "$@"
