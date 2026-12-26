#!/usr/bin/env python3
"""Compile actual browser touch case with a recording client, not a transport test."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
s = (root/'App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift').read_text()
case = s[s.index('        case "touches":'):s.index('        case "control":')]
fixture = r'''
import Foundation
struct TouchPoint: Equatable { let id: Int; let x: Double; let y: Double }
enum WebSocketError: Error { case invalidTouch }
final class Client { var touching = false; var reports: [[TouchPoint]] = [] }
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
try receive(["points":[point(1),point(2)]], client:c)
precondition(c.touching && c.reports.last!.map(\.id) == [1,2])
for bad in [[point(1),point(1,0.9)], [point(1,.nan)], [point(256)]] {
 do { try receive(["points":bad],client:c); fatalError("invalid accepted") }
 catch WebSocketError.invalidTouch {}
 precondition(c.touching && c.reports.count == 1)
}
try receive(["points":[point(2),point(1)]],client:c)
precondition(c.reports.last!.map(\.id) == [2,1])
try receive(["points": [[String:Any]]()],client:c)
precondition(!c.touching && c.reports.last!.isEmpty)
try receive(["points": [[String:Any]]()],client:c)
precondition(c.reports.count == 3)
print("PASS browser touch snapshot validation")
'''
with tempfile.TemporaryDirectory() as d:
 p=Path(d)/'main.swift'; p.write_text(fixture)
 subprocess.run(['swift',str(p)],check=True)
