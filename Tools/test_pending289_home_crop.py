#!/usr/bin/env python3
"""Execute extracted production crop geometry; UIKit gesture/rendering requires a device."""
from pathlib import Path
import subprocess, tempfile, json
root=Path(__file__).resolve().parents[1]
vc=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
ui=(root/'App/DerPlay/UI/SettingsUI.swift').read_text()
a=vc.index('private enum DerPlayHomeCropGeometry'); b=vc.index('// Full-photo crop editor',a)
geometry=vc[a:b].replace('private enum','enum',1)
menu=vc[vc.index('private func homeBackgroundPage()'):vc.index('private func pickHomeBackdrop()')]
assert menu.index('已保存的背景') < menu.index('调整预览窗图片') < menu.index('选择背景图片')
assert 'self.presentHomePreviewCropEditor(for: image, previewSize: self.homePreviewCropReferenceSize())' in menu
assert 'initialSelection: initial' in menu and 'guard let self, let cropped, let rect, let png' in menu
assert 'self.saveHomePreview(png, selection: rect, newBackground: newBackground)' in menu
editor=vc[vc.index('@MainActor private final class DerPlayImageCropViewController'):vc.index('private final class DerPlayCropCanvas')]
assert 'UISegmentedControl' not in editor and 'applyPreset' not in editor
assert 'resetButton.isHidden = defaultSelection.map' in editor and 'selection = baseline' in editor
assert 'defaultSelection(preview: previewSize, displayedImage: size)' in editor
assert 'if defaultSelection == nil' in editor and 'if selection.isEmpty, let baseline = defaultSelection' in editor
assert 'resetRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)' in editor
assert 'let row = derPlayShell.inlineVideoShadow.bounds.size' in menu
assert 'let live = inlineVideoContainer.bounds.size' in menu
assert 'if !inlineVideoContainer.isHidden, valid(live) { return live }' in menu
assert 'photoImportPurpose = .homeBackdrop(previewSize: homePreviewCropReferenceSize())' in vc
assert 'case .homeBackdrop(let previewSize):' in vc
assert 'self.presentHomePreviewCropEditor(for: image, previewSize: previewSize, newBackground: png)' in vc
assert 'DerPlayHomeCropGeometry.resized(selection' in vc and 'view.addGestureRecognizer(pinch)' in vc
assert 'source.cropping(to: rect)' in vc
assert 'row.spaciousGuide, let subtitle' in ui and 'paragraph.lineSpacing = 3' in ui
assert 'content.textToSecondaryTextVerticalPadding = 6' in ui and 'insets.top = 14; insets.bottom = 14' in ui
# Build292 Apple SDK rejects attributedSecondaryText on UIListContentConfiguration.
# Preserve guide/profile rich text and table selection using native UILabels.
assert 'content.attributedSecondaryText' not in ui
assert 'richSubtitle = NSAttributedString(string: subtitle' in ui
assert 'var richSubtitle = attributedSubtitle' in ui
assert 'installRichText(in: cell, row: row, content: content, subtitle: richSubtitle)' in ui
rich=ui[ui.index('private func installRichText('):ui.index('private func hasLockedControl(')]
for token in ('subtitleLabel.attributedText = subtitle', 'subtitleLabel.numberOfLines = 0',
              'textStack.spacing = content.textToSecondaryTextVerticalPadding',
              'cell.contentView.directionalLayoutMargins = content.directionalLayoutMargins',
              'line.bottomAnchor.constraint(equalTo: margins.bottomAnchor)',
              'cell.accessibilityValue = subtitle.string', 'cell.accessibilityTraits.insert(.selected)'):
    assert token in rich, token
assert 'row.attributedSubtitle = ' in vc
assert 'UIFont.preferredFont(forTextStyle: .subheadline)' in vc and 'UIFont.preferredFont(forTextStyle: .footnote)' in vc

assert vc.count('.spacedGuide(') == 9
strings=json.loads((root/'App/Localization/Localizable.xcstrings').read_text())['strings']
for key in ('调整预览窗图片','重新调整','拖动屏幕移动选框，双指缩放，拖动边角自由调整宽高。点击完成保存。'):
    assert strings[key]['localizations']['en']['stringUnit']['value']
source='import Foundation\n#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'+geometry+'''
func valid(_ r:CGRect) -> Bool {
 r.width > 0 && r.height > 0 && r.minX >= -1e-9 && r.minY >= -1e-9 && r.maxX <= 1+1e-9 && r.maxY <= 1+1e-9
}
var checks=0
for image in [CGSize(width:1600,height:900),CGSize(width:900,height:1600),CGSize(width:1000,height:1000),CGSize(width:1600,height:100),CGSize(width:100,height:1600)] {
 for preview in [CGSize(width:361,height:166.4),CGSize(width:361,height:203.1),CGSize(width:185,height:320),CGSize(width:220,height:220),CGSize(width:700,height:250)] {
  for fit:CGFloat in [0.08,0.2,0.5,1] {
   let display=CGSize(width:image.width*fit,height:image.height*fit)
   let r=DerPlayHomeCropGeometry.defaultSelection(preview:preview,displayedImage:display)
   let scale=min(1,display.width/preview.width,display.height/preview.height)
   precondition(valid(r)); precondition(abs(r.width*display.width-preview.width*scale)<1e-8)
   precondition(abs(r.height*display.height-preview.height*scale)<1e-8)
   precondition(abs(r.midX-0.5)<1e-9 && abs(r.midY-0.5)<1e-9)
   precondition(!DerPlayHomeCropGeometry.differsFromDefault(r,r,image:image))
   let integral=CGRect(x:r.minX*image.width,y:r.minY*image.height,width:r.width*image.width,height:r.height*image.height).integral.intersection(CGRect(origin:.zero,size:image))
   let saved=CGRect(x:integral.minX/image.width,y:integral.minY/image.height,width:integral.width/image.width,height:integral.height/image.height)
   precondition(!DerPlayHomeCropGeometry.differsFromDefault(saved,r,image:image))
   let smaller=DerPlayHomeCropGeometry.scaled(r,factor:0.5,minimum:CGSize(width:0.00001,height:0.00001))
   precondition(DerPlayHomeCropGeometry.differsFromDefault(smaller,r,image:image))
   checks += 1
   precondition(DerPlayHomeCropGeometry.restored(DerPlayHomeCropGeometry.encoded(r)) == r); checks += 1
   for dx:CGFloat in [-2,-0.3,0,0.3,2] { for dy:CGFloat in [-2,-0.2,0,0.2,2] {
    precondition(valid(DerPlayHomeCropGeometry.bounded(r.offsetBy(dx:dx,dy:dy)))); checks += 1
    for horizontal in [-1,0,1] { for vertical in [-1,0,1] where horizontal != 0 || vertical != 0 {
     let new=DerPlayHomeCropGeometry.resized(r,delta:CGPoint(x:dx,y:dy),horizontal:horizontal,vertical:vertical,minimum:CGSize(width:0.05,height:0.05))
     precondition(valid(new))
     if horizontal==0 {precondition(abs(new.width-r.width)<1e-9)}
     if vertical==0 {precondition(abs(new.height-r.height)<1e-9)}
     checks += 1
    }}
   }}
   for factor:CGFloat in [0.01,0.5,1,2,100] {
    let new=DerPlayHomeCropGeometry.scaled(r,factor:factor,minimum:CGSize(width:0.05,height:0.05))
    precondition(valid(new)); precondition(abs(new.width/new.height-r.width/r.height)<1e-8); checks += 1
   }
  }
 }
}
let box=CGRect(x:0.2,y:0.2,width:0.5,height:0.5)
let moved=box.offsetBy(dx:0.12,dy:0)
precondition(DerPlayHomeCropGeometry.differsFromDefault(moved,box,image:CGSize(width:1600,height:900)))
precondition(!DerPlayHomeCropGeometry.differsFromDefault(box,box,image:CGSize(width:1600,height:900)))
precondition(DerPlayHomeCropGeometry.defaultSelection(preview:.zero,displayedImage:CGSize(width:320,height:240)) == CGRect(x:0,y:0,width:1,height:1))
let wide=DerPlayHomeCropGeometry.resized(box,delta:CGPoint(x:0.1,y:0),horizontal:1,vertical:0,minimum:CGSize(width:0.05,height:0.05))
precondition(wide.width>box.width && abs(wide.height-box.height)<1e-9)
precondition(DerPlayHomeCropGeometry.restored(nil)==nil && DerPlayHomeCropGeometry.restored([0,0,0,1])==nil && DerPlayHomeCropGeometry.restored([Double.nan,0,1,1])==nil)
print("PASS: \\(checks) crop geometry cases, free side/corner resize, preview-sized centered default/reset, normalized persistence, image bounds")
'''
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift'; p.write_text(source); exe=Path(tmp)/'test'
    for mode in ('5','6'):
        subprocess.run(['swiftc','-swift-version',mode,str(p),'-o',str(exe)],check=True,timeout=60)
        subprocess.run([str(exe)],check=True,timeout=20)
print('PASS: guide-specific styling, localized crop controls, saved row order and re-edit wiring (source checks)')
