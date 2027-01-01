#!/usr/bin/env python3
"""Exercise the actual pending transaction in Swift and verify UIKit integration boundaries."""
from pathlib import Path
import subprocess, tempfile, shutil
root=Path(__file__).resolve().parents[1]
model=root/'App/DerPlay/ViewModels/DerPlayHomeViewModel.swift'
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
glass=(root/'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
settings=(root/'App/DerPlay/UI/SettingsUI.swift').read_text()
shell=(root/'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
refresh=host.split('private func refreshCarPlayWithPendingSettings()',1)[1].split('private var fetchingNetwork',1)[0]
assert refresh.index('pendingSettingsError()') < refresh.index('stop(reason: "settings-refresh")') < refresh.index('pendingSettingsRefreshID = token') < refresh.index('self.applyPendingConnectionSettings()') < refresh.index('self.toggleReceiver()')
assert 'self.localStartupID == token' in refresh and '!self.isCallTransitionProtected' in refresh
assert 'guard !running, !waitingForNetwork else { return false }' in host
assert 'guard !pendingConnectionSettings.isEmpty else { return true }' in host
assert 'guard persistPendingWiFiEdits(edits) else { return false }' in host
assert 'pendingConnectionSettings.take()' in host
assert 'refreshPending ? CWL("刷新 CarPlay")' in glass
assert '刷新 CarPlay 后修改生效' in host and '取消待应用的修改' in host
assert 'UIBlurEffect(style: .systemMaterialDark)' in glass
assert 'settingsNeedsOpaqueSurface' in glass and 'isReduceTransparencyEnabled' in glass
assert 'UIBackgroundConfiguration.clear()' in settings and 'nativeSettingsNavigation' in settings
assert 'guard !DerPlayGlassPalette.nativeSettingsNavigation else { return }' in glass
assert 'func embedConnectionSettings(' in shell and 'DerPlayGlassNavigationController' in shell
assert 'owner.addChild(navigation)' in shell and 'layer.installContent(navigation.view)' in shell
assert 'makeSettingsSheet' not in shell and 'prepareConnectionLayer(profiles: true)' in host
assert 'updateViewArea' not in host and 'viewAreaTransitionControl' not in host
print('PASS: refresh ordering, call protection, single-button and system material wiring (static)')
assert shutil.which('swiftc'), 'Swift compiler required for transaction gate'
fixture=r'''
import Foundation
var draft = DerPlayPendingConnectionSettings()
var events: [String] = []
var live = 30
// A missing transaction entry must not erase a stored Optional selection.
precondition(draft.value("wifi", fallback: Optional("saved network")) == "saved network")
precondition(draft.value("output", fallback: Optional(3)) == 3)
precondition(draft.value("icon", fallback: Optional(Data([1, 2]))) == Data([1, 2]))
precondition(draft.value("missing", fallback: Optional<String>.none) == nil)
draft.stage("wifi", current: Optional("saved network"), value: Optional("other")) { _ in }
precondition(draft.value("wifi", fallback: Optional("saved network")) == "other")
draft.stage("wifi", current: Optional("saved network"), value: Optional("saved network")) { _ in }
precondition(draft.isEmpty && draft.value("wifi", fallback: Optional("saved network")) == "saved network")
for n in 1...1000 {
    draft.stage("fps", current: live, value: n) { live = $0 }
    precondition(live == 30)
    precondition(draft.value("fps", fallback: live) == n)
}
precondition(draft.count == 1)
draft.stage("fps", current: live, value: 30) { live = $0 }
precondition(draft.isEmpty && live == 30)
draft.stage("mode", current: 1, value: 2, priority: 100, prepare: { _ in events.append("p-mode") }, commit: { _ in events.append("c-mode") })
draft.stage("wifi", current: Optional("a"), value: Optional<String>.none, priority: 110, prepare: { _ in events.append("p-wifi") }, commit: { v in precondition(v == nil); events.append("c-wifi") })
draft.stage("fps", current: live, value: 60, prepare: { _ in events.append("p-fps") }, commit: { v in live = v; events.append("c-fps") })
precondition(draft.value("wifi", fallback: Optional("a")) == nil)
precondition(events.isEmpty && live == 30 && draft.count == 3)
let batch = draft.take()
precondition(draft.isEmpty && events.isEmpty)
batch()
precondition(events == ["p-fps","p-mode","p-wifi","c-fps","c-mode","c-wifi"] && live == 60)
draft.stage("fps", current: live, value: 90) { live = $0 }
draft.clear(); draft.take()(); precondition(live == 60 && draft.isEmpty)
precondition(draft.value("wifi", fallback: Optional("saved network")) == "saved network")
print("PASS: Swift transaction — 1000 consecutive edits, absent optional fallback, staged optional nil, reversal, priority order, batch preparation, discard")
'''
with tempfile.TemporaryDirectory() as t:
    main=Path(t)/'main.swift'; exe=Path(t)/'fixture';main.write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5',str(model),str(main),'-o',str(exe)],check=True,timeout=90)
    subprocess.run([str(exe)],check=True,timeout=20)
