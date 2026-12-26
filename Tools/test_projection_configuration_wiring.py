#!/usr/bin/env python3
"""Verify the active configuration and setting paths use Core, not duplicated policies."""
from pathlib import Path
import subprocess, tempfile
ROOT=Path(__file__).resolve().parents[1]
config=(ROOT/'App/Protocols/CarPlay/Receiver/ReceiverConfiguration.swift').read_text()
controller=(ROOT/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
project=(ROOT/'DerPlay.xcodeproj/project.pbxproj').read_text()
assert 'import DerPlayCore' in config and 'import DerPlayCore' in controller
for token in ('ProjectionConfigurationPolicy.resolutions','ProjectionConfigurationPolicy.aspectRatios',
              'ProjectionConfigurationPolicy.fixedDisplaySize(area:', 'ProjectionConfigurationPolicy.supportsDisplay(width:',
              'ProjectionConfigurationPolicy.wifiIssue(ssid:'):
    assert token in config,token
assert '320...3840' not in config and 'ssid.utf8.count' not in config
for token in ('private let displaySettings = DisplaySettingsStore()', 'displaySettings.save(resolutionIndex:',
              'displaySettings.load(defaultIconWidthMM:', 'displaySettings.applyBrowserDefaultIfNeeded()',
              'DisplayGeometry.fitPreservingRatio('):
    assert token in controller,token
for key in ('displayResolutionIndex','displayAspectRatio','displayMaxFPS','videoCodec','displaySizeMode',
            'widthPhysicalMM','browserPerformance','didApplyBrowserDefaultV3'):
    assert f'forKey: "{key}"' not in controller,key
assert not (ROOT/'App/DerPlay/Models/DisplayGeometry.swift').exists()
assert 'path = "App/DerPlay/Models/DisplayGeometry.swift"' not in project
assert 'productName = DerPlayCore;' in project
with tempfile.TemporaryDirectory() as tmp:
    binary=Path(tmp)/'geometry'
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',
        str(ROOT/'Modules/DerPlayCore/Sources/DerPlayCore/DisplayGeometry.swift'),
        str(ROOT/'Tools/DerPlayOriginalDisplayGeometrySmoke.swift'),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
print('PASS: Core owns active configuration validation, display settings and original ratio-fit algorithm; source wiring verified (Apple App build pending)')
