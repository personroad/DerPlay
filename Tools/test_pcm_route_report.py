from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
for name in ['App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift','App/Localization/Receiver.en.html']:
 s=(root/name).read_text(); fn=s.split('function audioRouteReport(){',1)[1].split('function sendDisplay(){',1)[0]
 subprocess.run(['node','-e','let audioContext=null; function audioRouteReport(){'+fn+'''
 const a=require('node:assert/strict');a.deepEqual(audioRouteReport(),{});
 audioContext={sampleRate:44100,destination:{maxChannelCount:6,channelCount:2},createBuffer(){}};
 a.deepEqual(audioRouteReport(),{pcmFloat32:true,audioRate:44100,audioMaxChannels:6,audioCurrentChannels:2});
 audioContext={sampleRate:NaN,destination:{maxChannelCount:0}};
 a.deepEqual(audioRouteReport(),{pcmFloat32:false,audioRate:null,audioMaxChannels:null,audioCurrentChannels:null});
 audioContext={sampleRate:48000,destination:{maxChannelCount:8,channelCount:1.5},createBuffer(){}};
 a.deepEqual(audioRouteReport(),{pcmFloat32:true,audioRate:48000,audioMaxChannels:8,audioCurrentChannels:null});
 audioContext.destination.channelCount=1;
 a.equal(audioRouteReport().audioCurrentChannels,1);
 '''],check=True)
 assert '...audioRouteReport()' in s
 print(name,'5 route cases passed')
