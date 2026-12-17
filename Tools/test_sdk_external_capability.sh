#!/bin/bash
# Real standalone SDK/Core binaries and a separately compiled production video
# adapter. No CarWithin, Apple UI/network, simulated authentication or devices.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
cd "$root"
ext=so; [[ "$(uname -s)" != Darwin ]] || ext=dylib
function library() {
    local name="$1"; shift
    local flags=()
    if [[ "$ext" == dylib ]]; then flags=(-Xlinker -install_name -Xlinker "@rpath/lib$name.$ext"); fi
    swiftc -swift-version 5 -O -emit-library -emit-module -module-name "$name" \
        -emit-module-path "$work/$name.swiftmodule" -o "$work/lib$name.$ext" "${flags[@]}" "$@"
}
# Build SDK independently of the host, then compile the host/core and the
# provider independently against that single compiled SDK module/library.
library DerPlayIntegrationContracts Modules/DerPlayIntegrationContracts/Sources/DerPlayIntegrationContracts/*.swift
library DerPlayCore -I "$work" -L "$work" -lDerPlayIntegrationContracts Modules/DerPlayCore/Sources/DerPlayCore/*.swift
cat > "$work/ProviderEntry.swift" <<'SWIFT'
import DerPlayIntegrationContracts
// Test entry exports the real AppHost adapter as its existing SDK contract.
// The consumer never imports the concrete adapter or its implementation files.
public func makeExternalOutput(_ receive: @escaping (ProjectionVideoFrame) -> Void) -> any ProjectionOutputProvider {
    DerPlayVideoOutputAdapter(id: "external-output", appVersion: "1", receive: receive)
}
SWIFT
library ExternalOutput -I "$work" -L "$work" -lDerPlayIntegrationContracts App/DerPlay/Adapters/DerPlayVideoOutputAdapter.swift "$work/ProviderEntry.swift"
rm "$work/ProviderEntry.swift"
cat > "$work/Consumer.swift" <<'SWIFT'
import Foundation
import DerPlayIntegrationContracts
import DerPlayCore
import ExternalOutput

@main struct Consumer {
    final class Resource {}
    final class Source: DerPlayProvider {
        let descriptor = ProviderDescriptor(id: "external-source", version: "1", sdkMajor: 1, capabilities: [.projectionSource])
    }
    static func main() throws {
        var received: [ProjectionVideoFrame] = []
        var startup = [String]()
        let runtime = DerPlayRuntime<Resource, Resource, Source, String, Resource>(maximumConnections: 1,
            outputs: OutputLifecycle(resources: Resource(), startupOrder: ["display"], shutdownOrder: ["display"], shutdownActions: ["display": { _ in startup.append("stop") }]))
        let router = runtime.makeMediaRouter()
        let output = makeExternalOutput { received.append($0) }
        try router.register(provider: output)
        let source = Source()
        try runtime.activateSource(source, prepareOutputs: {
            runtime.startSelectedOutputs(actions: ["display": {
                precondition(runtime.isSourceCurrent(source)); startup.append("output")
            }], selected: ["display"])
        }, start: { startup.append("source") })
        precondition(startup == ["output", "source"])
        let bytes = Data([0,0,0,1,0x65,0x88])
        let relay = ProjectionFrameRelay(onFrame: router.publish)
        relay.publish(ProjectionVideoFrame(data: bytes, codec: .h264, presentationTimeNanoseconds: nil, isKeyFrame: true))
        precondition(received.count == 1 && received[0].data == bytes && received[0].codec == .h264 && received[0].presentationTimeNanoseconds == nil && received[0].isKeyFrame)
        precondition(router.outputProviders == [output.descriptor])
        // Real SDK values cross the library boundary into actual Core storage.
        var hub = VehicleDataHub<VehicleDataSample>()
        let now = Date(timeIntervalSinceReferenceDate: 100)
        let sample = VehicleDataSample(observedAt: now, voltage: 48, stateOfCharge: 73)!
        precondition(hub.update(sourceID: "battery", sample: sample))
        precondition(hub.sample(sourceID: "battery", now: now, maximumAge: 2) == sample)
        precondition(hub.sample(sourceID: "battery", now: now.addingTimeInterval(3), maximumAge: 2) == nil)
        var snapshots = [[ProjectionTouchContact]]()
        let bridge = ProjectionTouchSnapshotBridge { snapshots.append($0) }
        let touch = ProjectionTouchContact(contactID: 1, x: 0.5, y: 0.25, phase: .began)!
        precondition(bridge.replaceSnapshot([touch]) && bridge.replaceSnapshot([]))
        precondition(snapshots.count == 2 && snapshots[0] == [touch] && snapshots[1].isEmpty)
        runtime.stop(cancelListener: { _ in startup.append("source-stop") }, resetBeforeOutputs: {}, resetAfterOutputs: {}, cancelConnection: { _ in }, stopSession: { _ in })
        relay.publish(ProjectionVideoFrame(data: bytes, codec: .h264, presentationTimeNanoseconds: 10, isKeyFrame: true))
        precondition(received.count == 1 && router.isRetired && startup == ["output", "source", "source-stop", "stop"])
        print("PASS: one independent SDK; actual external video adapter, Core activation/media/BMS storage, touch port and retirement across compiled binaries")
    }
}
SWIFT
swiftc -swift-version 5 -parse-as-library -O -I "$work" -L "$work" -lDerPlayIntegrationContracts -lDerPlayCore -lExternalOutput "$work/Consumer.swift" -o "$work/consumer"
export LD_LIBRARY_PATH="$work" DYLD_LIBRARY_PATH="$work"
if [[ "$ext" == dylib ]]; then
    otool -L "$work/consumer" "$work/libDerPlayCore.$ext" "$work/libExternalOutput.$ext" > "$work/links.txt"
else
    ldd "$work/consumer" > "$work/links.txt"
    ldd "$work/libDerPlayCore.$ext" >> "$work/links.txt"
    ldd "$work/libExternalOutput.$ext" >> "$work/links.txt"
fi
cat "$work/links.txt"
for name in DerPlayIntegrationContracts DerPlayCore ExternalOutput; do grep -F "lib$name.$ext" "$work/links.txt" >/dev/null; done
"$work/consumer"
