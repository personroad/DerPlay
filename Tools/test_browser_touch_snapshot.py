#!/usr/bin/env python3
"""Compile actual browser touch case with a recording client, not a transport test."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
s = (root/'App/DerPlay/Outputs/Browser/VideoOutputServer.swift').read_text()
case = s[s.index('        case "touches":'):s.index('        case "control":')]
fixture = r'''
import Foundation
struct TouchPoint: Equatable { let id: Int; let x: Double; let y: Double }
enum WebSocketError: Error { case invalidTouch }
final class Client { var touching = false; var streamStarted = false; var reports: [[TouchPoint]] = [] }
func emitTouches(_ points: [TouchPoint], from client: Client, capture: Int) { client.reports.append(points) }
func receive(_ object: [String: Any], client: Client) throws {
 let capture = 0
 switch "touches" {
''' + case + r'''
 default: break
 }
}
func point(_ id: Int, _ x: Double = 0.5) -> [String: Any] { ["id":id,"x":x,"y":0.5] }
let c = Client()
try receive(["points":[point(1)]], client:c)
precondition(!c.touching && c.reports.isEmpty)
c.streamStarted = true
try receive(["points":[point(1),point(2)]], client:c)
precondition(c.touching && c.reports.last!.map(\.id) == [1,2])
for bad in [[point(1),point(1,0.9)], [point(1,.nan)], [point(256)]] {
 do { try receive(["points":bad],client:c); fatalError("invalid accepted") }
 catch WebSocketError.invalidTouch {}
 precondition(c.touching && c.reports.count == 1)
}
try receive(["points":[point(2),point(1)]],client:c)
precondition(c.reports.last!.map(\.id) == [2,1])
c.streamStarted = false
try receive(["points": [[String:Any]]()],client:c)
precondition(!c.touching && c.reports.last!.isEmpty)
try receive(["points": [[String:Any]]()],client:c)
precondition(c.reports.count == 3)
print("PASS browser touch snapshot validation")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift'; p.write_text(fixture)
 subprocess.run(['swift',str(p)],check=True)

# Exercise the exact browser geometry and pointer handlers, in both languages.
for name in ('App/DerPlay/Outputs/Browser/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    page=(root/name).read_text()
    actual=page[page.index('const fingers=new Map()'):page.index("touchLayer.addEventListener('contextmenu'")]
    js=r'''
const assert=require('node:assert/strict');
let shown=false,useWebCodecs=true,showTouches=false,hold={hidden:true};
let rect={left:10,top:20,width:1000,height:1000};
let view={hidden:false,width:1600,height:900,getBoundingClientRect:()=>rect};
let video={hidden:false,videoWidth:900,videoHeight:1600,getBoundingClientRect:()=>rect};
const handlers={},reports=[];
const touchLayer={addEventListener:(k,v)=>handlers[k]=v,setPointerCapture:()=>{}};
function send(o){reports.push(o)}function wake(){}
function event(x,y,id=1){return{clientX:x,clientY:y,pointerId:id,preventDefault:()=>{}}}
'''+actual+r'''
handlers.pointerdown(event(510,520));assert.equal(reports.length,0);
shown=true;touchPictureReady=true;
handlers.pointerdown(event(510,25));assert.equal(reports.length,0); // upper letterbox
handlers.pointerdown(event(510,520));assert.equal(reports.length,1);
assert.deepEqual(reports[0].points,[{id:0,x:0.5,y:0.5}]);
handlers.pointermove(event(-20,1100));assert.equal(reports.at(-1).points[0].x,0);assert.equal(reports.at(-1).points[0].y,1);
handlers.pointerup(event(-20,1100));assert.deepEqual(reports.at(-1).points,[]);
const count=reports.length;
hold.hidden=false;handlers.pointerdown(event(510,520));assert.equal(reports.length,count);hold.hidden=true;
touchPictureReady=false;handlers.pointerdown(event(510,520));assert.equal(reports.length,count);touchPictureReady=true;
view.width=0;handlers.pointerdown(event(510,520));assert.equal(reports.length,count);view.width=1600;
useWebCodecs=false;handlers.pointerdown(event(12,520));assert.equal(reports.length,count); // left letterbox in portrait
handlers.pointerdown(event(510,520));assert.equal(reports.at(-1).points[0].x,0.5);
clearBrowserTouches();assert.deepEqual(reports.at(-1).points,[]);assert.equal(fingers.size,0);
console.log('PASS actual browser portrait/landscape geometry, black bars, held move clamp, no-picture gate, release');
'''
    subprocess.run(['node','-'],input=js,text=True,check=True)
