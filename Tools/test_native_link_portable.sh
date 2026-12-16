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
# Compile a real transport helper as a private static module. Only the provider
# can see its module files; the public consumer sees only boundary + provider.
mkdir "$work/private"
swiftc -swift-version 5 -emit-library -static -emit-module -module-name DerPlayCarWithinTransport \
    -emit-module-path "$work/private/DerPlayCarWithinTransport.swiftmodule" \
    -o "$work/private/libDerPlayCarWithinTransport.a" \
    Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/ControlMessagePump.swift
cat > "$work/BoundaryProbe.swift" <<'SWIFT'
import Foundation
internal import DerPlayCarWithinTransport
// Test only. Return the actual shared owner and parse actual media primitives
// from the provider-side binary, not a copy of those implementations.
public enum BoundaryProbe {
    public static var audioQueue: DispatchQueue { ProjectionAudioSession.renderQueue }
    public static func decode(_ data: Data, codec: VideoCodec) throws -> VideoParameterSets {
        var sets = VideoParameterSets(codec: codec)
        for unit in try AnnexB.units(in: data) { _ = sets.absorb(unit) }
        return sets
    }
    public static func exchange(_ data: Data) throws -> [Data] {
        let pump = ControlMessagePump<RTSPParser, Int>(parser: RTSPParser())
        var responses: [Data] = []
        try pump.receive(data, parse: { try $0.append($1, maximumRequests: 1).first },
            takeBufferedData: { $0.takeBufferedData() }, decrypt: { _, data in data },
            encrypt: { _, data in data }, respond: { RTSPResponse().encoded(for: $0) },
            send: { responses.append($0) }, negotiateCipher: { nil }, onVerified: { preconditionFailure("plaintext only") })
        return responses
    }
}
SWIFT
swiftc -swift-version 5 -enable-library-evolution -emit-module-interface-path "$work/CarWithinNativeUnit.swiftinterface" -emit-library -emit-module -module-name CarWithinNativeUnit \
    -emit-module-path "$work/CarWithinNativeUnit.swiftmodule" -o "$work/libCarWithinNativeUnit.$ext" \
    -I "$work" -L "$work" -lDerPlayNativeBoundary -I "$work/private" -L "$work/private" -lDerPlayCarWithinTransport "${install_provider[@]}" \
    Native/CarWithinSharedImports.swift Engines/CarWithin/Source/CarPlayInfo.swift \
    Engines/CarWithin/Adapter/CarWithinInfoEntry.swift Sources/TDSCarKitCore/RTSP.swift "$work/BoundaryProbe.swift"
! grep -q 'import DerPlayCarWithinTransport' "$work/CarWithinNativeUnit.swiftinterface"
# Remove the private module entirely before compiling the separate client.
rm -rf "$work/private"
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
        let requests = Data("OPTIONS * RTSP/1.0\r\nCSeq: 1\r\n\r\nGET /info RTSP/1.0\r\nCSeq: 2\r\n\r\n".utf8)
        let responses = try BoundaryProbe.exchange(requests).map { String(decoding: $0, as: UTF8.self) }
        precondition(responses.count == 2 && responses[0].contains("CSeq: 1") && responses[1].contains("CSeq: 2"))
        print("PASS: same native audio queue and actual media/RTSP pump through a prebuilt provider, with private transport module removed before host compilation")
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
