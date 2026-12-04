"""R417 portable policy execution and production integration; no iOS device claims."""
import subprocess
import tempfile
import unittest
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
AUDIO = (ROOT/'App/CarPlayAudio.swift').read_text()
SERVER = (ROOT/'App/VideoOutputServer.swift').read_text()
MEDIA = (ROOT/'App/CarPlayMediaSession.swift').read_text()
NATIVE = (ROOT/'App/NativeReceiver.swift').read_text()

class BrowserAudioRouteTests(unittest.TestCase):
    def test_shared_route_policy(self):
        # Execute the actual platform-independent policy compiled from production.
        policy = AUDIO.split('final class BrowserMediaRouteState {', 1)[1].split('final class CarPlayAudio {',1)[0]
        main = '''
let r = BrowserMediaRouteState()
var events: [BrowserMediaRouteState.Destination] = []
r.onChange = { events.append($0) }
precondition(r.destination == .browser)
precondition(r.observe(.physical, allowPhysicalSelection: true) == .browser)
precondition(r.observe(.other, allowPhysicalSelection: true) == .browser)
precondition(r.observe(.carAudio, allowPhysicalSelection: true) == .browser)
precondition(r.observe(.physical, allowPhysicalSelection: false) == .browser)
precondition(events.isEmpty)
precondition(r.observe(.physical, allowPhysicalSelection: true) == .local)
precondition(r.observe(.physical, allowPhysicalSelection: true) == .local)
precondition(events == [.local])
precondition(r.observe(.other, allowPhysicalSelection: true) == .hold)
precondition(r.observe(.other, allowPhysicalSelection: true) == .hold)
precondition(r.observe(.physical, allowPhysicalSelection: false) == .hold)
precondition(r.observe(.physical, allowPhysicalSelection: true) == .local)
precondition(r.observe(.carAudio, allowPhysicalSelection: true) == .browser)
precondition(events == [.local, .hold, .local, .browser])
let replacement = BrowserMediaRouteState()
precondition(replacement.observe(.physical, allowPhysicalSelection: true) == .browser)
print("R417 route policy PASS")
'''
        with tempfile.TemporaryDirectory() as t:
            f=Path(t)/'main.swift'; f.write_text('final class BrowserMediaRouteState {'+policy+main)
            exe=Path(t)/'smoke'
            subprocess.run(['swiftc','-swift-version','5',str(f),'-o',str(exe)],check=True,timeout=60)
            self.assertIn('PASS',subprocess.check_output([str(exe)],text=True,timeout=10))

    def test_one_sink_and_voice_privacy(self):
        receive=AUDIO.split('private func receive(_ wire: Data)',1)[1].split('private func shouldGuardCarAudio',1)[0]
        self.assertLess(receive.index('handleOutputRouteChange()'), receive.index('if let onBrowserAudio, forwardBrowser'))
        self.assertIn('browserDestination == .hold { return }',receive)
        self.assertIn('onBrowserAudio(buffer, browserTimestamp(packet.timestamp, arrival: arrival))\n                return',receive)
        self.assertIn('guard browserDestination == .local else { return }',receive)
        self.assertIn('shouldGuardCarAudio(AVAudioSession.sharedInstance().currentRoute.outputs)',receive)
        self.assertIn('!requestsMicrophone, !["telephony", "speechrecognition"].contains(audioType)',MEDIA)
        self.assertIn('output.browserRouteState = browserAudioRoute',MEDIA)
        self.assertIn('mayLoopBackLocally, let browserRouteState',AUDIO)
        self.assertIn('!Self.hasSpeakerOverride && Self.duplexOwners.isEmpty && Self.pendingMicrophoneStops == 0',AUDIO)
        handler=AUDIO.split('private func handleOutputRouteChange(',1)[1].split('private func suppressLocalMediaForCarAudio',1)[0]
        self.assertIn('resetLocalPlaybackForRouteChange()',handler)
        self.assertNotIn('overrideOutputAudioPort(',handler)
        self.assertNotIn('setActive(',handler)
        self.assertNotIn('setCategory(',handler)

    def test_browser_grant_lifecycle(self):
        append=SERVER.split('func appendAudio(',1)[1].split('func updateOutputSize',1)[0]
        self.assertIn('self.browserAudioRouteID == routeID',append)
        self.assertIn('self.browserAudioRouteEnabled',append)
        self.assertIn('client.audioGranted',append)
        self.assertIn('self.primaryBrowser',append)
        setter=SERVER.split('func setBrowserAudioRoute(',1)[1].split('func endBrowserAudioRouteSession',1)[0]
        self.assertIn('self.browserAudioRouteID == id',setter)
        self.assertIn('refreshAudioGrant(client, force: true)',setter)
        grant=SERVER.split('private func refreshAudioGrant',1)[1].split('private func updatePrimaryDisplay',1)[0]
        self.assertIn('browserAudioRouteEnabled',grant)
        self.assertIn('client.id == primaryBrowser',grant)
        self.assertIn('self?.videoOutput.setBrowserAudioRoute(routeID, enabled: destination == .browser)',NATIVE)
        self.assertIn('videoOutput.beginBrowserAudioRouteSession(routeID)',NATIVE)
        self.assertIn('routeID: routeID)',NATIVE)
        self.assertIn('browserAudioRouteID = nil; browserAudioRouteEnabled = false',SERVER)
        self.assertGreaterEqual(NATIVE.count('endBrowserAudioRouteSession(media.browserAudioRouteID)'),2)

    def test_both_browser_pages_keep_background_audio_and_clear_revoked_grant(self):
        for path in ('App/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
            page=(ROOT/path).read_text()
            can=page.split('function canStartAudio(){',1)[1].split('\n',1)[0]
            self.assertIn('audioStarted',can)
            self.assertNotIn('document.hidden',can)
            packet=page.split('function onAudioPacket(u){',1)[1].split('function videoClock()',1)[0]
            self.assertIn('drainAudio()',packet)
            self.assertIn('if(wasActive)drainAudio()',page)
            self.assertIn('if(!audioGranted)clearAudioPlayback()',page)
            self.assertIn('audioPackets=[];audioSchedule.clear()',page)
            self.assertIn('source.stop()',page)
            self.assertIn('#status.ok{display:none}',page)
            self.assertNotIn('id="fullscreen"',page)
            self.assertNotIn('id="stats"',page)
            self.assertIn("type:'playerStats'",page)
