from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
for name in ['App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift','App/Localization/Receiver.en.html']:
 s=(root/name).read_text(); probe=s.split('async function probeAAC(){',1)[1].split('let codecProbeGeneration',1)[0]
 js='async function probeAAC(){'+probe+'''
(async()=>{
 const assert=require('node:assert/strict');
 assert.equal(await probeAAC(),null);
 globalThis.AudioDecoder={}; assert.equal(await probeAAC(),null);
 AudioDecoder.isConfigSupported=async c=>{assert.deepEqual(c,{codec:'mp4a.40.2',sampleRate:48000,numberOfChannels:2,description:new Uint8Array([0x11,0x90])});return {supported:true}};
 assert.equal(await probeAAC(),true);
 AudioDecoder.isConfigSupported=async()=>({supported:false});assert.equal(await probeAAC(),false);
 AudioDecoder.isConfigSupported=async()=>{throw Error('unavailable')};assert.equal(await probeAAC(),null);
 AudioDecoder.isConfigSupported=async()=>({});assert.equal(await probeAAC(),null);
})().catch(e=>{console.error(e);process.exitCode=1});
'''
 subprocess.run(['node','-e',js],check=True)
 assert 'aac:aacOk' in s and 'if(generation!==codecProbeGeneration)return;aacOk=value;sendDisplay()' in s
 print(name, '6 probe cases and report wiring passed')
server=(root/'App/DerPlay/Outputs/BrowserAndAirPlay/VideoOutputServer.swift').read_text(); host=(root/'App/DerPlay/UI/ReceiverViewController.swift').read_text()
assert 'supportsAAC: bool("aac")' in server
assert 'CFGetTypeID(value) == CFBooleanGetTypeID()' in server
assert 'reportedBrowserDisplay = display' in host
assert 'config.browserAAC48 = browserAudioReport?.supportsAAC' in host
assert 'reportedLocalAAC = decodeFormats?.contains(kAudioFormatMPEG4AAC)' in host
assert 'kAudioFormatProperty_DecodeFormatIDs' in host
print('Swift source wiring checks passed (not Apple runtime tests)')
