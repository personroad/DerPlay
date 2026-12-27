#!/usr/bin/env python3
"""Compile actual BrowserDisplay and local decoder-list reader with portable fixtures.
AudioToolbox calls are simulated; this does not validate Apple runtime hardware.
"""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
server=(root/'App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift').read_text()
media=(root/'App/Protocols/CarPlay/Media/CarPlayMediaSession.swift').read_text()
report=server[server.index('struct BrowserDisplay:'):server.index('/// Browser page options')]
reader=host[host.index('    private static func localDecodeFormats()'):host.index('    private func configureDisplay(')].replace('private static func','static func',1)
fixture='''import Foundation
'''+report+'''
func makeReport(_ rate: Double?, _ channels: Int?, _ maxChannels: Int?, _ aac: Bool?) -> BrowserDisplay {
    BrowserDisplay(width:1280,height:720,screenWidth:nil,screenHeight:nil,devicePixelRatio:1,refreshHz:60,supportsH264:true,pcmFloat32:true,audioRate:rate,audioMaxChannels:maxChannels,audioCurrentChannels:channels,supportsAAC:aac,supportsH265:false,fullscreen:false,peer:"fixture")
}
var count=0
for rate in [nil, 0, 44100, 48000, 96000, Double.nan, Double.infinity] as [Double?] {
    for channels in [nil, 0, 1, 2, 3, 8] as [Int?] {
        for maxChannels in [nil, 1, 2, 8] as [Int?] {
            for aac in [nil, true, false] as [Bool?] {
                let report=makeReport(rate,channels,maxChannels,aac)
                let expected: Int? = (channels == 1 || channels == 2) && (maxChannels.map { $0 >= channels! } ?? true) && (rate == 44100 || rate == 48000) ? Int(rate!) : nil
                precondition(report.nativeMusicRate == expected)
                precondition(report.supportsAAC == aac && report.audioCurrentChannels == channels && report.audioMaxChannels == maxChannels)
                count+=1
            }
        }
    }
}
var current: BrowserDisplay? = makeReport(48000,2,2,true)
precondition(current?.nativeMusicRate == 48000 && current?.supportsAAC == true)
current=makeReport(nil,nil,nil,nil)
precondition(current?.nativeMusicRate == nil && current?.supportsAAC == nil && current?.audioCurrentChannels == nil)
current=makeReport(44100,1,1,false)
precondition(current?.nativeMusicRate == 44100 && current?.supportsAAC == false)
current=nil
precondition(current?.nativeMusicRate == nil && current?.supportsAAC == nil)
print("PASS: \\(count) actual report mapping vectors and replacement/retirement cases")

typealias AudioFormatID = UInt32
let kAudioFormatProperty_DecodeFormatIDs: UInt32 = 1
let noErr: Int32 = 0
let kAudioFormatMPEG4AAC: UInt32 = 10
let kAudioFormatLinearPCM: UInt32 = 20
var infoSize: UInt32 = 0
var resultSize: UInt32 = 0
var infoStatus: Int32 = 0
var resultStatus: Int32 = 0
var infoCalls = 0, resultCalls = 0
var available: [UInt32] = []
func AudioFormatGetPropertyInfo(_ id: UInt32, _ specSize: UInt32, _ spec: UnsafeRawPointer?, _ size: inout UInt32) -> Int32 {
    infoCalls+=1; size=infoSize; return infoStatus
}
func AudioFormatGetProperty(_ id: UInt32, _ specSize: UInt32, _ spec: UnsafeRawPointer?, _ size: inout UInt32, _ output: UnsafeMutableRawPointer) -> Int32 {
    resultCalls+=1
    for (i,v) in available.prefix(Int(size)/4).enumerated() { output.storeBytes(of:v,toByteOffset:i*4,as:UInt32.self) }
    size=resultSize; return resultStatus
}
struct Probe {
'''+reader+'''}
func check(_ values:[UInt32], _ initial:UInt32, _ returned:UInt32, _ iStatus:Int32, _ rStatus:Int32, _ expectedAAC:Bool?, _ expectedPCM:Bool?, _ reads:Int) {
    available=values; infoSize=initial; resultSize=returned; infoStatus=iStatus; resultStatus=rStatus; infoCalls=0; resultCalls=0
    let formats=Probe.localDecodeFormats()
    precondition(formats?.contains(kAudioFormatMPEG4AAC) == expectedAAC)
    precondition(formats?.contains(kAudioFormatLinearPCM) == expectedPCM)
    precondition(infoCalls==1 && resultCalls==reads)
}
check([10,20],8,8,0,0,true,true,1)
check([10],4,4,0,0,true,false,1)
check([20],4,4,0,0,false,true,1)
check([30],4,4,0,0,false,false,1)
check([10,20],8,4,0,0,true,false,1)
check([],0,0,0,0,nil,nil,0)
check([],3,3,0,0,nil,nil,0)
check([],4,4,-1,0,nil,nil,0)
check([10],4,8,0,0,nil,nil,1)
check([10],4,3,0,0,nil,nil,1)
check([10],4,4,0,-1,nil,nil,1)
print("PASS: 11 simulated system query cases; one list read for both codecs, unknown preserved")
'''
assert host.count('Self.localDecodeFormats()')==1
assert 'reportedLocalAAC = decodeFormats?.contains(kAudioFormatMPEG4AAC)' in host
assert 'reportedLocalPCM = decodeFormats?.contains(kAudioFormatLinearPCM)' in host
assert 'reportedBrowserDisplay = display' in host and 'reportedBrowserDisplay = nil' in host
assert 'let browserAudioReport = config.browserAudio && primaryViewer != nil ? reportedBrowserDisplay : nil' in host
for old in ['reportedBrowserMusicRate','reportedBrowserCurrentChannels','reportedBrowserMaximumChannels','reportedBrowserPCMFloat32','reportedBrowserAAC','localDecodeCapability']:
    assert old not in host
assert 'if voiceMicAdmitted, callPlayback == nil, voice != nil, privateVehicleVoice,' in media
assert 'codec: negotiatedFormatName' in media
assert media.count('let negotiatedFormatName =')==1
with tempfile.TemporaryDirectory() as tmp:
    p=Path(tmp)/'main.swift';p.write_text(fixture);subprocess.run(['swift',str(p)],check=True)
print('PASS: current viewer, stop/retirement, codec and private voice source wiring checks (static)')
