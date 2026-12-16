"""Build133 candidate: one shared native owner, intact provider, product assembly.
No source copy; the legacy production project remains a separate generator mode.
"""
from pathlib import Path

SHARED_SWIFT = (
    'Sources/TDSCarKitCore/AccessoryIdentity.swift',
    'Sources/TDSCarKitCore/AnnexB.swift',
    'Sources/TDSCarKitCore/Binary.swift',
    'Sources/TDSCarKitCore/Localization.swift',
    'Sources/TDSCarKitCore/VideoCodec.swift',
    'App/ProjectionAudioSession.swift',
    'App/ProjectionDisplayCompatibility.swift',
    'App/DerPlay/Adapters/ReceiverProjectionSource.swift',
)
ENGINE_HELPERS = ('AudioStream.swift', 'MFiSAP.swift', 'PairSetup.swift', 'Pairing.swift', 'RTSP.swift', 'ScreenStream.swift')
ENTRY_NAMES = ('CarWithinProviderEntry.swift', 'CarWithinInfoEntry.swift')


def partition_native_sources(root, sources, manifest, engine_present):
    source_set = set(sources)
    shared = {root / path for path in SHARED_SWIFT}
    shared.update((root / 'Sources/CTDSCarKitCrypto').glob('*.c'))
    private = {root / 'Sources/TDSCarKitCore' / path for path in ENGINE_HELPERS}
    private.update((root / 'Sources/TDSCarKitCore/Vendor/BigInt').rglob('*.swift'))
    entries = {root / p for p in manifest['hostAdapters'] if Path(p).name in ENTRY_NAMES}
    host = {root / p for p in manifest['hostAdapters']} - entries
    provider = {root / p for p in manifest['providerSources']} | entries | private
    if not shared | provider | host <= source_set or shared & provider or len(entries) != 2:
        raise ValueError('native ownership partition does not match actual provider source unit')
    app = source_set - shared - provider
    imports = root / 'Native/CarWithinSharedImports.swift'
    app.add(imports)
    if engine_present:
        provider.add(imports)
    else:
        app -= host
        provider = set()
    assert not shared & (app | provider)
    assert (app & provider) == ({imports} if engine_present else set())
    return {'app': app, 'shared': shared, 'engine': provider}
