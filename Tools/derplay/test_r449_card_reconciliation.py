"""Run the actual Foundation card reconciliation model, and check UIKit wiring."""
import subprocess, tempfile, unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]

class CardReconciliation(unittest.TestCase):
    def test_production_delta(self):
        source = (ROOT/'Tools/derplay/CarPlayCardMountSmoke.swift').read_text()
        extra = r'''
        typealias D = CarPlayCardMountDelta
        let config = G.PanePreferences(items: [item(.music,.phoneMetadata,.receiver,10),item(.phone,.phoneMetadata,.receiver,8),item(.navigationGuidance,.phoneMetadata,.receiver,4),item(.carPlayMain,.phoneMainVideo,.phone,1,.receive)])
        let session = c.start(display: canvas,panes: config)
        check(c.replaceMusic(song,generation: session,revision: 0)); check(c.replacePhone(phone,generation: session,revision: 0)); check(c.replaceNavigation(nav,generation: session,revision: 0))
        let first = M.make(c,generation: session,width: 300,height: 200,scale: 3)
        check(first.count == 3)
        let mounted = D.make(previous: [],next: first)
        check(mounted.removed.isEmpty); check(mounted.render == [.music,.phone,.navigationGuidance])
        for scale in [1.0,2.0,3.0,4.0] {
            let next = M.make(c,generation: session,width: 900/scale,height: 600/scale,scale: scale)
            let delta = D.make(previous: first,next: next)
            check(delta.render.isEmpty); check(delta.removed.isEmpty)
            let reversed = D.make(previous: first,next: Array(next.reversed()))
            check(reversed.render.isEmpty); check(reversed.removed.isEmpty)
        }
        check(c.replaceMusic(.init(title: "New",artist: nil,album: nil,playback: nil,artwork: nil),generation: session,revision: 1))
        check(c.replacePhone(nil,generation: session,revision: 1))
        let changed = M.make(c,generation: session,width: 300,height: 200,scale: 3)
        let delta = D.make(previous: first,next: changed)
        check(delta.render == [.music]); check(delta.removed == [.phone])
        check(D.make(previous: changed,next: []).removed == [.navigationGuidance,.music])
        check(D.make(previous: changed,next: changed).render.isEmpty)
        check(!c.replacePhone(phone,generation: session,revision: 0))
        check(D.make(previous: changed,next: M.make(c,generation: session,width: 300,height: 200,scale: 3)).render.isEmpty)
        check(c.replacePhone(phone,generation: session,revision: 2))
        let restored = M.make(c,generation: session,width: 300,height: 200,scale: 3)
        check(D.make(previous: changed,next: restored).render == [.phone])
        c.stop()
        check(D.make(previous: restored,next: M.make(c,generation: session,width: 300,height: 200,scale: 3)).removed.count == 3)
        check(D.make(previous: [],next: restored).render.count == 3)
'''
        source=source.replace('        print("PASS',extra+'\n        print("PASS')
        files = ['App/'+name+'.swift' for name in ['ModeRegionGeometry','CarPlayDisplayGeometry','CarPlayGeometrySession','CarPlayMediaMetadata','CarPlayMusicCard','CarPlayPhoneCard','CarPlayNavigationCard','CarPlayContentCoordinator','CarPlayCardMount']]+['Sources/TDSCarKitCore/'+name+'.swift' for name in ['IAP2','Binary','Localization']]
        with tempfile.TemporaryDirectory() as tmp:
            p=Path(tmp); smoke=p/'Smoke.swift'; smoke.write_text(source); exe=p/'smoke'
            subprocess.run(['swiftc',*(str(ROOT/f) for f in files),str(smoke),'-o',str(exe)],check=True,timeout=120)
            result=subprocess.run([str(exe)],check=True,capture_output=True,text=True,timeout=30)
            print(result.stdout.strip()); self.assertIn('PASS 855 assertions',result.stdout)
    def test_mount_lifecycle(self):
        s=(ROOT/'App/CarPlayCardMount.swift').read_text()
        for token in ('generation == token, self.host === host, overlay.superview === host', 'guard generation == token else { return }', 'let delta = CarPlayCardMountDelta.make(previous: mountedPlacements, next: placements)', 'for content in delta.removed', 'if needsRender || music.superview !== overlay', 'if needsRender || phone.superview !== overlay', 'if needsRender || navigation.superview !== overlay', 'mountedPlacements = placements', 'private func clear() {\n        mountedPlacements = []'):
            self.assertIn(token,s)
        self.assertLess(s.index('for content in delta.removed'),s.index('for item in placements'))
        c=(ROOT/'App/ReceiverViewController.swift').read_text().split('private func refreshLiveCards',1)[1].split('// R397',1)[0]
        self.assertLess(c.index('CarPlayGeometrySession.LayerPlan.make(display: plan.display, panes: panes) == plan'),c.index('liveCardCoordinator.start'))
        self.assertIn('projection.frame(entry.region).map { safe.contains($0) } == true',c)
