#!/bin/bash
# Actual portable subset of the candidate boundary + real declaration engine +
# real host geometry adapter. No Apple Network/Security/audio-device substitute.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cd "$root"
ext=so; [[ "$(uname -s)" != Darwin ]] || ext=dylib
shared=(Sources/TDSCarKitCore/{Binary,Localization,AnnexB,VideoCodec}.swift App/{ProjectionDisplayCompatibility,ProjectionAudioSession}.swift)
if [[ "$(uname -s)" == Darwin ]]; then
    install_shared=(-Xlinker -install_name -Xlinker "@rpath/libDerPlayNativeBoundary.$ext")
    install_provider=(-Xlinker -install_name -Xlinker "@rpath/libCarWithinNativeUnit.$ext")
else
    install_shared=(); install_provider=()
fi
swiftc -swift-version 5 -warnings-as-errors -emit-library -emit-module -module-name DerPlayNativeBoundary \
    -emit-module-path "$work/DerPlayNativeBoundary.swiftmodule" -o "$work/libDerPlayNativeBoundary.$ext" \
    "${install_shared[@]}" "${shared[@]}"
cat > "$work/BoundaryProbe.swift" <<'SWIFT'
import Foundation
// Test only. Return the actual shared owner and parse actual media primitives
// from the provider-side binary, not a copy of those implementations.
public enum BoundaryProbe {
    public static var audioQueue: DispatchQueue { ProjectionAudioSession.renderQueue }
    public static func decode(_ data: Data, codec: VideoCodec) throws -> VideoParameterSets {
        var sets = VideoParameterSets(codec: codec)
        for unit in try AnnexB.units(in: data) { _ = sets.absorb(unit) }
        return sets
    }
}
SWIFT
swiftc -swift-version 5 -warnings-as-errors -emit-library -emit-module -module-name CarWithinNativeUnit \
    -emit-module-path "$work/CarWithinNativeUnit.swiftmodule" -o "$work/libCarWithinNativeUnit.$ext" \
    -I "$work" -L "$work" -lDerPlayNativeBoundary "${install_provider[@]}" \
    Native/CarWithinSharedImports.swift Engines/CarWithin/Source/CarPlayInfo.swift \
    Engines/CarWithin/Adapter/CarWithinInfoEntry.swift "$work/BoundaryProbe.swift"
cat > "$work/Client.swift" <<'SWIFT'
import Foundation
@main struct Client {
    static func main() throws {
        let queue = ProjectionAudioSession.renderQueue
        precondition(queue === BoundaryProbe.audioQueue, "duplicate audio owner across binaries")
        queue.sync { ProjectionAudioSession.streamDidStart(); ProjectionAudioSession.streamDidStop() }
        let units = Data([0,0,0,1,0x67,0x64,0,0x29,0,0,0,1,0x68,0xee])
        let sets = try BoundaryProbe.decode(units, codec: VideoCodec.h264)
        let expected = VideoParameterSets(codec: .h264, sps: Data([0x67,0x64,0,0x29]), pps: Data([0x68,0xee]))
        precondition(sets == expected && sets.isComplete)
        let codecString = try sets.codecString()
        precondition(codecString == "avc1.640029")
        print("PASS: same native audio queue identity and real VideoCodec/parameter sets across provider and host dynamic libraries")
    }
}
SWIFT
swiftc -swift-version 5 -warnings-as-errors -I "$work" -L "$work" -lDerPlayNativeBoundary -lCarWithinNativeUnit \
    -D DERPLAY_NATIVE_ENGINE_PRESENT Native/CarWithinSharedImports.swift "$work/Client.swift" -o "$work/client"
geometry="$root/App/DerPlay/Models/FullscreenSafeAreaGeometry.swift"
if [[ "$(uname -s)" != Darwin ]]; then
    sed '/^import CoreGraphics$/d' "$geometry" > "$work/FullscreenSafeAreaGeometry.swift"
    geometry="$work/FullscreenSafeAreaGeometry.swift"
fi
swiftc -swift-version 5 -warnings-as-errors -I "$work" -L "$work" -lDerPlayNativeBoundary -lCarWithinNativeUnit \
    -D DERPLAY_NATIVE_ENGINE_PRESENT -D DERPLAY_LINKED_DECLARATIONS Native/CarWithinSharedImports.swift \
    Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift "$geometry" \
    App/DerPlay/Models/DerPlayPhysicalSafeAreaPolicy.swift App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift \
    App/DerPlayDockPosition.swift Engines/CarWithin/Adapter/CarPlayInfoHostAdapter.swift Tools/DerPlayDockSmoke.swift -o "$work/dock"
export LD_LIBRARY_PATH="$work${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" DYLD_LIBRARY_PATH="$work${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
if [[ "$(uname -s)" == Darwin ]]; then
    otool -L "$work/client" "$work/libCarWithinNativeUnit.$ext" | tee "$work/links"
else
    ldd "$work/client" | tee "$work/links"
    ldd "$work/libCarWithinNativeUnit.$ext" | tee -a "$work/links"
fi
grep -F "libDerPlayNativeBoundary.$ext" "$work/links" >/dev/null
grep -F "libCarWithinNativeUnit.$ext" "$work/links" >/dev/null
"$work/client"
"$work/dock"
# Host builds against the exact existing C crypto declaration module; no substitute
# function bodies, no claim of CommonCrypto or physical BMS crypto execution.
printf 'import CTDSCarKitCrypto\nfunc probe() { _ = tds_car_kit_aes_ctr; _ = tds_dl_aes_cbc }\n' > "$work/CryptoHeader.swift"
swiftc -typecheck -I Native/CarWithinSharedCrypto "$work/CryptoHeader.swift"
printf 'PASS: actual C crypto header resolves at the native boundary; Apple link/device evidence still required.\n'
