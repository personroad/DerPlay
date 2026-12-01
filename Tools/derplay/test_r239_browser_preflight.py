"""R239: viewport discovery must not wait for the MSE decoder to open."""
import json
import unittest
import candidate_lock as guard
from test_glass_ui import method

class BrowserEarlyGeometryTests(unittest.TestCase):
    def test_page_reports_geometry_before_mse_ready(self):
        page=(guard.ROOT/'App/BrowserReceiverPage.swift').read_text()
        english=(guard.ROOT/'App/Localization/Receiver.en.html').read_text()
        self.assertIn('static var version: String { "1.0.8-"',page)
        for source in (page,english):
            onopen=source.split('ws.onopen=()=>{',1)[1].split('ws.onmessage=',1)[0]
            self.assertLess(onopen.index('sendDisplay();'),onopen.index('bootMSE(ready)'))
            report=source.split('function sendDisplay(){',1)[1].split('\n}',1)[0]
            self.assertNotIn('receiverReady',report)
            self.assertIn('ws.readyState!==1||h265Ok===null',report)
            self.assertIn("type:'display',viewer:viewerID",report)
            self.assertIn('fullscreen:isFullscreen()',report)
        self.assertIn('"1.0.8-"',page)

    def test_server_accepts_only_identified_pre_ready_geometry(self):
        server=(guard.ROOT/'App/VideoOutputServer.swift').read_text()
        display=server.split('case "display":',1)[1].split('case "struggling":',1)[0]
        self.assertNotIn('guard client.browserReady else',display)
        self.assertIn('UUID(uuidString: rawViewer)',display)
        self.assertIn('client.viewerID == nil || client.viewerID == id',display)
        self.assertIn('else if !client.browserReady',display)
        self.assertLess(display.index('client.viewerID = id'),display.index('client.display = display'))
        self.assertLess(display.index('client.display = display'),display.index('updatePrimaryDisplay(changed: client.id)'))

    def test_ready_still_gates_video_and_audio(self):
        server=(guard.ROOT/'App/VideoOutputServer.swift').read_text()
        ready=server.split('case "ready":',1)[1].split('case "audio":',1)[0]
        self.assertIn('client.browserReady = true',ready)
        self.assertIn('client.viewerID == nil || client.viewerID == id',ready)
        audio=server.split('case "audio":',1)[1].split('case "keyframe":',1)[0]
        self.assertIn('refreshAudioGrant(client, force: true)',audio)
        grant=server.split('private func refreshAudioGrant',1)[1].split('private func updatePrimaryDisplay',1)[0]
        self.assertIn('client.browserReady',grant)
        append=server.split('func appendAudio',1)[1].split('func updateOutputSize',1)[0]
        self.assertIn('client.browserReady',append)

    def test_lock_lineage_and_scope(self):
        old_path=guard.ROOT/'DerPlay/R238-candidate-lock.json'
        old=json.loads(old_path.read_text())
        new=json.loads((guard.ROOT/'DerPlay/R239-candidate-lock.json').read_text())
        self.assertEqual(guard.digest(old_path.read_bytes()),new['immediate_parent_lock_sha256'])
        self.assertEqual(new['previous_lock_sha256'],new['immediate_parent_lock_sha256'])
        changed={name for name in old['files'] if old['files'][name]!=new['files'][name]}
        self.assertEqual(changed, {
            'App/BrowserReceiverPage.swift','App/Localization/Receiver.en.html','App/VideoOutputServer.swift'})
        for name in set(old['files'])-changed:
            self.assertEqual(old['files'][name],new['files'][name])
        self.assertEqual({name for name in new['files'] if new['files'][name].get('r239_sha256')}, changed)
        self.assertEqual(old['methods'],new['methods'])
        for name in ('App/BrowserReceiverPage.swift','App/Localization/Receiver.en.html','App/VideoOutputServer.swift'):
            self.assertEqual(guard.digest((guard.ROOT/name).read_bytes()),new['files'][name]['candidate_sha256'])

if __name__=='__main__': unittest.main(verbosity=2)
