# Build65 — single-session reentrant retirement and declaration review (109)

Baseline `7c12f35`. Actual Core `SessionManager` used by `NativeReceiver` no longer leaves a receiving ticket registered during provider stop or cancel. Verified/eager EOF and terminal unregister before verification/stop; legacy EOF detaches only the transport before verification/cancel, retaining the session until terminal. External verification, stop and cancel ordering is preserved for normal calls; legacy two-stage behavior remains. This prevents synchronous duplicate EOF/terminal from stopping the same live session twice. No changes to CarWithin protocol, SDK, output paths, BMS or UI. New focused test on baseline failed with four assertions; fixed Core suite has 59 passing tests. Host recording fixture also exercises actual callback chain in both modes (see current raw logs). Not an Apple/device result.

Four existing reviewed NativeReceiver origin links to the two changed SessionManager methods (both pinned revisions) were re-reviewed; all declarations remain, updated exact file hashes and changed reason. NativeReceiver historical path disposition rebound to this evidence. No pin promotion.

## Explicit declaration location reviews

Origin lines below are for base ffc00a14 / reviewed 75d6b348, respectively. Only the selected lexical ambiguities are mapped; these are source-location reviews, not behavioral equivalence. Exact origin and target file hash, declaration and line are in SourceMap.json.

| Origin | Base / reviewed lines | Target | Reason |
|---|---|---|---|
| `App/AppReleaseViews.swift` | 48 / 48 | `App/AppReleaseViews.swift:48` | Download progress delegate didWriteData; same request identity and size limit. |
| `App/AppReleaseViews.swift` | 68 / 68 | `App/AppReleaseViews.swift:68` | Download completion delegate didFinishDownloadingTo; same response/asset verification and destination move. |
| `App/CarPlayAudio.swift` | 12 / 12 | `Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/AudioDatagramPort.swift:8` | Original UDP socket receive port, buffer and peer filtering; malformed peer error injected. |
| `App/CarPlayAudio.swift` | 41 / 41 | `Modules/DerPlayCarWithinTransport/Sources/DerPlayCarWithinTransport/AudioDatagramPort.swift:37` | Original datagram read source cancellation and packet callback removal. |
| `App/CarPlayAudio.swift` | 85 / 85 | `App/CarPlayAudio.swift:50` | Original native audio stream initializer, decoder, cipher, datagram data/control ports, microphone; playback policy injected. |
| `App/CarPlayAudio.swift` | 232 / 232 | `App/CarPlayAudio.swift:196` | Native audio stream stop queues self.stopOnQueue on original render queue. |
| `App/CarPlayAudio.swift` | 437 / 437 | `App/CarPlayAudio.swift:399` | Native microphone stop removes input tap, stops engine and transport, clears converter and pending data. |
| `App/CarPlayControls.swift` | 50 / 50 | `Modules/DerPlayCore/Sources/DerPlayCore/TouchSlots.swift:18` | Original contact slot array initializer retained with public access. |
| `App/CarPlayControls.swift` | 54 / 54 | `Modules/DerPlayCore/Sources/DerPlayCore/TouchSlots.swift:23` | Original per-source touch slot update; adapted to release-before-reuse report sequence, not wire encoding. |
| `App/CarPlayPictureInPicture.swift` | 299 / 299 | `App/CarPlayPictureInPicture.swift:300` | PiP failedToStart delegate, identity guard and stop-pending branch. |
| `App/CarPlayPictureInPicture.swift` | 326 / 326 | `App/CarPlayPictureInPicture.swift:327` | PiP restoreUserInterface delegate, controller identity and completion handling. |
| `App/CarPlayPictureInPicture.swift` | 342 / 342 | `App/CarPlayPictureInPicture.swift:343` | PiP setPlaying callback, live stream is not independently pausable. |
| `App/CarPlayPictureInPicture.swift` | 358 / 358 | `App/CarPlayPictureInPicture.swift:359` | PiP didTransitionToRenderSize no-op delegate. |
| `App/CarPlayPictureInPicture.swift` | 361 / 361 | `App/CarPlayPictureInPicture.swift:362` | PiP skipByInterval delegate completes immediately. |
| `App/DisplayViewArea.swift` | 39 / — | `Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift:47` | Original output-specific carPlayViewArea key with added instrument suffix; not geometry session key. |
| `App/DisplayViewArea.swift` | 46 / 58 | `Modules/DerPlayCore/Sources/DerPlayCore/DisplayViewArea.swift:181` | Original four-edge save/remove, default-area and instrument scope adaptation; not nested Settings local split serialization. |
| `App/DisplayViewArea.swift` | 95 / 107 | `App/DisplayViewArea.swift:47` | Stepper accessory unsupported coder initializer followed by stepper enabled override. |
| `App/DisplayViewArea.swift` | 111 / 123 | `App/DisplayViewArea.swift:64` | ViewAreaPreview unsupported coder initializer followed by geometry update. |
| `App/EasyConnDiscovery.swift` | 13 / 13 | `App/EasyConnDiscovery.swift:19` | Original expected host and Voge TXT mode initialization; added Ford local IP scope. |
| `App/MotorcycleOutput.swift` | 10 / 10 | `App/MotorcycleOutput.swift:14` | Outer output initializer with original queue label, added flow factory. |
| `App/MotorcycleOutput.swift` | 87 / 87 | `App/MotorcycleOutput.swift:91` | Inner session initializer with original protocol profile/KOVE recovery/ports and input flow injection. |
| `App/TailingDiscovery.swift` | 137 / 176 | `Modules/DerPlayCore/Sources/DerPlayCore/DeviceDiscovery.swift:115` | Original locked connections array append, generalized socket type. |
| `App/VideoOutputServer.swift` | 54 / 54 | `App/VideoOutputServer.swift:54` | Original viewer init stores transport, security and endpoint peer; added viewer flow. |

## Same-run video admission

Actual NativeReceiver forwards the Core session ticket into configureMedia and verifies current runtime, registered session identity and current media object at the owner-queue video callback. This generalizes the previous KOVE-only media identity check to all source modes, preserving legacy EOF-to-terminal output. The new regression failed on baseline and passed after the change. No audio, preview-queue, codec, buffer or wire changes; no Apple/device claim. 13 existing NativeReceiver target anchors re-reviewed and rebound to exact current hash.

## Further explicit location reviews

| Origin | Revision:line | Target(s) | Context |
|---|---|---|---|
| `App/ANTBMSClient.swift` | `ffc00a14:77` | `App/ANTBMSClient.swift:75` | Client selection-store initializer, foreground injection and GATT configuration; adapted persistent selection. |
| `App/ANTBMSClient.swift` | `75d6b348:77` | `App/ANTBMSClient.swift:75` | Client selection-store initializer, foreground injection and GATT configuration; adapted persistent selection. |
| `App/ANTBMSClient.swift` | `ffc00a14:301` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:37`, `App/ANTBMSClient.swift:312` | Discovery delegate converts advertisement and routes selection/sample policy. |
| `App/ANTBMSClient.swift` | `75d6b348:301` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:37`, `App/ANTBMSClient.swift:312` | Discovery delegate converts advertisement and routes selection/sample policy. |
| `App/ANTBMSClient.swift` | `ffc00a14:324` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:45`, `App/ANTBMSClient.swift:334` | Connect delegate forwards selected peripheral and begins service discovery. |
| `App/ANTBMSClient.swift` | `75d6b348:324` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:45`, `App/ANTBMSClient.swift:334` | Connect delegate forwards selected peripheral and begins service discovery. |
| `App/ANTBMSClient.swift` | `ffc00a14:330` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:46`, `App/ANTBMSClient.swift:340` | Connect-failure delegate routes distinct failure reason via start wiring to reconnect handler. |
| `App/ANTBMSClient.swift` | `75d6b348:330` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:46`, `App/ANTBMSClient.swift:340` | Connect-failure delegate routes distinct failure reason via start wiring to reconnect handler. |
| `App/ANTBMSClient.swift` | `ffc00a14:331` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:47`, `App/ANTBMSClient.swift:340` | Disconnect delegate routes distinct disconnect reason via start wiring to reconnect handler. |
| `App/ANTBMSClient.swift` | `75d6b348:331` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLECentralTransport.swift:47`, `App/ANTBMSClient.swift:340` | Disconnect delegate routes distinct disconnect reason via start wiring to reconnect handler. |
| `App/ANTBMSClient.swift` | `ffc00a14:337` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:44`, `App/ANTBMSClient.swift:345` | Service callback and selected-family service discovery. |
| `App/ANTBMSClient.swift` | `75d6b348:337` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:44`, `App/ANTBMSClient.swift:345` | Service callback and selected-family service discovery. |
| `App/ANTBMSClient.swift` | `ffc00a14:345` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:47`, `App/ANTBMSClient.swift:353` | Characteristic callback and family channel ranking. |
| `App/ANTBMSClient.swift` | `75d6b348:345` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:47`, `App/ANTBMSClient.swift:353` | Characteristic callback and family channel ranking. |
| `App/ANTBMSClient.swift` | `ffc00a14:391` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:50`, `App/ANTBMSClient.swift:386` | Notification state callback and active-reader check. |
| `App/ANTBMSClient.swift` | `75d6b348:391` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:50`, `App/ANTBMSClient.swift:386` | Notification state callback and active-reader check. |
| `App/ANTBMSClient.swift` | `ffc00a14:396` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:53`, `App/ANTBMSClient.swift:391` | Value callback and active-reader parsing/sample update. |
| `App/ANTBMSClient.swift` | `75d6b348:396` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:53`, `App/ANTBMSClient.swift:391` | Value callback and active-reader parsing/sample update. |
| `App/ANTBMSClient.swift` | `ffc00a14:405` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:56`, `App/ANTBMSClient.swift:400` | Write acknowledgement callback and next fragment/failure handling. |
| `App/ANTBMSClient.swift` | `75d6b348:405` | `Modules/DerPlayBLETransport/Sources/DerPlayBLETransport/BLEPeripheralTransport.swift:56`, `App/ANTBMSClient.swift:400` | Write acknowledgement callback and next fragment/failure handling. |
| `App/CfmotoOutput.swift` | `ffc00a14:53` | `App/CfmotoOutput.swift:201` | Outer output queue initializer, injected flow. |
| `App/CfmotoOutput.swift` | `75d6b348:55` | `App/CfmotoOutput.swift:201` | Outer output queue initializer, injected flow. |
| `App/CfmotoOutput.swift` | `ffc00a14:59` | `App/CfmotoOutput.swift:208` | Outer start, added SSID and options. |
| `App/CfmotoOutput.swift` | `75d6b348:61` | `App/CfmotoOutput.swift:208` | Outer start, added SSID and options. |
| `App/CfmotoOutput.swift` | `ffc00a14:130` | `App/CfmotoOutput.swift:313` | Inner protocol session initializer, flow and options. |
| `App/CfmotoOutput.swift` | `75d6b348:134` | `App/CfmotoOutput.swift:313` | Inner protocol session initializer, flow and options. |
| `App/CfmotoOutput.swift` | `ffc00a14:727` | `App/CfmotoOutput.swift:1401` | Inner close, frame admission and cleanup including automotive touch. |
| `App/CfmotoOutput.swift` | `75d6b348:759` | `App/CfmotoOutput.swift:1401` | Inner close, frame admission and cleanup including automotive touch. |
| `App/EasyConnLegacyBridge.swift` | `ffc00a14:27` | `App/OpenCfMotoPxcBridge.swift:55` | Outer bridge initializer, extended engine-selected port/profile/canvas/touch. |
| `App/EasyConnLegacyBridge.swift` | `75d6b348:29` | `App/OpenCfMotoPxcBridge.swift:55` | Outer bridge initializer, extended engine-selected port/profile/canvas/touch. |
| `App/EasyConnLegacyBridge.swift` | `ffc00a14:163` | `App/OpenCfMotoPxcBridge.swift:295` | Bridge close, engine/task/frames and subscription release. |
| `App/EasyConnLegacyBridge.swift` | `75d6b348:183` | `App/OpenCfMotoPxcBridge.swift:295` | Bridge close, engine/task/frames and subscription release. |
| `App/EasyConnLegacyBridge.swift` | `ffc00a14:181` | `App/OpenCfMotoPxcBridge.swift:318` | Nested network-provider initializer replacement; now explicit peer/subnet policy and engine-selected port, not original fixed-port semantics. |
| `App/EasyConnLegacyBridge.swift` | `75d6b348:201` | `App/OpenCfMotoPxcBridge.swift:318` | Nested network-provider initializer replacement; now explicit peer/subnet policy and engine-selected port, not original fixed-port semantics. |
| `App/NativeReceiver.swift` | `ffc00a14:586` | `App/NativeReceiver.swift:707` | Keyframe request owner queue, optional expected generation. |
| `App/NativeReceiver.swift` | `75d6b348:613` | `App/NativeReceiver.swift:707` | Keyframe request owner queue, optional expected generation. |
| `App/NativeReceiver.swift` | `ffc00a14:696` | `App/DerPlay/Adapters/CarWithinControlSession.swift:26` | Pairing credential initialization moved to coarse control session; adapted flags. |
| `App/NativeReceiver.swift` | `75d6b348:723` | `App/DerPlay/Adapters/CarWithinControlSession.swift:26` | Pairing credential initialization moved to coarse control session; adapted flags. |
| `App/PxcConnection.swift` | `ffc00a14:116` | `App/PxcConnection.swift:163` | PXC session initializer, extended options. |
| `App/PxcConnection.swift` | `75d6b348:119` | `App/PxcConnection.swift:163` | PXC session initializer, extended options. |
| `App/PxcConnection.swift` | `ffc00a14:234` | `App/PxcConnection.swift:335` | Session start dispatches native or OpenCfMoto. |
| `App/PxcConnection.swift` | `75d6b348:247` | `App/PxcConnection.swift:335` | Session start dispatches native or OpenCfMoto. |
| `App/PxcConnection.swift` | `ffc00a14:987` | `App/PxcConnection.swift:1390` | Health checks delegate or lock native state. |
| `App/PxcConnection.swift` | `75d6b348:1020` | `App/PxcConnection.swift:1390` | Health checks delegate or lock native state. |
| `App/PxcConnection.swift` | `ffc00a14:996` | `App/PxcConnection.swift:1399` | Native locked failure/closed check. |
| `App/PxcConnection.swift` | `75d6b348:1029` | `App/PxcConnection.swift:1399` | Native locked failure/closed check. |
| `App/ReceiverViewController.swift` | `ffc00a14:771` | `App/ReceiverViewController.swift:885` | Primary controller appearance and startup. |
| `App/ReceiverViewController.swift` | `75d6b348:780` | `App/ReceiverViewController.swift:885` | Primary controller appearance and startup. |
| `App/ReceiverViewController.swift` | `ffc00a14:814` | `App/ReceiverViewController.swift:936` | Primary controller view load, DerPlay shell adaptation. |
| `App/ReceiverViewController.swift` | `75d6b348:823` | `App/ReceiverViewController.swift:936` | Primary controller view load, DerPlay shell adaptation. |
| `App/ReceiverViewController.swift` | `ffc00a14:1391` | `App/ReceiverViewController.swift:1572` | Primary controller deinit timer/Wi-Fi cancellation. |
| `App/ReceiverViewController.swift` | `75d6b348:1402` | `App/ReceiverViewController.swift:1572` | Primary controller deinit timer/Wi-Fi cancellation. |
| `App/ReceiverViewController.swift` | `ffc00a14:1592` | `App/ReceiverViewController.swift:2078` | Primary controller trait change and appearance. |
| `App/ReceiverViewController.swift` | `75d6b348:1606` | `App/ReceiverViewController.swift:2078` | Primary controller trait change and appearance. |
| `App/ReceiverViewController.swift` | `ffc00a14:5482` | `App/ReceiverViewController.swift:7611` | Code scanner unsupported coder init. |
| `App/ReceiverViewController.swift` | `75d6b348:5581` | `App/ReceiverViewController.swift:7611` | Code scanner unsupported coder init. |
| `App/ReceiverViewController.swift` | `ffc00a14:5484` | `App/ReceiverViewController.swift:7613` | Code scanner view load. |
| `App/ReceiverViewController.swift` | `75d6b348:5583` | `App/ReceiverViewController.swift:7613` | Code scanner view load. |
| `App/ReceiverViewController.swift` | `ffc00a14:5501` | `App/ReceiverViewController.swift:7630` | Code scanner appearance starts capture. |
| `App/ReceiverViewController.swift` | `75d6b348:5600` | `App/ReceiverViewController.swift:7630` | Code scanner appearance starts capture. |
| `App/ReceiverViewController.swift` | `ffc00a14:5508` | `App/ReceiverViewController.swift:7637` | Code scanner disappearance stops capture. |
| `App/ReceiverViewController.swift` | `75d6b348:5607` | `App/ReceiverViewController.swift:7637` | Code scanner disappearance stops capture. |
| `App/SettingsUI.swift` | `ffc00a14:46` | `App/SettingsUI.swift:47` | ChoiceMenu coder initializer. |
| `App/SettingsUI.swift` | `75d6b348:46` | `App/SettingsUI.swift:47` | ChoiceMenu coder initializer. |
| `App/SettingsUI.swift` | `ffc00a14:187` | `App/SettingsUI.swift:246` | Info row factory, optional icon added. |
| `App/SettingsUI.swift` | `75d6b348:187` | `App/SettingsUI.swift:246` | Info row factory, optional icon added. |
| `App/SettingsUI.swift` | `ffc00a14:221` | `App/SettingsUI.swift:293` | Settings section initializer, centering option. |
| `App/SettingsUI.swift` | `75d6b348:221` | `App/SettingsUI.swift:293` | Settings section initializer, centering option. |
| `App/SettingsUI.swift` | `ffc00a14:238` | `App/SettingsUI.swift:441` | SettingsPageController initializer adapted to UIViewController. |
| `App/SettingsUI.swift` | `75d6b348:238` | `App/SettingsUI.swift:441` | SettingsPageController initializer adapted to UIViewController. |
| `App/SettingsUI.swift` | `ffc00a14:243` | `App/SettingsUI.swift:447` | SettingsPageController unsupported coder init. |
| `App/SettingsUI.swift` | `75d6b348:243` | `App/SettingsUI.swift:447` | SettingsPageController unsupported coder init. |
| `App/SettingsUI.swift` | `ffc00a14:307` | `App/SettingsUI.swift:613` | SettingsPageController table row count. |
| `App/SettingsUI.swift` | `75d6b348:307` | `App/SettingsUI.swift:613` | SettingsPageController table row count. |
| `App/SettingsUI.swift` | `ffc00a14:308` | `App/SettingsUI.swift:614` | SettingsPageController header title. |
| `App/SettingsUI.swift` | `75d6b348:308` | `App/SettingsUI.swift:614` | SettingsPageController header title. |
| `App/SettingsUI.swift` | `ffc00a14:309` | `App/SettingsUI.swift:615` | SettingsPageController footer title. |
| `App/SettingsUI.swift` | `75d6b348:309` | `App/SettingsUI.swift:615` | SettingsPageController footer title. |
| `App/SettingsUI.swift` | `ffc00a14:311` | `App/SettingsUI.swift:655` | SettingsPageController cell creation/cache. |
| `App/SettingsUI.swift` | `75d6b348:311` | `App/SettingsUI.swift:655` | SettingsPageController cell creation/cache. |
| `App/SettingsUI.swift` | `ffc00a14:365` | `App/SettingsUI.swift:785` | SettingsPageController row selection and disabled guard. |
| `App/SettingsUI.swift` | `75d6b348:365` | `App/SettingsUI.swift:785` | SettingsPageController row selection and disabled guard. |
| `App/SettingsUI.swift` | `ffc00a14:380` | `App/SettingsUI.swift:811` | SettingsPageController swipe deletion confirmation. |
| `App/SettingsUI.swift` | `75d6b348:380` | `App/SettingsUI.swift:811` | SettingsPageController swipe deletion confirmation. |
| `App/NinebotOutput.swift` | `ffc00a14:51` | `App/NinebotOutput.swift:57` | Outer BMS overlay forwarding. |
| `App/NinebotOutput.swift` | `ffc00a14:75` | `App/NinebotOutput.swift:81` | Outer navigation-confirmation forwarding. |
| `App/NinebotOutput.swift` | `ffc00a14:156` | `App/NinebotOutput.swift:165` | Inner session BMS overlay. |
| `App/NinebotOutput.swift` | `ffc00a14:162` | `App/NinebotOutput.swift:171` | Inner session initializer with decoder factory. |
| `App/NinebotOutput.swift` | `ffc00a14:234` | `App/NinebotOutput.swift:246` | Inner navigation-confirmation handler. |
| `App/SupportViews.swift` | `ffc00a14:87` | `App/SupportViews.swift:166` | ContributionsViewController coder init; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:88` | `App/SupportViews.swift:167` | ContributionsViewController deinit; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:90` | `App/SupportViews.swift:169` | ContributionsViewController view load; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:126` | `App/SupportViews.swift:205` | ContributionsViewController header title; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:133` | `App/SupportViews.swift:212` | ContributionsViewController footer title; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:157` | `App/SupportViews.swift:236` | ContributionsViewController trait change; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:165` | `App/SupportViews.swift:244` | ContributionsViewController cell; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:232` | `App/SupportViews.swift:311` | SupportInformationViewController coder init; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:233` | `App/SupportViews.swift:312` | SupportInformationViewController view load; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:239` | `App/SupportViews.swift:318` | SupportInformationViewController section count; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:241` | `App/SupportViews.swift:320` | SupportInformationViewController header title; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:244` | `App/SupportViews.swift:323` | SupportInformationViewController footer title; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:249` | `App/SupportViews.swift:328` | SupportInformationViewController cell; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:323` | `App/SupportViews.swift:402` | DeveloperSupportViewController coder init; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:324` | `App/SupportViews.swift:403` | DeveloperSupportViewController deinit; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:325` | `App/SupportViews.swift:404` | DeveloperSupportViewController view load; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:348` | `App/SupportViews.swift:427` | DeveloperSupportViewController section count; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:350` | `App/SupportViews.swift:429` | DeveloperSupportViewController header title; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:353` | `App/SupportViews.swift:432` | DeveloperSupportViewController footer title; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:356` | `App/SupportViews.swift:435` | DeveloperSupportViewController trait change; distinct controller context. |
| `App/SupportViews.swift` | `ffc00a14:361` | `App/SupportViews.swift:440` | DeveloperSupportViewController cell; distinct controller context. |
| `App/ZeehoOutput.swift` | `ffc00a14:12` | `App/ZeehoOutput.swift:12` | Outer BMS overlay forwarding. |
| `App/ZeehoOutput.swift` | `ffc00a14:135` | `App/ZeehoOutput.swift:145` | Inner BMS overlay handling. |
| `Tools/CfmotoNegotiationSmoke.swift` | `ffc00a14:215` | `Tools/CfmotoNegotiationSmoke.swift:224` | NS150GX fixture socket helper. |
| `Tools/CfmotoNegotiationSmoke.swift` | `ffc00a14:224` | `Tools/CfmotoNegotiationSmoke.swift:233` | NS150GX fixture media helper. |
| `Tools/CfmotoNegotiationSmoke.swift` | `ffc00a14:325` | `Tools/CfmotoNegotiationSmoke.swift:441` | 800MT-X fixture socket helper. |
| `Tools/CfmotoNegotiationSmoke.swift` | `ffc00a14:347` | `Tools/CfmotoNegotiationSmoke.swift:463` | 800MT-X fixture media helper. |
| `Tools/TailingProtocolSmoke.swift` | `ffc00a14:77` | `Tools/TailingProtocolSmoke.swift:77` | NS150LA fixture socket helper. |
| `Tools/TailingProtocolSmoke.swift` | `ffc00a14:216` | `Tools/TailingProtocolSmoke.swift:216` | Voge250RR fixture socket helper. |
| `Tools/TailingProtocolSmoke.swift` | `ffc00a14:324` | `Tools/TailingProtocolSmoke.swift:324` | Zontes150D fixture socket helper. |
| `Tools/TailingProtocolSmoke.swift` | `ffc00a14:517` | `Tools/TailingProtocolSmoke.swift:527` | Simulated instrument socket helper. |
| `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkOptions.swift` | `ffc00a14:52` | `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkOptions.swift:52` | LinkTimings default initializer. |
| `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkOptions.swift` | `ffc00a14:111` | `Vendor/OpenCfMotoKit/Sources/OpenCfMotoCore/Link/LinkOptions.swift:113` | LinkOptions default initializer, added fields. |
