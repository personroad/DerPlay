#!/usr/bin/env python3
"""Source contract for mode-specific BMS presentation without disabling telemetry."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
receiver = (root / "App/DerPlay/UI/ReceiverViewController.swift").read_text()
controller = (root / "App/ANTBMSController.swift").read_text()
overlay = (root / "App/BMSOverlay.swift").read_text()
native_receiver = (root / "App/Protocols/CarPlay/Receiver/NativeReceiver.swift").read_text()

# All five user-selected generic modes hide BMS. Local CarPlay is the browser
# preset with its browser stream disabled; all dedicated presets remain allowed.
policy_start = receiver.index("var allowsBMSPresentation: Bool")
policy_end = receiver.index("var menuIndex:", policy_start)
policy = receiver[policy_start:policy_end]
for mode in (".browser", ".carLife", ".carLinkDirect", ".automotiveEasyConn",
             ".easyConnGeneric", ".easyConnGenericLegacy", ".easyConnGenericAuto"):
    assert mode in policy, f"missing generic BMS suppression for {mode}"
assert "default:\n                return true" in policy, "dedicated vehicle modes must retain BMS display"
interconnect_start = receiver.index("var rows = [row(CWL(\"本机 CarPlay\")")
interconnect = receiver[interconnect_start:receiver.index("// Presentation only: explicit stable mode groups", interconnect_start)]
for label in ("本机 CarPlay", "HeadUnitOutput.browser.title", "HeadUnitOutput.carLinkDirect.title",
              "HeadUnitOutput.carLife.title", "HeadUnitOutput.automotiveEasyConn.title"):
    assert label in interconnect, f"missing generic mode entry {label}"

# Apply the selected policy before the first surface attach and on mode changes.
assert "antBMS.setDisplayAllowed(outputMode.allowsBMSPresentation)" in receiver
attach = receiver.index("antBMS.attach(to: videoSurface)")
assert receiver.rfind("updateBMSDisplayPolicy()", 0, attach) >= 0
head_unit_changed = receiver[receiver.index("@objc private func headUnitOutputChanged()"):
                            receiver.index("@objc private func receiverNameChanged()")]
assert "updateBMSDisplayPolicy()" in head_unit_changed

# Presentation is gated separately from acquisition, session recording and Live Activity.
assert "var isReadingEnabled: Bool { bmsEnabledSwitch.isOn }" in controller
assert "displayAllowed && bmsEnabledSwitch.isOn && bmsOverlaySwitch.isOn" in controller
assert "displayAllowed && bmsCardConfiguration.reservedStatusEnabled" in controller
assert "bmsOverlay.update(enabled: displayAllowed && bmsEnabledSwitch.isOn && bmsOverlaySwitch.isOn" in controller
assert "onLiveReading?(bmsEnabledSwitch.isOn ? reading : nil)" in controller
assert "if bmsSessionStartedAt != nil, !bmsClient.isConfirmingSelection" in controller

# Switching to a generic mode explicitly clears the local image and sends nil to
# the receiver even if the local UIView was already hidden (avoid stale output).
setter = controller[controller.index("func setDisplayAllowed(_ allowed: Bool)"):
                    controller.index("func attach(to surface: UIView)")]
assert "if !allowed { bmsOverlay.clearOutput(configuration: bmsCardConfiguration) }" in setter
clear_start = overlay.index("private func clearOutput(configuration: ANTBMSCardConfiguration, notify: Bool)")
clear_end = overlay.index("func update(enabled:", clear_start)
clear = overlay[clear_start:clear_end]
assert "surface.isHidden = true" in clear
assert "surface.imageView.image = nil" in clear
assert "onImage?(nil, configuration)" in clear
for target in ("videoOutput.updateMapCard", "declaredJPEG.setBMSOverlay", "ninebot.setBMSOverlay",
               "zeeho.setBMSOverlay", "zeeho62.setBMSOverlay"):
    assert target in native_receiver, f"nil-clear must reach {target}"

print("PASS: five generic modes suppress BMS on phone/instrument outputs; dedicated modes default to existing behavior; BMS reading, records, and Live Activities remain enabled")
