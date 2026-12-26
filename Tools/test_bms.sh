#!/bin/bash
# Run the pure Swift BMS decoder and statistics tests without UIKit or CoreBluetooth; DL uses the native C crypto bridge.
set -euo pipefail
project_root="$(cd "$(dirname "$0")/.." && pwd)"
if ! command -v swift >/dev/null 2>&1; then
    echo 'Swift 5.9+ is required to run the BMS protocol tests.' >&2
    exit 127
fi
bms_test_dir="$(mktemp -d "${TMPDIR:-/tmp}/carwithin-bms-tests.XXXXXX")"
trap 'rm -rf "$bms_test_dir"' EXIT
mkdir -p "$bms_test_dir/Sources/DerPlayProtocolCore" "$bms_test_dir/Tests/CoreTests"
cp "$project_root/Sources/DerPlayProtocolCore/Localization.swift" "$bms_test_dir/Sources/DerPlayProtocolCore/"
cp -R "$project_root/Sources/DerPlayProtocolCrypto" "$bms_test_dir/Sources/"
for name in BMSFamily BMSFieldCapabilities BMSExperience BMSReadOnlyProtocol BMSJBDJK BMSYanYang BMSLanbao BMSLuXing BMSDL BMSXiaohaAdvertisement BMSTrialBoards; do
    cp "$project_root/Sources/DerPlayProtocolCore/$name.swift" "$bms_test_dir/Sources/DerPlayProtocolCore/"
done
for name in MultibrandBMSTests BMSScanResultsTests BMSLuXingTests BMSRecordingCoverageTests BMSDLTests BMSCapacityTests BMSXiaohaTests BMSTrialBoardsTests; do
    cp "$project_root/Tests/CoreTests/$name.swift" "$bms_test_dir/Tests/CoreTests/"
done
cp "$project_root/Sources/DerPlayProtocolCore/ANTBMSProtocol.swift" "$bms_test_dir/Sources/DerPlayProtocolCore/"
cp "$project_root/Sources/DerPlayProtocolCore/ANTBMSCardConfiguration.swift" "$bms_test_dir/Sources/DerPlayProtocolCore/"
cp "$project_root/Sources/DerPlayProtocolCore/ANTBMSSessionStatistics.swift" "$bms_test_dir/Sources/DerPlayProtocolCore/"
cp "$project_root/Sources/DerPlayProtocolCore/ANTBMSRideRecords.swift" "$bms_test_dir/Sources/DerPlayProtocolCore/"
cp "$project_root/Tests/CoreTests/ANTBMSProtocolTests.swift" "$bms_test_dir/Tests/CoreTests/"
cp "$project_root/Tests/CoreTests/ANTBMSCardConfigurationTests.swift" "$bms_test_dir/Tests/CoreTests/"
cp "$project_root/Tests/CoreTests/ANTBMSSessionStatisticsTests.swift" "$bms_test_dir/Tests/CoreTests/"
cp "$project_root/Tests/CoreTests/ANTBMSRideRecordTests.swift" "$bms_test_dir/Tests/CoreTests/"
cat > "$bms_test_dir/Package.swift" <<'PACKAGE'
// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "ANTBMSProtocolValidation", targets: [
    .target(name: "DerPlayProtocolCrypto", linkerSettings: [.linkedFramework("Security", .when(platforms: [.macOS]))]),
    .target(name: "DerPlayProtocolCore", dependencies: ["DerPlayProtocolCrypto"]),
    .testTarget(name: "CoreTests", dependencies: ["DerPlayProtocolCore"])
])
PACKAGE
swift test --disable-sandbox --package-path "$bms_test_dir"
