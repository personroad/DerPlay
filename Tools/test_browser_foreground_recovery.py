#!/usr/bin/env python3
"""Exercise actual foreground recovery and heartbeat watchdog in both receiver languages."""
from pathlib import Path
import subprocess
ROOT=Path(__file__).resolve().parents[1]
for path in ('App/DerPlay/Outputs/BrowserAndAirPlay/BrowserReceiverPage.swift','App/Localization/Receiver.en.html'):
    text=(ROOT/path).read_text()
    recovery=text.split('let lastForegroundRecovery=',1)[1].split("window.addEventListener('pageshow'",1)[0]
    watchdog=text.split('function ping(){',1)[1].split("window.addEventListener('online'",1)[0]
    fixture=r'''
const assert=require('node:assert/strict');
let now=100000, document={hidden:false}, performance={now:()=>now};
let ws={readyState:1,bufferedAmount:0}, readyAt=80000, lastSocketMessageAt=80000, socketOpenedAt=80000;
let fmt=null,retryTimer=0,useWebCodecs=true,decoder={},wcWaiting=false,media=null,jumpOnKey=false,lastPingRTT=null;
let restarts=0,boots=0,pings=0,keys=0,audio=0,watchdog;
const video={play:()=>Promise.resolve()};
function nowUs(){return now*1000} function send(m){if(m.type==='ping')pings++}
function setInterval(fn){watchdog=fn} function clearTimeout(){} function boot(){boots++}
function restart(){restarts++} function ensureAudioPlayback(){audio++} function askKey(){keys++}
'''
    tests=r'''
recoverForeground(); assert.equal(lastSocketMessageAt,now);assert.equal(readyAt,now);assert.equal(wcWaiting,true);
assert.equal(pings,1);watchdog();assert.equal(restarts,0);
recoverForeground();assert.equal(pings,2); // only watchdog added a ping
now+=1000;fmt={};useWebCodecs=false;media={};recoverForeground();assert.equal(jumpOnKey,true);assert.equal(keys,1);
now+=31000;recoverForeground();assert.equal(restarts,1);
now+=1000;retryTimer=7;recoverForeground();assert.equal(boots,1);assert.equal(retryTimer,0);
now+=1000;document.hidden=true;recoverForeground();assert.equal(boots,1);assert.equal(restarts,1);
console.log('PASS: foreground grace, watchdog, duplicate event, MSE, stale socket, retry and hidden tab');
'''
    subprocess.run(['node','-'],input=fixture+'function ping(){'+watchdog+'let lastForegroundRecovery='+recovery+tests,text=True,check=True)
    print(path,flush=True)
