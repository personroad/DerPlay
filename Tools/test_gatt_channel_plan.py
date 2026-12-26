#!/usr/bin/env python3
"""Execute real migrated endpoint plan without CoreBluetooth; family ranking remains unchanged."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = root/'Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/GATTChannelPlan.swift'
with tempfile.TemporaryDirectory() as directory:
    temp = Path(directory)
    (temp/'Main.swift').write_text('''final class Endpoint {}
@main struct Main {
    static func main() {
        typealias Plan = GATTChannelPlan<Endpoint>
        let w = Endpoint(), r = Endpoint(), another = Endpoint()
        var plan = Plan()
        plan.begin(serviceCount: 2)
        plan.collect([.init(priority: 5, writer: w, reader: r), .init(priority: 9, writer: w, reader: r)], rankAcrossServices: true)
        precondition(!plan.finishService(rankAcrossServices: true))
        precondition(plan.advance() == nil)
        plan.collect([.init(priority: 0, writer: w, reader: another)], rankAcrossServices: true)
        precondition(plan.finishService(rankAcrossServices: true))
        precondition(!plan.finishService(rankAcrossServices: true))
        precondition(plan.count == 2)
        precondition(plan.advance()?.reader === another && plan.position == 1)
        precondition(plan.active?.reader === another && plan.hasNext)
        precondition(plan.advance()?.reader === r && plan.position == 2)
        precondition(!plan.hasNext && plan.advance() == nil)
        plan.reset(); precondition(plan.active == nil && !plan.hasNext && plan.count == 0)
        // More than 24 distinct handles: ANT ranks before cap, other families preserve discovery order.
        let handles = (0..<30).map { _ in Endpoint() }
        let links = handles.enumerated().map { Plan.Link(priority: 29 - $0.offset, writer: w, reader: $0.element) }
        for rank in [false, true] {
            plan.begin(serviceCount: 1)
            plan.collect(links, rankAcrossServices: rank)
            precondition(plan.finishService(rankAcrossServices: rank))
            precondition(plan.count == 24)
            for i in 0..<24 {
                precondition(plan.advance()?.reader === handles[rank ? 29 - i : i])
                precondition(plan.position == i + 1)
            }
            precondition(!plan.hasNext)
        }
        plan.begin(serviceCount: 1)
        precondition(plan.active == nil && plan.position == 0)
        precondition(plan.finishService(rankAcrossServices: false) && plan.advance() == nil)
        print("PASS: actual GATT plan identity dedup, completion, ranking, cap, active endpoint and reset")
    }
}
''')
    subprocess.run(['swiftc','-swift-version','5',str(source),str(temp/'Main.swift'),'-o',str(temp/'test')],check=True)
    subprocess.run([str(temp/'test')],check=True)
