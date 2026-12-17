#!/usr/bin/env python3
"""Generate an Xcode project with the local EasyConn core package for the native iPad/Catalyst app."""
import pathlib, hashlib, json, os, plistlib, subprocess, argparse
from native_link_membership import partition_native_sources
from carwithin_source_unit import load_engine_sources
root = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--native-link', choices=['bundled', 'absent', 'prebuilt'], help='Generate a separate experimental native-link project; never overwrite the source-linked project')
parser.add_argument('--abi-evolution-trial', action='store_true', help='Isolated bundled native ABI trial only; never use as the normal delivery project')
parser.add_argument('--native-frameworks', type=pathlib.Path, help='Directory containing the two independently built native frameworks (prebuilt mode only)')
args = parser.parse_args()
if args.abi_evolution_trial and args.native_link != 'bundled':
    parser.error('--abi-evolution-trial requires the bundled trial project')
prebuilt = args.native_link == 'prebuilt'
if prebuilt != (args.native_frameworks is not None):
    parser.error('--native-frameworks is required in prebuilt mode and forbidden otherwise')
framework_dir = args.native_frameworks.resolve() if prebuilt else None
if prebuilt:
    for name in ('DerPlayNativeBoundary', 'CarWithinNativeUnit'):
        framework = framework_dir / (name + '.framework')
        if not (framework / name).is_file() or not (framework / 'Modules' / (name + '.swiftmodule')).is_dir():
            parser.error('Missing compiled binary or Swift module: ' + str(framework))
native = args.native_link is not None
engine_present = args.native_link in ('bundled', 'prebuilt')
project = root / ({'bundled': 'TDSCarKit-NativeCandidate.xcodeproj', 'absent': 'TDSCarKit-NativeAbsent.xcodeproj', 'prebuilt': 'TDSCarKit-NativePrebuilt.xcodeproj'}.get(args.native_link, 'TDSCarKit.xcodeproj'))
project.mkdir(exist_ok=True)
# Keep local signing choices when regenerating an existing project. Explicit environment
# overrides also allow fresh checkouts to be configured without editing generated files.
local_settings = {}
existing = root / 'TDSCarKit.xcodeproj/project.pbxproj'
if existing.exists():
    converted = subprocess.run(['plutil', '-convert', 'xml1', '-o', '-', str(existing)],
                               check=True, capture_output=True)
    previous = plistlib.loads(converted.stdout)['objects']
    for item in previous.values():
        if item.get('isa') == 'PBXNativeTarget' and item.get('name') == 'TDSCarKit':
            configs = previous[item['buildConfigurationList']]['buildConfigurations']
            local_settings = {previous[key]['name']: previous[key]['buildSettings'] for key in configs}
            break
def uid(name): return hashlib.sha1(name.encode()).hexdigest()[:24].upper()
def q(value): return json.dumps(str(value))
objects = []
def add(key, value): objects.append(f'{uid(key)} = {{ {value} }};'); return uid(key)
sources = sorted([*root.glob('App/*.swift'), *(root / 'App/DerPlay').rglob('*.swift'), *root.glob('App/*.m'), *root.glob('App/*.c'), *(root / 'Sources/TDSCarKitCore').rglob('*.swift'), *root.glob('Sources/CTDSCarKitCrypto/*.c')])
engine_manifest = load_engine_sources(root)
sources = sorted([*sources, *(root / p for p in [*engine_manifest['providerSources'], *engine_manifest['hostAdapters']])])
assert len(sources) == len(set(sources)) and all(p.is_file() for p in sources)
refs = []; builds = []
shared_builds = []; engine_builds = []
if native:
    groups = partition_native_sources(root, sources, engine_manifest, engine_present)
    # The binary-only host retains the two product adapters, but cannot
    # rebuild or even reference the implementation/shared source targets.
    if prebuilt:
        groups['shared'] = set()
        groups['engine'] = set()
    sources = sorted(set().union(*groups.values()))
else:
    groups = {'app': set(sources), 'shared': set(), 'engine': set()}
carlink_config = add('ref:App/CarLinkDirect.xcconfig', 'isa = PBXFileReference; lastKnownFileType = text.xcconfig; path = App/CarLinkDirect.xcconfig; sourceTree = "<group>";')
refs.append(carlink_config)
for path in sources:
    relative = str(path.relative_to(root))
    filetype = {'.c':'sourcecode.c.c', '.m':'sourcecode.c.objc', '.swift':'sourcecode.swift'}[path.suffix]
    ref = add('ref:'+relative, f'isa = PBXFileReference; lastKnownFileType = {filetype}; path = {q(relative)}; sourceTree = "<group>";')
    refs.append(ref)
    for role, phase in (('app', builds), ('shared', shared_builds), ('engine', engine_builds)):
        if path in groups[role]:
            key = 'build:' if role == 'app' else role + '-build:'
            phase.append(add(key+relative, f'isa = PBXBuildFile; fileRef = {ref};'))
assets = add('assets', 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = App/Assets.xcassets; sourceTree = "<group>";')
refs.append(assets)
asset_resource = add('assets-build', f'isa = PBXBuildFile; fileRef = {assets};')
resource_builds = [asset_resource]
# Localized app strings and privacy prompts.
localization_path = 'App/Localization/Localizable.xcstrings'
localization_ref = add('ref:'+localization_path, f'isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = {q(localization_path)}; sourceTree = "<group>";')
refs.append(localization_ref)
resource_builds.append(add('build:'+localization_path, f'isa = PBXBuildFile; fileRef = {localization_ref};'))
privacy_children = []
for language in ['en', 'zh-Hans']:
    path = f'App/Localization/{language}.lproj/InfoPlist.strings'
    privacy_children.append(add('ref:'+path, f'isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = {q(language)}; path = {q(path)}; sourceTree = "<group>";'))
privacy_group = add('privacy-localizations', f'isa = PBXVariantGroup; children = ({",".join(privacy_children)},); name = InfoPlist.strings; sourceTree = "<group>";')
refs.append(privacy_group)
resource_builds.append(add('privacy-build', f'isa = PBXBuildFile; fileRef = {privacy_group};'))
for license_path in ['App/KCP-LICENSE.txt', 'App/ANTBMS-LICENSE.txt', 'App/YANYANG-BMS-LICENSE.txt', 'App/MOTO-HUB-LICENSE.txt', 'App/maibms-MIT.txt', 'App/DL-BMS-LICENSE.txt', 'LICENSES/KoveMirror-MIT.txt']:
    license_ref = add('ref:'+license_path, f'isa = PBXFileReference; lastKnownFileType = text; path = {q(license_path)}; sourceTree = "<group>";')
    refs.append(license_ref)
    resource_builds.append(add('build:'+license_path, f'isa = PBXBuildFile; fileRef = {license_ref};'))
receiver_path = 'App/Localization/Receiver.en.html'
receiver_ref = add('ref:'+receiver_path, f'isa = PBXFileReference; lastKnownFileType = text.html; path = {q(receiver_path)}; sourceTree = "<group>";')
refs.append(receiver_ref)
resource_builds.append(add('build:'+receiver_path, f'isa = PBXBuildFile; fileRef = {receiver_ref};'))
# Shared supporter snapshot and offline payment codes.
for path in sorted(root.glob('App/Support/*')):
    relative = str(path.relative_to(root))
    filetype = 'text.json' if path.suffix == '.json' else 'image.png'
    ref = add('ref:'+relative, f'isa = PBXFileReference; lastKnownFileType = {filetype}; path = {q(relative)}; sourceTree = "<group>";')
    refs.append(ref)
    resource_builds.append(add('build:'+relative, f'isa = PBXBuildFile; fileRef = {ref};'))
# Bundle any staged MFi identity files at the app bundle root so the app can load them directly.
for path in sorted(root.glob('App/BundledIdentity/*')):
    relative = str(path.relative_to(root))
    ref = add('ref:'+relative, f'isa = PBXFileReference; lastKnownFileType = file; path = {q(relative)}; sourceTree = "<group>";')
    refs.append(ref)
    resource_builds.append(add('build:'+relative, f'isa = PBXBuildFile; fileRef = {ref};'))
product = add('product', 'isa = PBXFileReference; explicitFileType = wrapper.application; path = TDSCarKit.app; sourceTree = BUILT_PRODUCTS_DIR;')
widget_product = add('widget-product', 'isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; path = ProjectionWidget.appex; sourceTree = BUILT_PRODUCTS_DIR;')
widget_path = 'ProjectionWidget/ProjectionWidget.swift'
widget_ref = add('ref:'+widget_path, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q(widget_path)}; sourceTree = "<group>";')
refs.append(widget_ref)
widget_builds = [
    add('widget-build:'+widget_path, f'isa = PBXBuildFile; fileRef = {widget_ref};'),
    add('widget-build:App/ProjectionActivity.swift', f'isa = PBXBuildFile; fileRef = {uid("ref:App/ProjectionActivity.swift")};'),
]
widget_loc_path = 'ProjectionWidget/Localizable.xcstrings'
widget_loc = add('ref:'+widget_loc_path, f'isa = PBXFileReference; lastKnownFileType = text.json.xcstrings; path = {q(widget_loc_path)}; sourceTree = "<group>";')
refs.append(widget_loc)
widget_resources = add('widget-loc-build', f'isa = PBXBuildFile; fileRef = {widget_loc};')
add('widget-resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({widget_resources},); runOnlyForDeploymentPostprocessing = 0;')
add('widget-sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(widget_builds)},); runOnlyForDeploymentPostprocessing = 0;')
widget_embed = add('widget-embed', f'isa = PBXBuildFile; fileRef = {widget_product}; settings = {{ ATTRIBUTES = (RemoveHeadersOnCopy, ); }};')
add('embed-extensions', f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 13; files = ({widget_embed},); name = "Embed App Extensions"; runOnlyForDeploymentPostprocessing = 0;')
add('widget-proxy', f'isa = PBXContainerItemProxy; containerPortal = {uid("project")}; proxyType = 1; remoteGlobalIDString = {uid("widget-target")}; remoteInfo = ProjectionWidget;')
add('widget-dependency', f'isa = PBXTargetDependency; target = {uid("widget-target")}; targetProxy = {uid("widget-proxy")};')
native_products = []
native_headers = {}
if native:
    for role, name in [('shared', 'DerPlayNativeBoundary')] + ([('engine','CarWithinNativeUnit')] if engine_present else []):
        if prebuilt:
            ref = add('native-'+role+'-product', f'isa = PBXFileReference; explicitFileType = wrapper.framework; name = {name}.framework; path = {q(framework_dir / (name + ".framework"))}; sourceTree = "<absolute>";')
            refs.append(ref)
            continue
        rel = 'Native/FrameworkHeaders/'+name+'.h'
        ref = add('ref:'+rel, f'isa = PBXFileReference; lastKnownFileType = sourcecode.c.h; path = {q(rel)}; sourceTree = "<group>";')
        refs.append(ref)
        native_headers[role] = add('native-'+role+'-header-build', f'isa = PBXBuildFile; fileRef = {ref}; settings = {{ ATTRIBUTES = (Public, ); }};')
        native_products.append(add('native-'+role+'-product', f'isa = PBXFileReference; explicitFileType = wrapper.framework; path = {name}.framework; sourceTree = BUILT_PRODUCTS_DIR;'))
products = add('products', f'isa = PBXGroup; name = Products; children = ({",".join([product,widget_product,*native_products])},); sourceTree = "<group>";')
add('group', f'isa = PBXGroup; children = ({",".join(refs + [products])},); sourceTree = "<group>";')
add('sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(builds)},); runOnlyForDeploymentPostprocessing = 0;')
add('resources', f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(resource_builds)},); runOnlyForDeploymentPostprocessing = 0;')
package_ref = add('easyconn-package', 'isa = XCLocalSwiftPackageReference; relativePath = Vendor/OpenCfMotoKit;')
package_product = add('easyconn-product', f'isa = XCSwiftPackageProductDependency; package = {package_ref}; productName = OpenCfMotoCore;')
package_build = add('easyconn-build', f'isa = PBXBuildFile; productRef = {package_product};')
contracts_package_ref = add('derplay-contracts-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayIntegrationContracts;')
contracts_product = add('derplay-contracts-product', f'isa = XCSwiftPackageProductDependency; package = {contracts_package_ref}; productName = DerPlayIntegrationContracts;')
contracts_build = add('derplay-contracts-build', f'isa = PBXBuildFile; productRef = {contracts_product};')
automotive_package_ref = add('derplay-automotive-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayAutomotiveEasyConn;')
automotive_product = add('derplay-automotive-product', f'isa = XCSwiftPackageProductDependency; package = {automotive_package_ref}; productName = DerPlayAutomotiveEasyConn;')
automotive_build = add('derplay-automotive-build', f'isa = PBXBuildFile; productRef = {automotive_product};')
vehicle_profiles_package_ref = add('derplay-vehicle-profiles-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayVehicleProfiles;')
vehicle_profiles_product = add('derplay-vehicle-profiles-product', f'isa = XCSwiftPackageProductDependency; package = {vehicle_profiles_package_ref}; productName = DerPlayVehicleProfiles;')
vehicle_profiles_build = add('derplay-vehicle-profiles-build', f'isa = PBXBuildFile; productRef = {vehicle_profiles_product};')
receiver_support_package_ref = add('derplay-receiver-support-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayReceiverSupport;')
receiver_support_product = add('derplay-receiver-support-product', f'isa = XCSwiftPackageProductDependency; package = {receiver_support_package_ref}; productName = DerPlayReceiverSupport;')
receiver_support_build = add('derplay-receiver-support-build', f'isa = PBXBuildFile; productRef = {receiver_support_product};')
core_package_ref = add('derplay-core-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayCore;')
core_product = add('derplay-core-product', f'isa = XCSwiftPackageProductDependency; package = {core_package_ref}; productName = DerPlayCore;')
core_build = add('derplay-core-build', f'isa = PBXBuildFile; productRef = {core_product};')
transport_package_ref = add('derplay-carwithin-transport-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayCarWithinTransport;')
transport_product = add('derplay-carwithin-transport-product', f'isa = XCSwiftPackageProductDependency; package = {transport_package_ref}; productName = DerPlayCarWithinTransport;')
transport_build = add('derplay-carwithin-transport-build', f'isa = PBXBuildFile; productRef = {transport_product};')
ble_package_ref = add('derplay-ble-transport-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayBLETransport;')
ble_product = add('derplay-ble-transport-product', f'isa = XCSwiftPackageProductDependency; package = {ble_package_ref}; productName = DerPlayBLETransport;')
ble_build = add('derplay-ble-transport-build', f'isa = PBXBuildFile; productRef = {ble_product};')
kove_wire_ref = add('derplay-kove-wire-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayKoveProtocol;')
kove_wire_product = add('derplay-kove-wire-product', f'isa = XCSwiftPackageProductDependency; package = {kove_wire_ref}; productName = DerPlayKoveProtocol;')
kove_wire_build = add('derplay-kove-wire-build', f'isa = PBXBuildFile; productRef = {kove_wire_product};')
kove_transport_ref = add('derplay-kove-transport-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayKoveTransport;')
kove_transport_product = add('derplay-kove-transport-product', f'isa = XCSwiftPackageProductDependency; package = {kove_transport_ref}; productName = DerPlayKoveTransport;')
kove_transport_build = add('derplay-kove-transport-build', f'isa = PBXBuildFile; productRef = {kove_transport_product};')
ninebot_wire_ref = add('ninebot_wire-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayNinebotProtocol;')
ninebot_wire_product = add('ninebot_wire-product', f'isa = XCSwiftPackageProductDependency; package = {ninebot_wire_ref}; productName = DerPlayNinebotProtocol;')
ninebot_wire_build = add('ninebot_wire-build', f'isa = PBXBuildFile; productRef = {ninebot_wire_product};')
bms_credentials_ref = add('bms_credentials-package', 'isa = XCLocalSwiftPackageReference; relativePath = Modules/DerPlayBMSCredentials;')
bms_credentials_product = add('bms_credentials-product', f'isa = XCSwiftPackageProductDependency; package = {bms_credentials_ref}; productName = DerPlayBMSCredentials;')
bms_credentials_build = add('bms_credentials-build', f'isa = PBXBuildFile; productRef = {bms_credentials_product};')
app_package_products = [package_product, contracts_product, automotive_product, vehicle_profiles_product, receiver_support_product, core_product, ble_product, kove_wire_product, kove_transport_product, ninebot_wire_product, bms_credentials_product]
app_frameworks = [package_build, contracts_build, automotive_build, vehicle_profiles_build, receiver_support_build, core_build, ble_build, kove_wire_build, kove_transport_build, ninebot_wire_build, bms_credentials_build]
app_phases = [uid('sources'), uid('frameworks'), uid('resources'), uid('embed-extensions')]
app_dependencies = [uid('widget-dependency')]
project_targets = [uid('target'), uid('widget-target')]
if not native:
    app_frameworks.insert(6, transport_build)
    app_package_products.insert(6, transport_product)
else:
    def native_dependency(owner, dependency, name):
        proxy = add(owner+'-to-'+dependency+'-proxy', f'isa = PBXContainerItemProxy; containerPortal = {uid("project")}; proxyType = 1; remoteGlobalIDString = {uid(dependency)}; remoteInfo = {name};')
        return add(owner+'-to-'+dependency+'-dependency', f'isa = PBXTargetDependency; target = {uid(dependency)}; targetProxy = {proxy};')

    def native_target(role, name, source_builds, products, linked, dependencies):
        key = 'native-'+role
        add(key+'-sources', f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(source_builds)},); runOnlyForDeploymentPostprocessing = 0;')
        add(key+'-headers', f'isa = PBXHeadersBuildPhase; buildActionMask = 2147483647; files = ({native_headers[role]},); runOnlyForDeploymentPostprocessing = 0;')
        add(key+'-frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({",".join(linked)},); runOnlyForDeploymentPostprocessing = 0;')
        configs = []
        for configuration in ['Debug', 'Release']:
            settings = {
                'PRODUCT_NAME': name, 'PRODUCT_MODULE_NAME': name,
                'PRODUCT_BUNDLE_IDENTIFIER': 'com.personroad.derplay.'+name,
                'DEFINES_MODULE': 'YES', 'GENERATE_INFOPLIST_FILE': 'YES', 'SWIFT_INSTALL_OBJC_HEADER': 'NO',
                'DYLIB_INSTALL_NAME_BASE': '@rpath',
                'MACH_O_TYPE': 'mh_dylib', 'SKIP_INSTALL': 'YES', 'SWIFT_VERSION': '5.0',
                'SDKROOT': 'iphoneos', 'IPHONEOS_DEPLOYMENT_TARGET': '16.0',
                'MACOSX_DEPLOYMENT_TARGET': '13.3', 'SUPPORTED_PLATFORMS': 'iphoneos iphonesimulator macosx',
                'SUPPORTS_MACCATALYST': 'YES', 'CLANG_ENABLE_MODULES': 'YES',
                'SWIFT_OPTIMIZATION_LEVEL': '-O', 'SWIFT_ACTIVE_COMPILATION_CONDITIONS': 'DERPLAY_NATIVE_LINKED' + (' DEBUG' if configuration == 'Debug' else ''),
                'LD_RUNPATH_SEARCH_PATHS': '$(inherited) @loader_path/.. @executable_path/Frameworks',
                'HEADER_SEARCH_PATHS': '$(SRCROOT)/Sources/CTDSCarKitCrypto/include',
                'SWIFT_INCLUDE_PATHS': '$(SRCROOT)/Native/CarWithinSharedCrypto',
                'GCC_SYMBOLS_PRIVATE_EXTERN': 'NO', 'ENABLE_DEBUG_DYLIB': 'NO',
                'CODE_SIGN_STYLE': 'Automatic',
                'DEVELOPMENT_TEAM': os.environ.get('TDS_DEVELOPMENT_TEAM', local_settings.get(configuration, {}).get('DEVELOPMENT_TEAM', '')),
            }
            if role == 'engine' or (role == 'shared' and args.abi_evolution_trial):
                # Hide internal transport/crypto imports from the host module.
                # Shared SDK/native context must still match exactly.
                settings['BUILD_LIBRARY_FOR_DISTRIBUTION'] = 'YES'
            configs.append(add(key+'-'+configuration, f'isa = XCBuildConfiguration; name = {configuration}; buildSettings = {{' + ' '.join(f'{k} = {q(v)};' for k,v in settings.items()) + '};'))
        add(key+'-configs', f'isa = XCConfigurationList; buildConfigurations = ({",".join(configs)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
        target = add(key+'-target', f'isa = PBXNativeTarget; name = {name}; productName = {name}; productReference = {uid(key+"-product")}; productType = "com.apple.product-type.framework"; packageProductDependencies = ({",".join(products)},); buildConfigurationList = {uid(key+"-configs")}; buildPhases = ({uid(key+"-headers")},{uid(key+"-sources")},{uid(key+"-frameworks")},); buildRules = (); dependencies = ({",".join(dependencies)}{"," if dependencies else ""});')
        project_targets.append(target)

    # Native types and audio state have one dynamic owner shared by App and engine.
    if not prebuilt:
        shared_contracts_product = add('native-shared-contracts-product', f'isa = XCSwiftPackageProductDependency; package = {contracts_package_ref}; productName = DerPlayIntegrationContracts;')
        shared_contracts_build = add('native-shared-contracts-build', f'isa = PBXBuildFile; productRef = {shared_contracts_product};')
        native_target('shared', 'DerPlayNativeBoundary', shared_builds, [shared_contracts_product], [shared_contracts_build], [])
    # SwiftPM builds this dynamic product in PackageFrameworks, but the
    # package product link alone does not embed it in the app (Build135 CI).
    # Copy the actual built product once, alongside the two native owners.
    sdk_ref = add('native-sdk-embed-ref', 'isa = PBXFileReference; explicitFileType = wrapper.framework; name = DerPlayIntegrationContracts.framework; path = PackageFrameworks/DerPlayIntegrationContracts.framework; sourceTree = BUILT_PRODUCTS_DIR;')
    embedded = [add('app-native-sdk-embed', f'isa = PBXBuildFile; fileRef = {sdk_ref}; settings = {{ ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); }};')]
    for role, name in [('shared','DerPlayNativeBoundary')] + ([('engine','CarWithinNativeUnit')] if engine_present else []):
        ref = uid('native-'+role+'-product')
        app_frameworks.append(add('app-native-'+role+'-link', f'isa = PBXBuildFile; fileRef = {ref};'))
        embedded.append(add('app-native-'+role+'-embed', f'isa = PBXBuildFile; fileRef = {ref}; settings = {{ ATTRIBUTES = (CodeSignOnCopy, RemoveHeadersOnCopy, ); }};'))
        if not prebuilt:
            app_dependencies.append(native_dependency('target', 'native-'+role+'-target', name))
    if engine_present and not prebuilt:
        shared_link = add('native-engine-shared-link', f'isa = PBXBuildFile; fileRef = {uid("native-shared-product")};')
        engine_contracts_product = add('native-engine-contracts-product', f'isa = XCSwiftPackageProductDependency; package = {contracts_package_ref}; productName = DerPlayIntegrationContracts;')
        engine_contracts = add('native-engine-contracts-build', f'isa = PBXBuildFile; productRef = {engine_contracts_product};')
        engine_transport = add('native-engine-transport-build', f'isa = PBXBuildFile; productRef = {transport_product};')
        native_target('engine', 'CarWithinNativeUnit', engine_builds, [engine_contracts_product, transport_product],
                      [shared_link, engine_contracts, engine_transport], [native_dependency('native-engine-target', 'native-shared-target', 'DerPlayNativeBoundary')])
    app_phases.append(add('embed-native-frameworks', f'isa = PBXCopyFilesBuildPhase; buildActionMask = 2147483647; dstPath = ""; dstSubfolderSpec = 10; files = ({",".join(embedded)},); name = "Embed Native Frameworks"; runOnlyForDeploymentPostprocessing = 0;'))
add('frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({",".join(app_frameworks)},); runOnlyForDeploymentPostprocessing = 0;')
common = {
'PRODUCT_NAME':'TDSCarKit', 'PRODUCT_BUNDLE_IDENTIFIER':'com.personroad.derplay', 'SWIFT_VERSION':'5.0',
'IPHONEOS_DEPLOYMENT_TARGET':'16.0', 'MACOSX_DEPLOYMENT_TARGET':'13.3', 'TARGETED_DEVICE_FAMILY':'1,2',
'SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator macosx', 'SUPPORTS_MACCATALYST':'YES',
'SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD':'YES', 'DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER':'NO',
'INFOPLIST_FILE':'App/Info.plist', 'GENERATE_INFOPLIST_FILE':'NO', 'ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon', 'CODE_SIGN_STYLE':'Automatic', 'CODE_SIGN_ENTITLEMENTS':'$(TDS_WIFI_ENTITLEMENTS)', 'TDS_WIFI_NAME_DETECTION':'NO',
'SWIFT_OBJC_BRIDGING_HEADER':'App/TDSCarKit-Bridging-Header.h',
'HEADER_SEARCH_PATHS':'$(SRCROOT)/Sources/CTDSCarKitCrypto/include', 'CLANG_ENABLE_MODULES':'YES',
'CLANG_ENABLE_OBJC_ARC':'YES',
'ENABLE_DEBUG_DYLIB':'NO', 'ENABLE_USER_SCRIPT_SANDBOXING':'YES', 'ENABLE_APP_SANDBOX':'NO',
'LD_RUNPATH_SEARCH_PATHS':'$(inherited) @executable_path/Frameworks',
}
for scope in ['project','target']:
    configs=[]
    for name in ['Debug','Release']:
        settings = dict(common) if scope=='target' else {'CLANG_ENABLE_MODULES':'YES'}
        if scope=='target':
            for key, environment in [('PRODUCT_BUNDLE_IDENTIFIER', 'TDS_BUNDLE_IDENTIFIER'),
                                     ('DEVELOPMENT_TEAM', 'TDS_DEVELOPMENT_TEAM')]:
                value = os.environ.get(environment, local_settings.get(name, {}).get(key, settings.get(key)))
                if value is not None: settings[key] = value
        base_configuration = ''
        if scope == 'target':
            conditions = 'DEBUG ' if name == 'Debug' else ''
            if native:
                conditions += 'DERPLAY_NATIVE_LINKED ' + ('DERPLAY_NATIVE_ENGINE_PRESENT ' if engine_present else 'DERPLAY_EXCLUDE_LOCAL_ENGINE ')
            if prebuilt:
                settings['FRAMEWORK_SEARCH_PATHS'] = '$(inherited) ' + q(framework_dir)
            settings.update({
                'SWIFT_OPTIMIZATION_LEVEL': '-O', 'DEBUG_INFORMATION_FORMAT': 'dwarf',
                'SWIFT_ACTIVE_COMPILATION_CONDITIONS': conditions + '$(CARLINK_DIRECT_SWIFT_FLAGS)',
                'OTHER_LDFLAGS': '$(inherited) $(CARLINK_DIRECT_LINK_FLAGS)',
            })
            base_configuration = f' baseConfigurationReference = {carlink_config};'
        configs.append(add(scope+name, 'isa = XCBuildConfiguration; name = '+name+';'+base_configuration+' buildSettings = {'+' '.join(f'{k} = {q(v)};' for k,v in settings.items())+'};'))
    add(scope+'configs', f'isa = XCConfigurationList; buildConfigurations = ({",".join(configs)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
with (root / 'App/Info.plist').open('rb') as version_file:
    app_version = plistlib.load(version_file)
widget_configs = []
for name in ['Debug', 'Release']:
    app_id = os.environ.get('TDS_BUNDLE_IDENTIFIER', local_settings.get(name, {}).get('PRODUCT_BUNDLE_IDENTIFIER', common['PRODUCT_BUNDLE_IDENTIFIER']))
    team = os.environ.get('TDS_DEVELOPMENT_TEAM', local_settings.get(name, {}).get('DEVELOPMENT_TEAM', ''))
    settings = {
        'PRODUCT_NAME': 'ProjectionWidget', 'PRODUCT_BUNDLE_IDENTIFIER': app_id + '.ProjectionWidget',
        'SWIFT_VERSION': '5.0', 'SDKROOT': 'iphoneos', 'IPHONEOS_DEPLOYMENT_TARGET': '16.2',
        'MACOSX_DEPLOYMENT_TARGET': '13.3', 'SUPPORTS_MACCATALYST': 'YES',
        'DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER': 'NO', 'TARGETED_DEVICE_FAMILY': '1,2',
        'APPLICATION_EXTENSION_API_ONLY': 'YES', 'CODE_SIGN_STYLE': 'Automatic',
        'DEVELOPMENT_TEAM': team, 'SKIP_INSTALL': 'YES',
        'GENERATE_INFOPLIST_FILE': 'YES', 'INFOPLIST_FILE': 'ProjectionWidget/Info.plist',
        'MARKETING_VERSION': app_version['CFBundleShortVersionString'], 'CURRENT_PROJECT_VERSION': app_version['CFBundleVersion'],
        'LD_RUNPATH_SEARCH_PATHS': '$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
    }
    widget_configs.append(add('widget'+name, f'isa = XCBuildConfiguration; name = {name}; buildSettings = {{' + ' '.join(f'{k} = {q(v)};' for k,v in settings.items()) + '};'))
add('widget-configs', f'isa = XCConfigurationList; buildConfigurations = ({",".join(widget_configs)},); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
add('widget-target', f'isa = PBXNativeTarget; name = ProjectionWidget; productName = ProjectionWidget; productReference = {widget_product}; productType = "com.apple.product-type.app-extension"; buildConfigurationList = {uid("widget-configs")}; buildPhases = ({uid("widget-sources")},{uid("widget-resources")},); buildRules = (); dependencies = ();')
add('target',f'isa = PBXNativeTarget; name = TDSCarKit; productName = TDSCarKit; packageProductDependencies = ({",".join(app_package_products)},); productReference = {product}; productType = "com.apple.product-type.application"; buildConfigurationList = {uid("targetconfigs")}; buildPhases = ({",".join(app_phases)},); buildRules = (); dependencies = ({",".join(app_dependencies)},);')
project_packages = [package_ref, contracts_package_ref, automotive_package_ref, vehicle_profiles_package_ref, receiver_support_package_ref, core_package_ref, ble_package_ref, kove_wire_ref, kove_transport_ref, ninebot_wire_ref, bms_credentials_ref]
if not native or (engine_present and not prebuilt):
    project_packages.insert(6, transport_package_ref)
add('project',f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 1600; }}; buildConfigurationList = {uid("projectconfigs")}; compatibilityVersion = "Xcode 14.0"; developmentRegion = "zh-Hans"; knownRegions = ("zh-Hans", en, Base); mainGroup = {uid("group")}; productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; packageReferences = ({",".join(project_packages)},); targets = ({",".join(project_targets)},);')
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n'+'\n'.join(objects)+f'\n}}; rootObject = {uid("project")}; }}\n')
schemes=project/'xcshareddata/xcschemes';schemes.mkdir(parents=True,exist_ok=True)
reference=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target")}" BuildableName="TDSCarKit.app" BlueprintName="TDSCarKit" ReferencedContainer="container:{project.name}"/>'
(schemes/'TDSCarKit.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{reference}</BuildActionEntry></BuildActionEntries></BuildAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{reference}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>''')
if args.native_link == 'bundled':
    # Explicit framework-only scheme; the app and Widget are not buildables.
    # The engine's actual shared-native target dependency supplies the boundary.
    engine_reference = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("native-engine-target")}" BuildableName="CarWithinNativeUnit.framework" BlueprintName="CarWithinNativeUnit" ReferencedContainer="container:{project.name}"/>'
    (schemes/'CarWithinNativeUnit.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="NO" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{engine_reference}</BuildActionEntry></BuildActionEntries></BuildAction>
<AnalyzeAction buildConfiguration="Release"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="NO"/>
</Scheme>''')
print(project)
