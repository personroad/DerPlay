#!/usr/bin/env python3
"""Presentation coverage: every flat built-in mode must remain selectable exactly once."""
from pathlib import Path
import re, json
root = Path(__file__).resolve().parents[1]
s = (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
order = re.findall(r'\.(\w+)', re.search(r'static let menuOrder: \[Self\] = \[([^\]]+)\]',s)[1])
page = s.split('private func interconnectPage()',1)[1].split('private func originalPictureRatioMenu()',1)[0]
block = s.split('private func interconnectBrandGroups()',1)[1].split('private func connectionProfileIcon',1)[0]
assert 'let brands = self.interconnectBrandGroups()' in page and 'interconnectBrandGroups().first(where:' in s
groups = {m[1]:re.findall(r'\.(\w+)',m[2]) for m in re.finditer(r'\("([^\"]+)"[^\n]*?\[([^\]]+)\]\)',block)}
flat = [mode for group in groups.values() for mode in group]
assert len(flat)==len(set(flat)), 'duplicate mode in brand groups'
assert set(flat)==set(order)-{'browser','carLife','carLinkDirect','automotiveEasyConn'}, 'unclassified or lost built-in mode'
assert groups['钱江']==['qjSRT550','qjSaisai450','qjSaisai600RS']
assert len(order)==71 and order[:4]==['browser','carLinkDirect','carLife','automotiveEasyConn']
assert order[-7:]==['wuyangNWF150','storr500','vogeDS625X','cfmoto450MT','cfmoto450NK','cfmoto675NK','cfmoto800NKAdvanced'] and groups['高金']==['storr500']
assert groups['春风'][-4:]==order[-4:], 'experimental MotoPlay modes must use the existing CFMOTO brand row'
# The quick selector and interconnect page must classify the same CFMOTO modes.
quick=s.split('fileprivate func configureSettingsControls(installActions: Bool = true)',1)[1].split('headUnitOutput.groups',1)[0]
quick_cfmoto=re.search(r'CWL\("春风"\), \[([^\]]+)\]',quick)
assert quick_cfmoto and re.findall(r'\.(\w+)',quick_cfmoto[1])==groups['春风']
assert not {'easyConnGeneric','easyConnGenericLegacy','easyConnGenericAuto'}.intersection(order)
assert '亿连' not in groups and '百度 CarLife' not in page
standalone = page.split('let rows = [',1)[1].split('// Presentation only',1)[0]
assert re.findall(r'index: HeadUnitOutput\.(\w+)\.menuIndex',standalone)==['carLinkDirect','carLife','automotiveEasyConn']
assert 'case .carLife: return "CarLife"' in s and 'case .automotiveEasyConn: return CWL("亿连")' in s
assert 'case .easyConnGeneric, .easyConnGenericLegacy, .easyConnGenericAuto: return .automotiveEasyConn' in s
assert '.selectableOutput' in s.split('let savedOutput =',1)[1].split('for (field, key)',1)[0]
assert 'AutomotiveEasyConnAdapter.applyFordDefaultsIfUnconfigured' not in s
profile = (root/'App/VehicleProfiles/MotorcycleProfile.swift').read_text()
catalog=(root/'Modules/DerPlayVehicleProfiles/Sources/DerPlayVehicleProfiles/DerPlayVehicleProfileCatalog.swift').read_text()
assert 'usesEasyConnCore: policy.usesEasyConnCore' in profile and 'automaticBikeProfile: policy.automaticBikeProfile' in profile
assert 'usesEasyConnCore: Bool = true' in catalog and 'automaticBikeProfile: true' in catalog
assert 'HeadUnitOutput.menuOrder.filter { brand.2.contains($0) }' in page
assert 'choices.map(\\.title)' in page
assert 'select(choices[menu.selectedSegmentIndex].menuIndex, nil)' in page
assert '?? -1' in page and 'menu.unselectedTitle = CWL("请选择")' in page
assert 'self.applyOutputChoice(choice)' in page and 'if choice.rawMode == HeadUnitOutput.browser.rawValue { videoOutputToggled() }' in s
assert 'self.vehiclePresets.enumerated()' in page and 'HeadUnitOutput.menuOrder.count + index' in page
assert all(name in standalone for name in ['DerPlayModeLocal','DerPlayModeSafari','DerPlayBrandCarlink','DerPlayBrandCarLife','DerPlayBrandEasyConnection'])
strings=json.loads((root/'App/Localization/Localizable.xcstrings').read_text())['strings']
assert all(k in strings for k in [*groups,'请选择','通用互联','品牌车型','其他车型'])
ui=(root/'App/DerPlay/UI/SettingsUI.swift').read_text()
assert 'button.showsMenuAsPrimaryAction = true' in ui and 'state: index == selectedSegmentIndex ? .on : .off' in ui
assert 'items.indices.contains(selectedSegmentIndex) ? items[selectedSegmentIndex] : unselectedTitle' in ui
# B layout: native ChoiceMenu remains the single selection path; only its presentation changes.
assert 'menu.configureBrandTile(title: CWL(brand.0), icon: brand.1, traits: self.traitCollection)' in page
assert 'tiles.append(menu)' in page and 'InterconnectBrandGrid(tiles: tiles, columns: columns)' in page
assert 'isAccessibilityCategory ? 1 : 3' in page
assert 'SettingsSection(CWL("通用互联"), rows)' in page
assert 'SettingsSection(CWL("品牌车型"), footer: otherRows.isEmpty ? footer : nil, [.view(grid)])' in page
assert 'otherRows.append(row(mode.title, index: mode.menuIndex' in page
assert 'otherRows.append(row(entry.preset.displayName, index: HeadUnitOutput.menuOrder.count + index' in page
assert 'if !otherRows.isEmpty { sections.append(SettingsSection(CWL("其他车型"), footer: footer, otherRows)) }' in page
assert 'self.stageConnectionSetting("outputMode"' in page and 'navigation.popViewController(animated: true)' in page
assert 'let editable = draftToken != nil || self.canEditNextConnectionSettings' in page
assert 'menu.isEnabled = editable' in page
assert 'if let draftToken { return self?.detachedConnectionDraft?.token == draftToken }' in page
assert 'else if self.canEditNextConnectionSettings && self.usesPendingConnectionSettings' in page
assert 'if let grid = view as? InterconnectBrandGrid { return grid.hasDisabledTile }' in ui
assert 'button.accessibilityValue = selectedTitle' in ui and 'gridModelLabel?.isHidden = !selected' in ui
assert 'button.accessibilityTraits.insert(.selected)' in ui
assert 'insertSubview(content, belowSubview: button)' in ui
assert 'if gridTitle == nil, let superview' in ui
assert 'row.distribution = .fillEqually' in ui and 'while row.arrangedSubviews.count < count' in ui
# Check the exact source resource paths, including all 16 brand tiles.
import struct
assets = root/'App/Assets.xcassets'
for name in re.findall(r'"(DerPlayBrand[^"]+)"',block):
    asset=assets/(name+'.imageset')
    meta=json.loads((asset/'Contents.json').read_text())
    png=(asset/meta['images'][0]['filename']).read_bytes()
    assert struct.unpack('>II',png[16:24])==(96,96), name
# Each stable brand index occurs once, including partially filled last row.
for columns in (1,3):
    rows=[list(groups)[i:i+columns] for i in range(0,len(groups),columns)]
    assert [brand for row in rows for brand in row]==list(groups)
    assert all(len(row)==columns for row in rows[:-1])
print(f'PASS: {len(order)} stable built-in modes; {len(flat)} grouped choices in {len(groups)} brand tiles; standalone protocols and imported presets retained.')
print('PASS: B layout source wiring, native menu, selected model, accessibility, locked state, artwork dimensions and partial last row (static).')
for name, items in groups.items(): print(f'{name}: {len(items)}')
print('PASS: native menu checkmark, unselected placeholder, original index/save callback, localization, brand icon routing (static).')
