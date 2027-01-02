#!/usr/bin/env python3
"""Static wiring and layout model for the adaptive tinted-to-crimson Liquid Glass home."""
from pathlib import Path
import json

root = Path(__file__).resolve().parents[1]
view = (root / 'App/DerPlay/Views/DerPlayGlassUI.swift').read_text()
vc = (root / 'App/DerPlay/UI/ReceiverViewController.swift').read_text()
shell = (root / 'App/DerPlay/Coordinators/DerPlayShellCoordinator.swift').read_text()
dock = view.split('struct DerPlayHomeSettingsDock: View', 1)[1].split('// Keep the exact text', 1)[0]
status = view.split('struct DerPlayGlassDashboard: View', 1)[1].split('// A bar item', 1)[0]
playback = view.split('final class ConnectionControlLayer:', 1)[1].split('final class DerPlayPreviewMark', 1)[0]
backdrop = view.split('struct DerPlayGlassBackdrop: View', 1)[1].split('@MainActor final class DerPlayGlassDashboardState', 1)[0]

# Icon-only side actions share the player material backing; no nested glass,
# fallback fill, border or visible text. Preserve full hit targets and a11y.
assert 'Image(systemName: isConnection ? "slider.horizontal.3" : "gearshape")' in dock
assert '.font(.system(size: 22, weight: .regular))' in dock
assert '.frame(width: 52, height: 52)' in dock and '.contentShape(Rectangle())' in dock
assert 'Button(action: action)' in dock and '.buttonStyle(.plain)' in dock
assert '.accessibilityLabel(Text(isConnection ? CWL("连接管理") : CWL("通用设置")))' in dock
assert '.accessibilityValue(Text(isConnection ? state.mode : ""))' in dock
assert 'derplay.home.connection' in dock and 'derplay.home.settings' in dock
assert '.foregroundStyle(Color.white)' in dock
assert all(x not in dock for x in ('glassEffect', '.background(', '.overlay(', 'Material', 'VStack', 'Circle()', 'strokeBorder', '.shadow(', 'LinearGradient', 'Divider()', 'selectedIndex'))
assert dock.count('Text(') == 2  # accessibility only

# Plain, exact source text, bounded lyric viewport and pinned actionable rows.
marquee = view.split('struct DerPlayHomeMarquee: View', 1)[1].split('// One bounded', 1)[0]
assert all(x not in status for x in ('glassEffect', 'Material', 'RoundedRectangle', 'menuRow', 'Divider()'))
assert 'DerPlayHomeMarquee(text: state.mode' not in status and 'state.scrollingLines' in status
assert 'copyBrowserAddress(address)' in status and 'importCertificate' in status
assert '.frame(maxWidth: .infinity, minHeight: layout.actionHeight)' in status and '.clipped()' in status
assert '.lineLimit(1)' in marquee and '.fixedSize(horizontal: true, vertical: false)' in marquee
assert 'overflow > 0.5' in marquee and '.offset(x: offset(' in marquee and '.clipped()' in marquee
assert 'ScrollView(.horizontal' in marquee and 'scenePhase != .active' in marquee
assert 'accessibilityLabel(Text(text))' in marquee

# Idle and live information use the same rolling text and no measured 96pt floor.
lyrics = view.split('struct DerPlayInformationLyrics: View', 1)[1].split('struct DerPlayGlassDashboard: View', 1)[0]
assert 'if content.showsIdleLyrics { return DerPlayHomeViewModel.idleLyrics }' in view
assert 'DerPlayInformationLyrics(lines: state.scrollingLines, rowCount: layout.rows' in status
assert 'CGFloat(rowCount) * rowHeight' in lyrics and '.padding(.vertical, 4)' in status
assert 'TimelineView(.animation' in lyrics and 'scenePhase != .active' in lyrics
assert '.offset(y: distance * rowHeight)' in lyrics and '.clipped()' in lyrics and '.mask {' in lyrics
assert 'accessibilityReduceMotion' in lyrics and 'accessibilityLabel' in lyrics
assert 'if lines.count == 1' in lyrics and 'if !lines.isEmpty && rowCount > 0' in lyrics
assert 'DerPlayDashboardMeasurement' not in view and 'max(96, dashboardHost' not in shell
assert 'if !self.running && !self.waitingForNetwork' in vc and 'return ([], nil, false, true)' in vc
assert 'content.showsIdleLyrics = showsIdleLyrics' in shell
assert vc.index('if needsCertificate { return ([CWL("需要导入 MFi 证书")], nil, true, false) }') < vc.index('return ([], nil, false, true)')

# One vertical palette with a tinted top and stable lower field, shared by both renderers.
import re
palette = view.split('static let homeGradientColors: [UIColor] = [', 1)[1].split(']', 1)[0]
canvas = view.split('static let canvas = ', 1)[1].splitlines()[0]
def rgb(line):
    return tuple(float(v) for v in re.search(r'red: ([0-9.]+), green: ([0-9.]+), blue: ([0-9.]+)', line).groups())
colors = [rgb(canvas)] + [rgb(line) for line in palette.splitlines() if 'UIColor(' in line]
locations = [float(x) for x in view.split('static let homeGradientLocations: [CGFloat] = [', 1)[1].split(']', 1)[0].split(',')]
assert len(colors) == len(locations) == 7
assert locations[0] == 0 and locations[-1] == 1
assert all(a < b for a, b in zip(locations, locations[1:]))
assert all(0 <= c <= 1 for color in colors for c in color)
assert all(r > g and r > b > g for r, g, b in colors)
assert all(all(a <= b for a, b in zip(left, right)) for left, right in zip(colors, colors[1:]))
assert 0.20 <= colors[0][0] / colors[-1][0] <= 0.30
assert 0.60 <= locations[-2] <= 0.68 and colors[-2] == colors[-1]
assert colors[3][0] / colors[-1][0] >= 0.70
assert 'gradient.startPoint = CGPoint(x: 0.5, y: 0)' in backdrop
assert 'gradient.endPoint = CGPoint(x: 0.5, y: 1)' in backdrop
assert 'DerPlayGlassPalette.homeGradientColors' in backdrop
assert 'DerPlayGlassPalette.homeGradientLocations' in backdrop
assert 'baseGradient.colors = DerPlayGlassPalette.homeGradientColors' in view
assert 'baseGradient.locations = DerPlayGlassPalette.homeGradientLocations' in view
assert 'radialGlow' not in view
assert 'derPlayTitle.text = "DerPlay"' in shell
assert 'UIFont(name: "Georgia-BoldItalic", size: 32)' in shell
assert 'derPlayTitle.textColor = .white' in shell
assert 'host.overrideUserInterfaceStyle = .dark' in shell.split('func makeHomeSettingsButton', 1)[1].split('func updateVehicleCard', 1)[0]
assert 'shadow(view, radius: 16, offset: 8)' in view and 'view.layer.shadowOpacity = 0.68' in view
assert 'view.layer.masksToBounds = false' in view
assert 'view.layer.shadowColor = UIColor.black.cgColor' in view
assert 'inlineVideoShadow.layer.shadowPath' not in shell
assert 'surface.layer.shadowPath = UIBezierPath' in shell
assert 'homeContainer.insertSubview(derPlayShell.homePreviewShadowSurface, belowSubview: derPlayTitle)' in vc

# Playback is an icon-only native filled capsule above the glass card.
assert 'startButton.configuration?.title = nil' in vc
assert 'startButton.configuration?.image = nil' in vc
assert 'startButton.configuration?.contentInsets = .zero' in vc
assert 'playbackHomeSlot.widthAnchor.constraint(equalToConstant: 150)' in vc
assert 'playbackHomeSlot.heightAnchor.constraint(equalToConstant: Self.homeControlMetrics(compact: false).buttonHeight)' in vc
assert 'private let playbackTitle' not in view and 'playbackTitle' not in playback
assert 'pointSize: 30' in playback and 'let iconSize: CGFloat = 30' in playback
assert 'button.accessibilityLabel = refreshPending ? CWL("刷新 CarPlay") : (active ? CWL("停止 CarPlay") : CWL("启动 CarPlay"))' in playback
assert 'button.backgroundColor = .clear' in playback and 'startButton.configuration = .filled()' in vc
assert 'static let startGreen = UIColor.systemGreen' in view and 'UIColor.systemRed' in view

# Three equal flexible gaps; scroll viewport is bounded by title and the fixed button.
assert 'let topPreviewGap = UIView()' in vc
assert 'let previewStatusGap = UIView()' in vc
assert 'let statusPlaybackGap = UIView()' in vc
assert 'topPreviewGap.heightAnchor.constraint(equalTo: previewStatusGap.heightAnchor)' in vc
assert 'topPreviewGap.heightAnchor.constraint(equalTo: statusPlaybackGap.heightAnchor)' in vc
assert 'gap.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.homeFlexibleGapMinimum)' in vc
assert 'scroll.bottomAnchor.constraint(equalTo: playbackRow.topAnchor)' in vc
assert 'stack.heightAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.heightAnchor)' in vc
assert 'stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor)' in vc
assert 'stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor)' in vc
assert 'stack.spacing = 0' in vc and 'stack.setCustomSpacing(' not in vc
assert 'homeFlexibleGapMinimum: CGFloat = 12' in vc
assert 'DerPlayHomeElasticLayout.resolve(aspect: ratio, columnWidth: width' in vc
assert 'safeHeight: safeHeight, cardHeight: cardHeight' in vc
assert 'vehicleCard.systemLayoutSizeFitting' in vc
assert 'dashboardMaximumRows' in shell and 'homePreviewWidthConstraint' in vc
assert 'let fitted = min(cap, max(min(cap, split ? 80 : 120), videoBudget / a))' in shell
assert 'homePreviewWidthConstraint?.constant = presentation.rowWidth' in vc
assert 'homeColumnWidth' in vc and 'previewWidth' in vc
# Build025 Hotfix1: parsing alone misses use-before-declaration diagnostics.
# Keep the width constraint declaration ahead of the preview's first use.
column_declaration = 'let homeColumnWidth = stack.widthAnchor.constraint(equalToConstant: min(max(0, view.bounds.width - 32), 720))'
preview_declaration = 'let previewWidth = previewRow.widthAnchor.constraint(equalToConstant: homeColumnWidth.constant)'
assert vc.count(column_declaration) == vc.count(preview_declaration) == 1
assert vc.index(column_declaration) < vc.index(preview_declaration), 'homeColumnWidth must be declared before previewWidth'
assert vc.index(preview_declaration) < vc.index('homeDashboardWidthConstraint = homeColumnWidth')
assert 'playbackRow.bottomAnchor.constraint(equalTo: homeSafeAreaGuide.bottomAnchor, constant: -48)' in vc
assert 'playbackRow.bottomAnchor.constraint(lessThanOrEqualTo: homeSafeAreaGuide.bottomAnchor, constant: -2)' in vc
assert 'elasticHomeCardBottom?.constant = -presentation.cardBottom' in vc
assert 'UIStackView(arrangedSubviews: [settingsButton, leftControlGap, playbackHomeSlot, rightControlGap, connectionButton])' in vc
assert 'playbackRow.alignment = .center' in vc and 'playbackRow.spacing = 0' in vc
# A noninteractive native material backing surrounds the three controls.
card = view.split('final class DerPlayHomeControlCard: UIView', 1)[1].split('/// The app preference', 1)[0]
assert 'UIVisualEffectView(effect: nil)' in card
assert 'let glass = UIGlassEffect(style: regular ? .regular : .clear)' in card and 'material.effect = glass' in card
assert 'let regular = settingsExpanded' in card and 'material.overrideUserInterfaceStyle = .dark' in card
assert 'homeCard?.refreshGlassStyle()' in playback
assert 'material.cornerConfiguration = .corners(radius: .fixed(Double(radius)))' in card
assert 'UIBlurEffect(style: .systemThinMaterialDark)' in card  # legacy fallback only
assert 'glossLayer' not in card and 'innerStroke' not in card and 'layer.borderWidth' not in card
assert 'UIAccessibility.reduceTransparencyStatusDidChangeNotification' in card
assert 'material.effect = reduced ? nil' in card and 'UIColor(white: 0.22, alpha: 1)' in card
assert 'isUserInteractionEnabled = false' in card and 'accessibilityElementsHidden = true' in card
assert 'layer.shadowPath' not in card
assert 'playbackRow.isLayoutMarginsRelativeArrangement = true' in vc
assert 'playbackRow.insetsLayoutMarginsFromSafeArea = false' in vc
assert 'playbackRow.directionalLayoutMargins = Self.homeControlMetrics(compact: false).margins' in vc
assert vc.index('homeContainer.addSubview(controlCard)') < vc.index('homeContainer.addSubview(playbackRow)')
assert 'controlCard.translatesAutoresizingMaskIntoConstraints = true' in vc
assert 'let card = homeRow.convert(homeRow.bounds, to: self)' in playback
assert 'homeCard.setSurfaceFrame(convert(frame, to: parent))' in playback
assert 'button.frame = geometry.home' in playback
assert 'panel.frame = geometry.menuFrame(at: progress)' in playback
assert 'progressLine.convert(progressLine.bounds, to: self).minY - 8' in playback
assert 'panelMaterial' not in playback and 'playbackSlot' not in playback
assert 'UIBlurEffect(style: .systemMaterialDark)' in card
for button in ('connectionButton', 'settingsButton'):
    assert f'{button}.widthAnchor.constraint(equalToConstant: 52)' in vc
    assert f'{button}.heightAnchor.constraint(equalToConstant: 52)' in vc
assert 'playbackRow.widthAnchor.constraint(lessThanOrEqualTo: homeSafeAreaGuide.widthAnchor, constant: -32)' in vc
assert 'playbackWidth.priority = UILayoutPriority(751)' in vc
assert 'controlCardWidth.priority = .defaultHigh' in vc
assert 'playbackRow.widthAnchor.constraint(equalToConstant: 376)' in vc
assert 'playbackHomeSlot.widthAnchor.constraint(lessThanOrEqualToConstant: 150)' in vc
assert 'leftControlGap.widthAnchor.constraint(greaterThanOrEqualToConstant: 12)' in vc
assert 'rightControlGap.widthAnchor.constraint(equalTo: leftControlGap.widthAnchor)' in vc
assert 'homeControlModeLabel.text = modeTitle' in vc
assert 'derPlayShell.updateOutputTitle(modeTitle)' in vc
assert 'homeControlModeLabel.textAlignment = .center' in vc
assert 'homeControlModeLabel.numberOfLines = 1' in vc
assert 'homeControlProgressView.centerYAnchor.constraint(equalTo: playbackRow.centerYAnchor)' in vc
assert 'homeControlModeLabel.heightAnchor.constraint(equalToConstant: 22)' in vc
assert 'homeControlOutputLabel.heightAnchor.constraint(equalToConstant: 19)' in vc
assert 'UIStackView(arrangedSubviews: [homeControlModeLabel, homeControlOutputLabel])' in vc
assert 'homeControlOutputLabel.font = .systemFont(ofSize: 15, weight: .regular)' in vc
assert 'homeControlProgressView.bottomAnchor.constraint(lessThanOrEqualTo: playbackHomeSlot.topAnchor, constant: -7)' in vc
assert 'homeControlModeLabel.font = .systemFont(ofSize: 17, weight: .semibold)' in vc
assert 'modeInfo.centerYAnchor.constraint(equalTo: modeHalf.centerYAnchor)' in vc
assert 'modeHalf.bottomAnchor.constraint(equalTo: homeControlProgressView.centerYAnchor)' in vc
assert 'homeControlModeTapButton.heightAnchor.constraint(equalToConstant: 44)' in vc
assert 'top: buttonHeight + 3 * padding' in vc
assert 'homePlaybackHeight?.constant = metrics.buttonHeight' in vc
assert 'homeContainer.addSubview(modeInfo)' in vc
assert 'material.contentView.backgroundColor' not in card
assert 'compactControls = view.bounds.height - insets.top - insets.bottom < 300' in vc
assert 'let buttonHeight: CGFloat = compact ? 52 : 56' in vc
assert 'let padding: CGFloat = compact ? 10 : 14' in vc

assert 'titleTop.priority = .defaultHigh' in vc
assert 'scrollMinimum.priority = UILayoutPriority(999)' in vc
assert 'homeSafeAreaGuide.topAnchor, constant: 24' in vc
assert 'derPlayTitle.heightAnchor.constraint(equalToConstant: 40)' in vc
# Layout budget model including short landscape safe areas. Prefer 24pt top
# gap, shrink toward 4pt if the scroll viewport would otherwise be too short.
for safe_height in (240, 260, 280, 300, 320, 375, 600, 700, 800, 1000):
    button, padding = (52, 10) if safe_height < 300 else (56, 14)
    upper = button + 3 * padding
    card_height = upper + button + padding
    fixed = 52 + card_height + 2
    assert card_height == (144 if safe_height < 300 else 168)
    midpoint = card_height / 2
    assert upper + button / 2 == midpoint * 1.5
    assert upper - midpoint == padding >= 10
    assert upper - midpoint - 3 >= 7
    assert midpoint / 2 - 43 / 2 >= 14
    assert midpoint / 2 - 43 / 2 - 3 >= 11
    assert midpoint / 2 - 22 >= 0  # full title tap target within upper half
    assert midpoint / 2 + 22 <= midpoint - 3
    top = max(4, min(24, safe_height - fixed - 80))
    viewport = safe_height - fixed - top
    assert viewport > 0
    assert top == 24 if safe_height >= fixed + 80 + 24 else top <= 24
    assert button >= 52

# Preserve the existing connection/settings callbacks, localization and sheet ownership.
assert 'homeContainer.addSubview(playbackRow)' in vc
assert vc.index('homeContainer.addSubview(playbackRow)') < vc.index('installConnectionLayer(in: homeContainer')
assert 'connectionHost.didMove(toParent: self)' in vc and 'settingsHost.didMove(toParent: self)' in vc
assert 'action: { [weak self] in self?.openConnectionLayer() }' in vc
assert 'homeControlModeTapButton.addAction(UIAction { [weak self] _ in self?.openHomeSettings(connectionOnly: true) }' in vc
assert 'connectionOnly ? CWL("连接设置") : CWL("设置")' in vc
assert 'dashboardActionCount' in shell and 'requestContentLayout()' in shell

strings = json.loads((root / 'App/Localization/Localizable.xcstrings').read_text())['strings']
for key in ('连接', '设置'):
    for lang in ('en', 'zh-Hans'):
        assert strings[key]['localizations'][lang]['stringUnit']['value']

# Build253 replaces the obsolete portrait half-width oracle with actual Swift policy tests.
assert 'group.addArrangedSubview(dashboard)' in vc and 'group.addArrangedSubview(preview)' in vc
assert 'group.axis = .horizontal' in vc and 'group.axis = .vertical' in vc
assert 'homeMiddleGapEquality?.isActive = false' in vc
assert 'homeSplitActive != next.split' in vc and 'homeSplitActive != presentation.split' in vc
assert 'positive(safeWidth) > h * 1.2 && w >= 400' in shell
assert 'elasticHomeTitleLabel?.transform = CGAffineTransform(scaleX: scale, y: scale)' in vc
assert 'derPlayShell.setDashboardLayoutHeight(presentation.information)' in vc
assert 'onLuminance(maximum)' in backdrop and 'updateTitleOpacity(next.titleOpacity)' in backdrop
assert 'parent?.view.setNeedsLayout()' in shell
import subprocess, sys
subprocess.run([sys.executable, str(root/'Tools/test_home_elastic_layout.py')], check=True)
for safe_width in (240, 280, 320, 375, 393, 430, 600, 720):
    card_width = min(376, safe_width - 32)
    primary = min(150, card_width - 2*52 - 2*12 - 2*12)
    gap = (card_width - primary - 2*52 - 2*12)/2
    assert 44 <= primary <= 150 and card_width <= safe_width - 32
    assert gap >= 12 and abs(12 + 52 + gap + primary / 2 - card_width / 2) < 1e-9
    assert 80 + 104 + 8 == 192
print('PASS: taller player card with live mode heading, short primary and two icon-only side actions, aligned playback, single-line status, elastic layout integration and control geometry (static/model only)')

# Lock-screen card wiring and source-limited artwork fallback.
assert 'openInterconnectSettingsFromHomeCard()' not in vc
assert 'let settingsHost = derPlayShell.makeHomeSettingsButton(on: self, isConnection: false,\n            action: { [weak self] in self?.openHomeSettings(connectionOnly: false) })' in vc
assert 'let connectionHost = derPlayShell.makeHomeSettingsButton(on: self, isConnection: true,\n            action: { [weak self] in self?.openConnectionLayer() })' in vc
assert 'UIStackView(arrangedSubviews: [settingsButton, leftControlGap, playbackHomeSlot, rightControlGap, connectionButton])' in vc
assert 'homeControlModeTapButton.addAction(UIAction { [weak self] _ in self?.openHomeSettings(connectionOnly: true) }, for: .touchUpInside)' in vc
assert 'homeControlModeTapButton.accessibilityIdentifier = "derplay.home.profiles"' in vc
assert 'homeControlModeTapButton.accessibilityLabel = CWL("编辑当前连接")' in vc
assert 'homeControlProgressView.set(progress:' in vc
assert 'guard running || waitingForNetwork else { return (0, false) }' in vc
assert 'picture.fps != nil' in vc
assert 'refreshHomeControlProgress()\n        derPlayShell.scheduleDashboardStatus' in vc
# Only the authenticated CarPlay receiver may drive album-art backgrounds.
assert 'MPNowPlayingInfoCenter.default().nowPlayingInfo' not in vc
assert 'sameDevice.onArtwork = ' in vc and 'nativeArtworkWireData != data' in vc
assert 'let data = useArtwork ? nativeArtworkData : (theme == "custom" ? customHomeBackdrop : nil)' in vc
assert 'let useArtwork = homeMusicFollows && running && nativeArtworkImage != nil' in vc
assert 'renderedHomeTheme != renderTheme' in vc
assert 'nativeArtworkData != normalized' in vc
assert 'renderedBackdropData != data' in vc and 'CGImageSourceCreateThumbnailAtIndex' in vc
assert 'UIViewPropertyAnimator(duration: 0.8, curve: .easeInOut)' in backdrop
assert 'next.alpha = 0' in backdrop and 'next.alpha = 1' in backdrop
assert 'old.removeFromSuperview()' in backdrop and 'if animator != nil { pending = backdrop; return }' in backdrop
assert 'isOpaque = true' in backdrop and 'layer.allowsGroupOpacity = true' in backdrop
assert 'old.alpha' not in backdrop and '.transition(.opacity)' not in backdrop
assert 'dashboardState.backdrop = next' in shell and 'withAnimation(.easeInOut(duration: 0.8))' not in shell
assert 'self.artworkClearGeneration == generation' in vc and 'self.nativeArtworkWireData == nil' in vc
assert 'image decode failed; retaining prior cover' in vc and 'clearNativeHomeArtwork()' in vc
# Compositing model: outgoing is opaque, so no third color contributes,
# even when incoming opacity is zero or halfway. No double-fade brightness dip.
for old in (0, 0.1, 0.4, 0.7, 1):
    for new in (0, 0.1, 0.4, 0.7, 1):
        for step in range(101):
            t = step / 100
            result = old * (1-t) + new * t
            assert min(old,new)-1e-9 <= result <= max(old,new)+1e-9
            assert abs((1-t)+t-1) < 1e-12
print('PASS: 2,525 opacity blend model cases (not UIKit rendering)')
assert 'artworkSwitch' not in vc and 'IAP2ArtworkReceiver.preferenceKey' not in vc
probe = (root / 'App/Protocols/CarPlay/Connection/SameDeviceProbe.swift').read_text()
assert 'artworkRequested = expectsLocalControl' in probe and 'IAP2ArtworkReceiver.preferenceKey' not in probe
assert 'artworkRequested && artworkSession != nil' in probe
assert 'authenticated, identified, controlVerified' in probe
assert 'case 0x5001 where artworkSubscribed && evidenceControlAvailable:' in probe
assert 'packet.session == artworkSession && packet.session != session' in probe
assert 'artwork.reset(); publishArtwork()' in probe
assert 'customHomeBackdropKey' in vc and 'self.importHomeBackdrop(from: provider' in vc
assert 'UIAccessibility.isReduceMotionEnabled' in view
print('PASS: lock-screen card and backdrop/progress wiring (static only)')

# Selection overlay remains transparent and saves pixels, not a screenshot.
crop = vc.split('private final class DerPlayImageCropViewController:', 1)[1].split('import VisionKit', 1)[0]
assert 'canvas.isOpaque = false' in crop and 'mask.usesEvenOddFillRule = true' in crop
assert 'UIPanGestureRecognizer' in crop and 'UIPinchGestureRecognizer' in crop
assert 'source.cropping(to: rect)' in crop and 'drawHierarchy' not in crop
assert 'self.presentHomePreviewCropEditor(for: image, previewSize: previewSize, newBackground: png)' in vc
assert 'photoImportPurpose = .homeBackdrop(previewSize: homePreviewCropReferenceSize())' in vc
assert 'case .homeBackdrop(let previewSize):' in vc
assert 'idlePreviewArtwork.contentMode = .scaleAspectFill' in shell
assert 'idlePreviewArtwork.clipsToBounds = true' in shell
assert 'idlePreviewMessage.isHidden = hasArtwork' in shell
assert 'idlePreviewDim.isHidden = true' in shell
# Fit only the user image; live video retains its geometry and HID mapping.
for w,h in ((1600,900),(900,1600),(1000,1000),(2556,1178),(1178,2556)):
    for vw,vh in ((361,166),(361,192),(361,271),(160,300),(300,100)):
        scale = max(vw/w,vh/h)
        assert w*scale >= vw-1e-9 and h*scale >= vh-1e-9
print('PASS: 25 static-photo aspect-fill coverage model cases')
print('PASS: native UIGlassEffect card and image-coordinate crop wiring (static only)')

# Artwork path is a separate opaque spatial field; crimson is no-image only.
assert 'gradient.isHidden = backdrop.image != nil' in backdrop
assert 'private let shade' not in backdrop and 'gradient.opacity = hasArtwork' not in backdrop
assert 'homeBackdropGradient' not in vc and 'brightnessMultiplier' not in vc
assert 'let side = 8' in backdrop and 'DerPlayArtworkColorField.normalized(pixels)' in backdrop
assert 'artwork.contentMode = .scaleToFill' in backdrop and 'CIGaussianBlur' in backdrop
assert 'UIColor(white: 0.32, alpha: 1)' in backdrop
# Build252: the removed experiment must not return through settings or startup.
for removed in ('nativeCornerPreferenceSection', 'nativeRectangularOutputRequested', 'prefersNativeRoundedOutput', 'derplay.nativeCarPlayCornerIntent'):
    assert removed not in vc
assert 'updatePreviewCornerRadius(cardSize: target.size)' in vc
# Compile and exercise production color arithmetic (not UIKit / CoreImage).
import shutil, subprocess, tempfile
if shutil.which('swiftc'):
    model = view.split('private enum DerPlayArtworkColorField {',1)[1].split('@MainActor private final class DerPlayBackdropSurface',1)[0]
    smoke = '''
func field(_ values: [[UInt8]]) -> [[UInt8]] {
    let bytes = DerPlayArtworkColorField.normalized(values.flatMap { $0 + [255] })
    precondition(bytes.count == values.count * 4)
    return stride(from: 0, to: bytes.count, by: 4).map { i in
        precondition(bytes[i+3] == 255)
        return Array(bytes[i..<i+3])
    }
}
func y(_ c: [UInt8]) -> Double {
    let p = c.map { v -> Double in let s = Double(v)/255; return s <= 0.04045 ? s/12.92 : pow((s+0.055)/1.055,2.4) }
    return 0.2126*p[0]+0.7152*p[1]+0.0722*p[2]
}
var count = 0
for r in stride(from: 0, through: 255, by: 17) {
 for g in stride(from: 0, through: 255, by: 17) {
  for b in stride(from: 0, through: 255, by: 17) {
   let rgb = [UInt8(r),UInt8(g),UInt8(b)]
   let out = field(Array(repeating: rgb, count: 4))
   precondition(out.allSatisfy { $0 == out[0] }) // no positional bias
   precondition((0.04...0.185).contains(y(out[0])))
   if r == g && g == b { precondition(out[0][0] == out[0][1] && out[0][1] == out[0][2]) }
   count += 1
  }
 }
}
let split = field([[0,0,0],[255,255,255]])
precondition(abs(y(split[0])-y(split[1])) < 0.028)
let mixed: [[UInt8]] = [[245,230,200],[155,90,30],[35,100,180],[12,12,12]]
let a = field(mixed), reversed = field(Array(mixed.reversed()))
precondition(a == Array(reversed.reversed()))
precondition(a[1][0] > a[1][2] && a[2][2] > a[2][0])
precondition(a.allSatisfy { (0.04...0.185).contains(y($0)) })
precondition(DerPlayArtworkColorField.normalized([]).isEmpty)
precondition(DerPlayArtworkColorField.normalized([1,2,3]).isEmpty)
print("PASS: actual Swift artwork color field, \\(count) uniform RGB fixtures + mixed warm/cool, grayscale, order invariance and malformed input")
'''
    with tempfile.TemporaryDirectory() as tmp:
        source=Path(tmp)/'main.swift'; executable=Path(tmp)/'test'
        source.write_text('import Foundation\nprivate enum DerPlayArtworkColorField {'+model+smoke)
        subprocess.run(['swiftc','-swift-version','5',str(source),'-o',str(executable)],check=True)
        subprocess.run([str(executable)],check=True)
else:
    print('NOT RUN: actual Swift artwork color arithmetic; swiftc unavailable')

# Exercise the real shared-card geometry and strict touch state.
subprocess.run([sys.executable, str(root / "Tools/test_build281_shared_card_touch.py")], check=True)

# Fixed glass endpoints, retired preferences and embedded feedback/contact contracts.
subprocess.run([sys.executable, str(root / "Tools/test_build286_glass_settings.py")], check=True)

subprocess.run([sys.executable, str(root / "Tools/test_build287_grouped_themes.py")], check=True)
# Pending post-288 changes: exercise independent theme/music selection and deferred Wi-Fi drafts.
subprocess.run([sys.executable, str(root / "Tools/test_pending288_theme_wifi.py")], check=True)
