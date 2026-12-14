# CarWithin / DerPlay 三方源码边界审计

- 上游共同基线：`CarWithin-base-ffc00a14`
- 待评估上游：`CarWithin-75d6b348`
- 比较对象：共同基线、上游候选快照、当前 DerPlay 工作树。
- 本报告只分类文件所有权和变化，不自动合并或覆盖任何源码。

## 汇总

| 分类 | 文件数 |
|---|---:|
| 仅上游修改 | 51 |
| 仅 DerPlay 修改 | 42 |
| 双方修改，需要审查 | 21 |
| 双方修改后内容一致 | 4 |
| DerPlay 新增文件 | 164 |
| 上游新增文件 | 27 |
| 双方新增同路径文件 | 0 |
| DerPlay 删除、上游未修改 | 0 |
| 上游删除、DerPlay 未修改 | 0 |
| 双方删除 | 0 |
| 未变化 | 622 |

## 需要人工审查的重叠文件

- `App/CfmotoOutput.swift`
- `App/DisplayViewArea.swift`
- `App/EasyConnLegacyBridge.swift`
- `App/Info.plist`
- `App/Localization/Localizable.xcstrings`
- `App/MotorcycleProfile.swift`
- `App/NativeReceiver.swift`
- `App/PxcConnection.swift`
- `App/ReceiverConfiguration.swift`
- `App/ReceiverViewController.swift`
- `App/SameDeviceProbe.swift`
- `App/VideoOutputServer.swift`
- `CHANGELOG.en.md`
- `CHANGELOG.md`
- `README.en.md`
- `README.md`
- `TDSCarKit.xcodeproj/project.pbxproj`
- `Tools/MotorcycleProtocolSmoke.swift`
- `Tools/test_motorcycle.sh`
- `Tools/test_tailing.sh`
- `Tools/test_zeeho62_handshake.sh`

## 仅上游修改

- `App/CarPlayMediaSession.swift`
- `App/EylinkOutput.swift`
- `App/InstrumentVideoCanvas.swift`
- `App/NinebotH264Encoder.swift`
- `App/NinebotOutput.swift`
- `App/SupportViews.swift`
- `App/SupporterDirectory.swift`
- `App/TailingConnection.swift`
- `App/TailingDiscovery.swift`
- `App/TailingProtocol.swift`
- `App/ZeehoOutput.swift`
- `Tools/CfmotoNegotiationSmoke.swift`
- `Tools/Kove450RRSourceSmoke.swift`
- `Tools/Ninebot43Smoke.swift`
- `Tools/SupporterDirectorySmoke.swift`
- `Tools/TailingDiscoverySmoke.swift`
- `Tools/TailingProtocolSmoke.swift`
- `Tools/ZeehoBMSOutputSmoke.swift`
- `Tools/test_tailing_discovery.sh`
- `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkOptions.swift`
- `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkSession.swift`
- `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/MediaChannelHandler.swift`
- `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Video/VideoTypes.swift`
- `Vendor/OpenCfMotoKit/Tests/OpenCfMotoCoreTests/LinkHandlerTests.swift`
- `android/README.en.md`
- `android/README.md`
- `android/THIRD_PARTY_NOTICES.md`
- `android/app/build.gradle.kts`
- `android/app/src/main/AndroidManifest.xml`
- `android/app/src/main/assets/supporters.json`
- `android/app/src/main/java/com/example/carwithin/AndroidUpdates.kt`
- `android/app/src/main/java/com/example/carwithin/CarLifeAudio.kt`
- `android/app/src/main/java/com/example/carwithin/DeviceCatalog.java`
- `android/app/src/main/java/com/example/carwithin/EasyConnBleLink.kt`
- `android/app/src/main/java/com/example/carwithin/InstrumentOutput.kt`
- `android/app/src/main/java/com/example/carwithin/Kove450RRConnection.java`
- `android/app/src/main/java/com/example/carwithin/LocalCarLifeHost.kt`
- `android/app/src/main/java/com/example/carwithin/MainActivity.kt`
- `android/app/src/main/java/com/example/carwithin/MirrorSession.java`
- `android/app/src/main/java/com/example/carwithin/P2pController.java`
- `android/app/src/main/java/com/example/carwithin/ProjectionService.kt`
- `android/app/src/main/java/com/example/carwithin/StreamProfile.java`
- `android/app/src/main/java/com/example/carwithin/SupporterStore.kt`
- `android/app/src/main/java/com/example/carwithin/TailingConnection.java`
- `android/app/src/main/java/com/example/carwithin/vendor/media/H264Decoder.java`
- `android/app/src/test/java/com/example/carwithin/EasyConnBleProtocolTest.kt`
- `android/app/src/test/java/com/example/carwithin/LocalCarLifeHostTest.kt`
- `android/app/src/test/java/com/example/carwithin/PortedInstrumentProfilesTest.kt`
- `docs/benelli-552x.md`
- `docs/dashboards/README.md`
- `docs/凯越450RR曼岛一代-适配与试错记录.md`

## 仅 DerPlay 修改

- `.github/workflows/swift-checks.yml`
- `App/ANTBMSController.swift`
- `App/AccessoryIdentityStore.swift`
- `App/AppDelegate.swift`
- `App/AppReleaseService.swift`
- `App/AppReleaseViews.swift`
- `App/Assets.xcassets/AppIcon.appiconset/AppIcon.png`
- `App/Assets.xcassets/AppIcon.appiconset/Contents.json`
- `App/BMSCardPreviewView.swift`
- `App/BMSOverlay.swift`
- `App/BrowserReceiverPage.swift`
- `App/CarPlayControls.swift`
- `App/CarPlayInfo.swift`
- `App/CarPlayPictureInPicture.swift`
- `App/DebugLogViewerController.swift`
- `App/EasyConnDiscovery.swift`
- `App/H264Surface.swift`
- `App/Localization/Receiver.en.html`
- `App/Localization/en.lproj/InfoPlist.strings`
- `App/Localization/zh-Hans.lproj/InfoPlist.strings`
- `App/NinebotVehicleKeyStore.swift`
- `App/SettingsUI.swift`
- `App/WiFiPresetStore.swift`
- `ProjectionWidget/Info.plist`
- `Sources/TDSCarKitCore/ANTBMSCardConfiguration.swift`
- `THIRD_PARTY_NOTICES.txt`
- `Tests/TDSCarKitCoreTests/ANTBMSCardConfigurationTests.swift`
- `Tools/EasyConnBridgeSmoke.swift`
- `Tools/Kove450RRMediaSmoke.swift`
- `Tools/Kove450RRSmoke.swift`
- `Tools/UpdateSmoke.swift`
- `Tools/generate_project.py`
- `Tools/make_ios_update.py`
- `Tools/test_airplay_hls.sh`
- `Tools/test_easyconn_bridge.sh`
- `Tools/test_kove450rr.sh`
- `Tools/test_kove450rr_media.sh`
- `Tools/test_listener.sh`
- `UPDATE-PROTOCOL.md`
- `Vendor/OpenCfMotoKit/PROVENANCE.md`
- `Vendor/OpenCfMotoKit/Tests/OpenCfMotoCoreTests/LinkEndToEndTests.swift`
- `docs/localization/en/Localizable.xcstrings`

## 双方修改后内容一致

- `Sources/TDSCarKitCore/AnnexB.swift`
- `Sources/TDSCarKitCore/VideoCodec.swift`
- `Sources/TDSCarKitCore/WebSocketFraming.swift`
- `Tests/TDSCarKitCoreTests/ProtocolTests.swift`

## DerPlay 新增文件

- `.github/workflows/architecture-boundaries.yml`
- `.github/workflows/ios-build.yml`
- `AI-Handoff-77-BUILD61-ARCHITECTURE.md`
- `App/Assets.xcassets/AppIcon.appiconset/AppIcon-dark.png`
- `App/Assets.xcassets/DerPlayBrandCarLife.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandCarLife.imageset/logo.png`
- `App/Assets.xcassets/DerPlayBrandCarlink.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandCarlink.imageset/logo.png`
- `App/Assets.xcassets/DerPlayBrandCfmoto.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandCfmoto.imageset/logo.png`
- `App/Assets.xcassets/DerPlayBrandEasyConnection.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandEasyConnection.imageset/logo.png`
- `App/Assets.xcassets/DerPlayBrandNinebot.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandNinebot.imageset/logo.png`
- `App/Assets.xcassets/DerPlayBrandTailing.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandTailing.imageset/logo.png`
- `App/Assets.xcassets/DerPlayBrandZeeho.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayBrandZeeho.imageset/logo.png`
- `App/Assets.xcassets/DerPlayDashboardDay.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardDay.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardMaps.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardMaps.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardMapsNight.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardMapsNight.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardMessages.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardMessages.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardMessagesNight.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardMessagesNight.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardMusic.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardMusic.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardMusicNight.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardMusicNight.imageset/preview.png`
- `App/Assets.xcassets/DerPlayDashboardNight.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayDashboardNight.imageset/preview.png`
- `App/Assets.xcassets/DerPlayVehicleDay.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayVehicleDay.imageset/icon.png`
- `App/Assets.xcassets/DerPlayVehicleNight.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayVehicleNight.imageset/icon.png`
- `App/Assets.xcassets/DerPlayVehicleScooter.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayVehicleScooter.imageset/icon.png`
- `App/Assets.xcassets/DerPlayVehicleScooterNight.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayVehicleScooterNight.imageset/icon.png`
- `App/Assets.xcassets/DerPlayVehicleScooterOEM.imageset/Contents.json`
- `App/Assets.xcassets/DerPlayVehicleScooterOEM.imageset/icon.png`
- `App/AutomotiveHotspot.entitlements`
- `App/AutomotiveHotspotWiFiInfo.entitlements`
- `App/CarPlayVehicleButtonPolicy.swift`
- `App/DerPlay/Adapters/DerPlayAudioCapability.swift`
- `App/DerPlay/Adapters/DerPlayGeometryAdapter.swift`
- `App/DerPlay/Adapters/DerPlayHomeActions.swift`
- `App/DerPlay/Adapters/DerPlayProjectionModeAdapter.swift`
- `App/DerPlay/Adapters/DerPlaySettingsComposer.swift`
- `App/DerPlay/AutomotiveEasyConn/AutomotiveEasyConnAdapter.swift`
- `App/DerPlay/AutomotiveEasyConn/AutomotiveH264Relay.swift`
- `App/DerPlay/Coordinators/DerPlayFullscreenCoordinator.swift`
- `App/DerPlay/Coordinators/DerPlaySettingsCoordinator.swift`
- `App/DerPlay/Coordinators/DerPlayShellCoordinator.swift`
- `App/DerPlay/Models/CarPlayDisplayGeometry.swift`
- `App/DerPlay/Models/CarPlayGeometryEditor.swift`
- `App/DerPlay/Models/CarPlayGeometrySession.swift`
- `App/DerPlay/Models/CarPlayMediaEvidence.swift`
- `App/DerPlay/Models/CarPlayPanePlacement.swift`
- `App/DerPlay/Models/DerPlayPhysicalSafeAreaPolicy.swift`
- `App/DerPlay/Models/DerPlayVideoInteractionPolicy.swift`
- `App/DerPlay/Models/DisplayGeometry.swift`
- `App/DerPlay/Models/FullscreenSafeAreaGeometry.swift`
- `App/DerPlay/Models/ModeRegionGeometry.swift`
- `App/DerPlay/Services/DerPlayAppearanceService.swift`
- `App/DerPlay/Services/DerPlayPhysicalSafeAreaService.swift`
- `App/DerPlay/ViewModels/DerPlayHomeViewModel.swift`
- `App/DerPlay/ViewModels/DerPlayVehiclePresentation.swift`
- `App/DerPlay/Views/CarPlayPaneLayoutEditor.swift`
- `App/DerPlay/Views/DerPlayDockSettingsPage.swift`
- `App/DerPlay/Views/DerPlayGlassUI.swift`
- `App/DerPlay/Views/DerPlayVehicleInformationCard.swift`
- `App/DerPlay/Views/NativeVideoFullscreenController.swift`
- `App/DerPlayDockPosition.swift`
- `App/DerPlayIdentityDER.swift`
- `App/DerPlayIdentityImport.swift`
- `App/OpenCfMotoDashDiscovery.swift`
- `App/OpenCfMotoPxcBridge.swift`
- `Tools/CarPlayVehicleButtonSmoke.swift`
- `Tools/DerPlayAutomotiveMediaSmoke.swift`
- `Tools/DerPlayAutomotiveProfilesSmoke.swift`
- `Tools/DerPlayDockSmoke.swift`
- `Tools/DerPlayHomePresentationSmoke.swift`
- `Tools/DerPlayM2Smoke.swift`
- `Tools/DerPlayMediaEvidenceSmoke.swift`
- `Tools/DerPlayOriginalDisplayGeometrySmoke.swift`
- `Tools/DerPlaySettingsFusionSmoke.swift`
- `Tools/DerPlayVehiclePresentationSmoke.swift`
- `Tools/EasyConnBridgeTypecheckStubs.swift`
- `Tools/EasyConnCompatibilitySmoke.swift`
- `Tools/GenericEasyConnRelaySmoke.swift`
- `Tools/Reference/DerPlayDisplayLayout.swift`
- `Tools/Reference/DerPlayLocalLayoutProfile.swift`
- `Tools/Reference/derplay-build50-profiles.json`
- `Tools/Reference/derplay-r40-motorcycle-profiles.json`
- `Tools/Reference/derplay-r41-output-profiles.json`
- `Tools/audit_settings_coverage.py`
- `Tools/audit_settings_delta.py`
- `Tools/audit_upstream_sync.py`
- `Tools/test_airplay_route_binding.py`
- `Tools/test_audit_settings_delta.py`
- `Tools/test_bonjour_privacy_configuration.py`
- `Tools/test_derplay_automotive_media.py`
- `Tools/test_derplay_automotive_tcp.py`
- `Tools/test_derplay_build_version.py`
- `Tools/test_derplay_dock.sh`
- `Tools/test_derplay_easyconn_generic.py`
- `Tools/test_derplay_interconnect_brands.py`
- `Tools/test_derplay_m2.sh`
- `Tools/test_derplay_open_cfmoto_route.py`
- `Tools/test_derplay_settings_fusion.sh`
- `Tools/test_derplay_transplants.sh`
- `Tools/test_easyconn_compatibility.sh`
- `Tools/test_generic_easyconn_h264_relay.py`
- `Tools/test_output_passthrough_audit.py`
- `Tools/test_project_contract_wiring.py`
- `Tools/test_screen_mirroring_compatibility.py`
- `Tools/test_shared_listener_contract.py`
- `Tools/test_upstream_port.py`
- `Tools/verify_architecture_ownership.py`
- `Tools/verify_derplay_identity.py`
- `Tools/verify_upstream_snapshots.py`
- `docs/BUILD51-DELIVERY.md`
- `docs/BUILD52-DELIVERY.md`
- `docs/BUILD53-DELIVERY.md`
- `docs/BUILD54-DELIVERY.md`
- `docs/BUILD55-DELIVERY.md`
- `docs/BUILD56-DELIVERY.md`
- `docs/BUILD57-DELIVERY.md`
- `docs/BUILD58-DELIVERY.md`
- `docs/BUILD59-DELIVERY.md`
- `docs/BUILD60-DELIVERY.md`
- `docs/BUILD61-ARCHITECTURE-FOUNDATION.md`
- `docs/DERPLAY-PROVENANCE.md`
- `docs/UPSTREAM-75D6B34-REVIEW.md`
- `docs/automotive-easyconn-r43-reference-manifest.json`
- `docs/automotive-easyconn-r43.md`
- `docs/automotive-easyconn-r44.md`
- `docs/automotive-easyconn-r45.md`
- `docs/automotive-easyconn-r47.md`
- `docs/derplay-build48-candidate.md`
- `docs/derplay-build49-candidate.md`
- `docs/derplay-build50-candidate.md`
- `docs/derplay-build51-candidate.md`
- `docs/derplay-build52-candidate.md`
- `docs/derplay-build53-candidate.md`
- `docs/opencfmoto-pxc-unification.md`
- `docs/unreleased-automotive-functional-completion.md`
- `docs/unreleased-ford-reference-compatibility.md`
- `docs/unreleased-functional-closure.md`
- `docs/unreleased-interconnect-brand-groups.md`
- `docs/unreleased-interconnect-brand-icons.md`
- `docs/unreleased-interconnect-single-easyconn.md`
- `docs/unreleased-native-automotive-input.md`
- `docs/unreleased-reference-closure.md`
- `docs/unreleased-unified-automotive-input.md`
- `docs/upstream-review/Changed-paths.txt`
- `docs/upstream-review/Merge-rehearsal.txt`
- `docs/upstream-review/Pending-commits.txt`
- `docs/upstream-review/Upstream-state.json`
- `docs/upstream-review/upstream.patch`

## 上游新增文件

- `App/ProjectionMemory.swift`
- `App/ZeehoDiscovery.swift`
- `Sources/TDSCarKitCore/ZeehoCapabilities.swift`
- `android/app/src/androidTest/java/com/example/carwithin/CarLifeAudioTest.kt`
- `android/app/src/androidTest/java/com/example/carwithin/CycloneSessionTest.kt`
- `android/app/src/androidTest/java/com/example/carwithin/DashboardVideoTest.kt`
- `android/app/src/androidTest/java/com/example/carwithin/InstrumentDecoderTest.kt`
- `android/app/src/androidTest/java/com/example/carwithin/ZxmotoSessionTest.kt`
- `android/app/src/main/assets/licenses/ZXing-LICENSE.txt`
- `android/app/src/main/java/com/example/carwithin/CarLifeShortcutActivity.kt`
- `android/app/src/main/java/com/example/carwithin/GroupLease.kt`
- `android/app/src/main/java/com/example/carwithin/InstrumentQr.kt`
- `android/app/src/main/java/com/example/carwithin/InstrumentQrDialog.kt`
- `android/app/src/main/java/com/example/carwithin/Rc401Hotspot.kt`
- `android/app/src/main/java/com/example/carwithin/TransportRecovery.kt`
- `android/app/src/main/java/com/example/carwithin/Zxmoto500rr.java`
- `android/app/src/main/java/com/example/carwithin/ZxmotoConnection.java`
- `android/app/src/test/java/com/example/carwithin/InstrumentQrTest.kt`
- `android/app/src/test/java/com/example/carwithin/PortraitCanvasAndDecoderTest.kt`
- `android/app/src/test/java/com/example/carwithin/StabilityTest.kt`
- `android/app/src/test/java/com/example/carwithin/Zxmoto820rProtocolTest.kt`
- `docs/625X-test-images/instrument-carlife-masked.jpg`
- `docs/625X-test-images/phone-carlife-848x480-masked.jpg`
- `docs/625X-test-report-2026-12.md`
- `docs/images/carplay-navigation.jpg`
- `docs/images/carwithin-banner.webp`
- `docs/zeeho-instrument-discovery.md`

## 双方新增同路径文件

无。

## DerPlay 删除、上游未修改

无。

## 上游删除、DerPlay 未修改

无。

## 双方删除

无。

## 同步规则

1. `upstream_only_modified` / `upstream_added` 可作为上游同步候选，但仍需测试。
2. `derplay_only_modified` / `derplay_added` 归 DerPlay 所有，不得被上游覆盖。
3. `overlap_requires_review` 必须逐文件拆分职责或建立显式补丁；禁止整文件选边。
4. `converged` 可记录为已收敛，不代表周边调用关系已经解耦。
5. `App/Info.plist`、Xcode 工程和权限配置需要单独做宿主应用合并审查。
