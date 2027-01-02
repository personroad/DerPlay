#!/usr/bin/env python3
"""Compile production preflight one-shot gate and browser configuration commit.
The simulated owner queue/clients are not Apple sockets or a CarPlay session.
"""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
receiver = (root/'App/Protocols/CarPlay/Receiver/NativeReceiver.swift').read_text()
server = (root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
host = (root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
def part(s, a, b):
    i=s.index(a); return s[i:s.index(b,i)]
gate = part(receiver, '    private var browserPreflightFinish:', '    func start(configuration:').replace('private ', '')
commit = part(server, '    func commitInitialConfiguration(', '    func start(port:')
fixture = '''import Foundation
final class Runtime { var generation=UUID(); func isCurrent(_ run: UUID)->Bool { generation==run } }
final class Receiver { let runtime=Runtime()
'''+gate+'''}
final class Client { var streamStarted=false }
final class Browser {
    let queue=DispatchQueue(label:"fixture.browser")
    var clients=[UUID:Client](), width=800, height=480, fps=30, browserAudio=true, format: Int?=nil
'''+commit+'''}
let receiver=Receiver(), old=receiver.runtime.generation
var finished=0
receiver.browserPreflightFinish={finished+=1}
receiver.finishBrowserPreflight(run:UUID()); precondition(finished==0)
receiver.finishBrowserPreflight(run:old); receiver.finishBrowserPreflight(run:old); precondition(finished==1)
receiver.runtime.generation=UUID(); receiver.browserPreflightFinish={finished+=1}
receiver.finishBrowserPreflight(run:old); precondition(finished==1)
receiver.finishBrowserPreflight(run:receiver.runtime.generation); precondition(finished==2)
receiver.browserPreflightFinish=nil; receiver.finishBrowserPreflight(run:receiver.runtime.generation); precondition(finished==2)
let browser=Browser(), client=Client(), id=UUID(); browser.clients[id]=client
var commits=[Bool]()
func apply(_ audio:Bool=true) { browser.commitInitialConfiguration(width:1600,height:900,fps:53,browserAudio:audio){commits.append($0)}; browser.queue.sync{} }
apply(); precondition(commits==[true] && browser.width==1600 && browser.height==900 && browser.fps==53 && browser.clients[id]===client)
client.streamStarted=true; apply(); precondition(commits.last==false)
client.streamStarted=false; browser.format=1; apply(); precondition(commits.last==false)
browser.format=nil; apply(false); precondition(commits.last==false && browser.browserAudio)
print("PASS: one-shot report/timeout/retired generation gate; listener-preserving initial commit and three rejection conditions")
'''
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'main.swift';p.write_text(fixture)
    subprocess.run(['swiftc','-swift-version','5','-warnings-as-errors',str(p),'-o',str(Path(d)/'test')],check=True)
    subprocess.run([str(Path(d)/'test')],check=True)
branch=part(receiver, '            if let prepareBrowserConfiguration,', '            } else if configuration.carLifePreflightEnabled')
assert 'self.startBrowserOutput' in branch and '.now() + 8' in branch
assert branch.index('self.videoOutput.commitInitialConfiguration') < branch.index('launch(prepared)')
assert 'browserPreflightFinish = nil' in part(receiver,'    private func stopOnQueue()','    private typealias SessionState')
assert 'if !browserAlreadyStarted' in receiver
assert 'self.onBrowserDisplay?(display, viewerID)' in receiver
assert 'if display != nil { onInitialDisplay?() }' in receiver
assert 'self.inputState.configure(width: configuration.width, height: configuration.height)' in receiver
assert 'browserPreparedConfiguration ?? self.carLifePreparedConfiguration ?? config' in host
assert 'reportedScreen != nil, !browserPreflightPending' in host
assert 'self.configureDisplay(&prepared, retainingBrowserDeclaration: retained)' in host and 'self.reportedBrowserDisplay != nil' in host
assert 'prepareBrowserConfiguration: prepareBrowserConfiguration' in host
for path in ('App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    page=(root/path).read_text()
    assert "send({type:'ready'" in page and 'sendDisplay();requestAudio()' in page
    display=part(page,'function sendDisplay(){','if(initialRefreshPending)initialRefreshTimer=')
    assert 'shown' not in display and 'codecProbePending' in display
print('PASS: source wiring; actual Apple source/listener startup remains untested')
