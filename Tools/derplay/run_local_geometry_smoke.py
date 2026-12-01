#!/usr/bin/env python3
"""Compile the actual pure evidence type from the UIKit controller on any Swift host."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root/'App/ReceiverViewController.swift').read_text()
marker = 'struct LocalPhoneGeometryEvidence: Codable, Equatable {'
assert source.count(marker) == 1
protocol_source = (root/'App/CarPlayInfo.swift').read_text()
protocol_marker = 'struct LocalProtocolSafeArea: Equatable {'
assert protocol_source.count(protocol_marker) == 1
protocol_type = protocol_source[protocol_source.index(protocol_marker):]
with tempfile.TemporaryDirectory(prefix='derplay-r241-') as tmp:
    pure = Path(tmp)/'LocalPhoneGeometryEvidence.swift'
    pure.write_text('import Foundation\n' + source[source.index(marker):] + '\n' + protocol_type)
    executable = Path(tmp)/'local-geometry-smoke'
    subprocess.run(['swiftc','-swift-version','5',str(pure),str(root/'DerPlay/Extensions/DisplayGeometry.swift'),str(root/'Tools/derplay/LocalPhoneGeometrySmoke.swift'),'-o',str(executable)],check=True)
    subprocess.run([str(executable)],check=True)
