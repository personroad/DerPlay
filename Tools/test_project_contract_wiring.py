#!/usr/bin/env python3
from pathlib import Path
import re, json, subprocess
from carwithin_source_unit import load_engine_sources, all_engine_sources, local_source_lock

root = Path(__file__).resolve().parents[1]
project = (root / "TDSCarKit.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
assert "relativePath = Modules/DerPlayIntegrationContracts;" in project
assert "productName = DerPlayIntegrationContracts;" in project
assert 'path = "App/DerPlay/Adapters/DerPlayProjectionModeAdapter.swift"' in project
assert (root / "Modules/DerPlayIntegrationContracts/Package.swift").is_file()
print("PASS: local contract package is linked into the iOS app target")
print("PASS: app-owned mode adapter is included in generated Xcode sources")

assert "relativePath = Modules/DerPlayAutomotiveEasyConn;" in project
assert "productName = DerPlayAutomotiveEasyConn;" in project
assert (root / "Modules/DerPlayAutomotiveEasyConn/Package.swift").is_file()
print("PASS: DerPlay Automotive EasyConn adapter package is linked into the iOS app target")

assert "relativePath = Modules/DerPlayVehicleProfiles;" in project
assert "productName = DerPlayVehicleProfiles;" in project
assert (root / "Modules/DerPlayVehicleProfiles/Package.swift").is_file()
print("PASS: DerPlay vehicle profile registry package is linked into the iOS app target")

assert "relativePath = Modules/DerPlayReceiverSupport;" in project
assert "productName = DerPlayReceiverSupport;" in project
assert (root / "Modules/DerPlayReceiverSupport/Package.swift").is_file()
print("PASS: DerPlay receiver support package is linked into the iOS app target")

assert "relativePath = Modules/DerPlayCarWithinTransport;" in project
assert "productName = DerPlayCarWithinTransport;" in project
assert (root / "Modules/DerPlayCarWithinTransport/Package.swift").is_file()
print("PASS: separate CarWithin Apple control listener package is linked into the iOS app target")

assert 'path = "Engines/CarWithin/Source/CarWithinControlSession.swift"' in project
file_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXFileReference;[^\n]*path = "Engines/CarWithin/Source/CarWithinControlSession.swift";', project).group(1)
build_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXBuildFile; fileRef = ' + file_ref + r';', project).group(1)
assert any(build_ref in phase for phase in re.findall(r'isa = PBXSourcesBuildPhase;[^\n]*', project))
print("PASS: concrete CarWithin control-session adapter is in the App target")

assert "relativePath = Modules/DerPlayBLETransport;" in project
assert "productName = DerPlayBLETransport;" in project
assert (root / "Modules/DerPlayBLETransport/Package.swift").is_file()
print("PASS: independent BLE central transport package is linked into the iOS app target")

assert 'path = "App/DerPlay/Adapters/ReceiverOutputResources.swift"' in project
print('PASS: concrete output assembly in generated App sources')

assert 'path = "Engines/CarWithin/Source/CarWithinEngine.swift"' in project
file_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXFileReference;[^\n]*path = "Engines/CarWithin/Source/CarWithinEngine.swift";', project).group(1)
build_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXBuildFile; fileRef = ' + file_ref + r';', project).group(1)
assert any(build_ref in phase for phase in re.findall(r'isa = PBXSourcesBuildPhase;[^\n]*', project))
print("PASS: coarse CarWithin engine is in actual App sources")

file_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXFileReference;[^\n]*path = "App/DerPlay/Adapters/ReceiverAppHost.swift";', project).group(1)
build_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXBuildFile; fileRef = ' + file_ref + r';', project).group(1)
assert any(build_ref in phase for phase in re.findall(r'isa = PBXSourcesBuildPhase;[^\n]*', project))
print("PASS: source-selection composition root is in actual App sources")

# Same App target, source-exclusion acceptance invocation. Shared primitives and
# transport packages remain; this is not a full binary exclusion or launch claim.
receiver=(root/'App/NativeReceiver.swift').read_text()
ports=(root/'App/DerPlay/Adapters/ReceiverProjectionSource.swift').read_text()
composition=(root/'App/DerPlay/Adapters/ReceiverAppHost.swift').read_text()
assert all(t not in receiver for t in ('CarWithinEngine','CarWithinControlSession','CarPlayMediaSession'))
assert 'ReceiverProjectionEngine: DerPlayProvider' in ports and 'ReceiverMediaSession: ProjectionInputEndpoint' in ports
factory=(root/'Engines/CarWithin/Adapter/CarWithinHostFactory.swift').read_text()
entry=(root/'Engines/CarWithin/Adapter/CarWithinProviderEntry.swift').read_text()
info_entry=(root/'Engines/CarWithin/Adapter/CarWithinInfoEntry.swift').read_text()
info_host=(root/'Engines/CarWithin/Adapter/CarPlayInfoHostAdapter.swift').read_text()
assert 'CarWithinProviderEntry.make(' in factory and 'ReceiverProjectionSource(CarWithinEngine(' in entry
assert not re.search(r'\bCarWithinEngine\(', factory) and 'CarPlayInfo.' not in factory + info_host
assert 'CarWithinInfoEntry.build(' in info_host and 'CarPlayInfo.build(' in info_entry
assert 'public protocol ReceiverProjectionEngine' in ports and 'public final class ReceiverProjectionSource' in ports
assert '#if DERPLAY_EXCLUDE_LOCAL_ENGINE' in composition
assert 'CarWithinEngine(' not in composition and 'CarPlayInfo.' not in composition
assert 'static func makeReceiver(sourceFactory: NativeReceiver.SourceFactory?) -> NativeReceiver' in composition
assert 'NativeReceiver(sourceFactory: sourceFactory)' in composition
assert '#if DERPLAY_EXCLUDE_LOCAL_ENGINE\n        return makeReceiver(sourceFactory: nil)' in composition
assert 'NativeReceiver(sourceFactory: sourceFactory)' in composition
assert 'path = "App/DerPlay/Adapters/ReceiverProjectionSource.swift"' in project
build=(root/'Tools/build_engine_absent_host.sh').read_text()
assert 'EXCLUDED_SOURCE_FILE_NAMES=$excluded' in build and 'carwithin_source_unit.py' in build
manifest=load_engine_sources(root)
assert manifest['providerSources'] and all(p.startswith('Engines/CarWithin/Source/') for p in manifest['providerSources'])
assert manifest['hostAdapters'] and all(p.startswith('Engines/CarWithin/Adapter/') for p in manifest['hostAdapters'])
assert not set(manifest['providerSources']) & set(manifest['hostAdapters'])
revision=json.loads((root/'Engines/CarWithin/Revision.json').read_text())
lock=json.loads((root/'Engines/CarWithin/Version.lock.json').read_text())
assert revision['revisionID']
assert revision['providerUnitSHA256'] == lock['providerUnitSHA256']
assert revision['adapterUnitSHA256'] == lock['adapterUnitSHA256'] == local_source_lock(root)['adapterUnitSHA256']
provider_output=subprocess.check_output(['python3', str(root/'Tools/carwithin_source_unit.py'), '--implementation-files'], text=True).splitlines()
excluded_output=subprocess.check_output(['python3', str(root/'Tools/carwithin_source_unit.py'), '--excluded-names'], text=True).split()
assert provider_output == manifest['providerSources'] and excluded_output == [Path(p).name for p in all_engine_sources(manifest)] and len(excluded_output) == len(all_engine_sources(manifest))
revision_tool=(root/'Tools/carwithin_engine_revisions.py').read_text()
assert all(token in revision_tool for token in ('def apply_candidate(', 'def rollback_revision(', 'def record_local_revision(', 'hostAdapters', 'latestReviewed', 'originSHA256'))
for source in [*manifest['providerSources'], *manifest['hostAdapters']]:
    assert f'path = "{source}"' in project, source
    ref=re.search(r'([0-9A-F]{24}) = \{ isa = PBXFileReference;[^\n]*path = '+re.escape(f'"{source}"')+r';', project).group(1)
    member=re.search(r'([0-9A-F]{24}) = \{ isa = PBXBuildFile; fileRef = '+ref+r';', project).group(1)
    assert any(member in phase for phase in re.findall(r'isa = PBXSourcesBuildPhase;[^\n]*', project)), source
assert 'DERPLAY_EXCLUDE_LOCAL_ENGINE' in build and 'CODE_SIGNING_ALLOWED=NO' in build
print('PASS: actual host-facing source/session/media boundary, production source inclusion and explicit engine-absent source exclusion invocation')

launch=(root/'Tools/launch_engine_absent_host.sh').read_text()
scene=(root/'App/AppDelegate.swift').read_text()
workflow=(root/'.github/workflows/architecture-boundaries.yml').read_text()
assert 'build_engine_absent_host.sh' in launch and 'simctl create' in launch and 'simctl install "$udid"' in launch and 'simctl launch "$udid"' in launch and 'simctl delete "$udid"' in launch
assert 'DerPlayEngineAbsentReady.txt' in launch and 'DerPlayEngineAbsentReady.txt' in scene and '!receiver.hasProjectionSource' in scene and 'controller.view.window === window' in scene
collector=(root/'Tools/collect_apple_acceptance.sh').read_text()
assert 'collect_apple_acceptance.sh' in workflow and 'launch_engine_absent_host.sh --built-app' in collector
assert 'uses: ./.github/workflows/architecture-boundaries.yml' in (root/'.github/workflows/ios-build.yml').read_text()
assert 'workflow_call:' in workflow and 'timeout-minutes: 60' in workflow
assert 'controller.engineAbsentPresentationReady' in scene
assert r'projection=unavailable\nautostart=disabled\n' in scene and r'projection=unavailable\nautostart=disabled\n' in launch
controller=(root/'App/ReceiverViewController.swift').read_text()
assert 'ReceiverAppHost.supportsProjection(mode: modeControl.selectedSegmentIndex, hasLocalSource: receiver.hasProjectionSource)' in controller
assert 'guard projectionAvailable else' in controller
assert 'startButton.isEnabled = projectionAvailable && !derPlayIdentityImporting' in controller
assert 'let needsCertificate = self.projectionAvailable &&' in controller
assert 'private func ensureInstrumentAutoStartTimer() {\n        guard receiver.hasProjectionSource,' in controller
assert 'private func probeInstrumentAutoStart() {\n        guard receiver.hasProjectionSource else { return }' in controller
assert 'private func probeAutomotiveAutoStart() {\n        guard receiver.hasProjectionSource,' in controller
assert '!receiver.hasProjectionSource && !outputMode.usesInstrumentWiFi' in controller
print('PASS: actual source-excluded scene marker and disposable simulator acceptance invocation (not executed by this source check)')

# The actual coarse BMS port is built in the product target, not merely a file reference.
bms_ref = re.search(r'([0-9A-F]{24}) = \{ isa = PBXFileReference;[^\n]*path = "App/DerPlay/Adapters/ReceiverBMSProvider.swift";', project).group(1)
bms_build = re.search(r'([0-9A-F]{24}) = \{ isa = PBXBuildFile; fileRef = '+bms_ref+r';', project).group(1)
assert any(bms_build in phase for phase in re.findall(r'isa = PBXSourcesBuildPhase;[^\n]*files = \(([^)]*)\)', project))
print('PASS: coarse BMS provider linked in actual source build phase')
