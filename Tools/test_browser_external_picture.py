#!/usr/bin/env python3
"""Exercise real browser picture retirement and HLS, recording network endpoints.
No Network/VideoToolbox/UI or real Apple/device claim.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
server = (root / 'App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift').read_text()

def part(a, b):
    i = server.index(a)
    return server[i:server.index(b, i)]

assert 'externalPictureID = nil' in part('    private func stopOnQueue()', '    private func report(')
actual = part('    func switchBrowserScreen(', '    func append(_ accessUnit:') + part('    private func resetStream(', '    private func cache(')
fixture = r'''
import Foundation
final class Client {
    enum Mode { case raw, webSocket, request }
    var streamStarted: Bool; let mode: Mode; var waitingForIDR: Bool
    init(_ mode: Mode, started: Bool, waiting: Bool) { self.mode=mode; streamStarted=started; waitingForIDR=waiting }
}
final class BrowserFixture {
    let queue=DispatchQueue(label:"browser.picture.fixture")
    var externalPictureID: UUID?
    var lastPictureUs: UInt64? = nil
    var reportedStaleBrowserSource=false
    var parameters=VideoParameterSets(codec:.h264)
    var hls: CarPlayHLS? = nil
    var format: FragmentedMP4.Format?
    var decoderRecord: Data?
    var gop: [Data]=[]; var gopBytes=0
    var clients: [UUID:Client]=[:]
    var closed: [Client]=[]
    var onLog: ((String)->Void)?
    func close(_ client:Client,reason:String?){closed.append(client);clients=clients.filter{$0.value !== client}}
    // ACTUAL
}
@main struct Main {
    static func main(){
        let browser=BrowserFixture(), main=UUID(), map=UUID(), replacement=UUID(), hlsID=UUID()
        let hls=CarPlayHLS(id:hlsID,origin:"http://127.0.0.1:9888")
        let path="/airplay/\(hlsID.uuidString)/"
        let fmt=FragmentedMP4.Format(codecString:"avc1.640028",initializationSegment:Data([1,2]),sampleDuration:1000,timescale:30_000)
        var arrival:UInt64=1_000_000
        func populate() {
            browser.format=fmt;browser.decoderRecord=Data([1,2]);browser.gop=[Data([0x65])];browser.gopBytes=1
            browser.lastPictureUs=arrival;browser.reportedStaleBrowserSource=true
            for n in 0..<91 {
                _=hls.append(sample:Data([0x65]),keyframe:n%30==0,format:fmt,arrivalUs:arrival)
                arrival+=33_334
            }
            precondition(hls.resource(at:path+"index.m3u8") != nil)
        }
        browser.hls=hls
        browser.switchBrowserScreen(codec:.h264,map:false,sourceID:main)
        browser.queue.sync { populate() }
        browser.switchBrowserScreen(codec:.h264,map:true,sourceID:map)
        let active=Client(.webSocket,started:true,waiting:false), raw=Client(.raw,started:false,waiting:false)
        let waiting=Client(.webSocket,started:false,waiting:true), http=Client(.request,started:false,waiting:true)
        browser.queue.sync {
            populate();browser.clients=[UUID():active,UUID():raw,UUID():waiting,UUID():http]
        }
        // A late retirement from the previous display must not discard the map.
        browser.retireExternalPicture(sourceID:main)
        browser.queue.sync {
            precondition(browser.gop.count==1 && browser.externalPictureID==map && browser.closed.isEmpty)
            precondition(hls.resource(at:path+"index.m3u8") != nil)
        }
        // No replacement opening picture has arrived. Old browser/raw GOP and
        // HLS initialization/segments must already be unavailable.
        browser.retireExternalPicture(sourceID:map)
        browser.queue.sync {
            precondition(browser.externalPictureID==nil && browser.gop.isEmpty && browser.gopBytes==0)
            precondition(browser.format==nil && browser.decoderRecord==nil && browser.lastPictureUs==nil && !browser.reportedStaleBrowserSource)
            precondition(browser.closed.count==2 && browser.closed.contains{$0===active} && browser.closed.contains{$0===raw})
            precondition(browser.clients.values.contains{$0===waiting} && browser.clients.values.contains{$0===http})
            precondition(hls.resource(at:path+"index.m3u8")==nil && hls.resource(at:path+"init-1.mp4")==nil)
        }
        browser.switchBrowserScreen(codec:.h264,map:false,sourceID:replacement)
        browser.queue.sync { populate() }
        browser.retireExternalPicture(sourceID:map)
        browser.queue.sync {
            precondition(browser.externalPictureID==replacement && browser.gop.count==1)
            precondition(hls.resource(at:path+"init-2.mp4")?.body==fmt.initializationSegment)
        }
        // A compatible replacement engine may omit an output ID; preserve the
        // existing decoder reset at a screen switch, without claiming ID ownership.
        browser.switchBrowserScreen(codec:.h264,map:true,sourceID:nil)
        browser.queue.sync {
            precondition(browser.externalPictureID==nil && browser.gop.isEmpty)
            precondition(hls.resource(at:path+"index.m3u8")==nil)
        }
        print("PASS: actual browser cache and HLS retire before replacement; old-source retirement cannot evict the current picture; waiting viewers survive")
    }
}
'''
with tempfile.TemporaryDirectory() as temp:
    path=Path(temp)
    (path/'Main.swift').write_text(fixture.replace('// ACTUAL',actual))
    sources=[root/'Sources/DerPlayProtocolCore'/f'{name}.swift' for name in ('Binary','VideoCodec','AnnexB','Localization')]
    subprocess.run(['swiftc','-parse-as-library','-swift-version','5','-warnings-as-errors',*map(str,sources),str(root/'App/DerPlay/Outputs/BrowserAndAirPlay/FragmentedMP4.swift'),str(path/'Main.swift'),'-o',str(path/'smoke')],check=True)
    subprocess.run([str(path/'smoke')],check=True)
