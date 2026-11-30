// Test the shipped page's gestures, letterboxing and cleanup, without a real PC.
const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const swift = fs.readFileSync('App/RemoteDesktopPage.swift','utf8');
const script = swift.match(/<script>\s*([\s\S]*?)\s*<\/script>/)[1];
const listeners={}, sent=[], notices=[];
const nodes={stage:{getBoundingClientRect:()=>({left:0,top:0,width:400,height:400}),
  addEventListener:(type,fn)=>listeners[type]=fn,setPointerCapture:()=>{}},
  video:{videoWidth:1920,videoHeight:1080,play:async()=>{},pause:()=>{}},
  hint:{style:{}},dot:{style:{}},play:{style:{}}};
const context={document:{getElementById:id=>nodes[id],addEventListener:()=>{}},performance:{now:()=>Date.now()},
  window:{webkit:{messageHandlers:{livePC:{postMessage:x=>notices.push(x)}}},addEventListener:()=>{}},
  setInterval:()=>1,clearInterval:()=>{},setTimeout,clearTimeout,MediaStream:class{addTrack(){}},
  RTCPeerConnection:class{
    constructor(){this.iceGatheringState='complete';this.connectionState='connected';}
    addTransceiver(){} createDataChannel(){return {readyState:'open',bufferedAmount:0,send:x=>sent.push(JSON.parse(x))};}
    async setLocalDescription(){this.localDescription={sdp:'v=0'};} async createOffer(){return {};}
    close(){} async setRemoteDescription(){} async getStats(){return new Map();}
  }};
context.window.RTCPeerConnection=context.RTCPeerConnection;
vm.createContext(context);vm.runInContext(script,context);
(async()=>{
  assert.equal(notices[0].type,'ready');
  await context.window.livePC.start(true);
  assert.equal(notices.at(-1).type,'offer');
  listeners.pointerdown({pointerType:'mouse',clientX:100,clientY:5,pointerId:1});
  assert.equal(sent.length,0,'letterbox must not click the desktop');
  listeners.pointerdown({pointerType:'mouse',clientX:200,clientY:200,pointerId:2});
  assert.deepEqual(sent.at(-1),{type:'down',x:.5,y:.5});
  listeners.pointerup({pointerType:'mouse'});assert.equal(sent.at(-1).type,'release');
  listeners.touchstart({preventDefault(){},touches:[{clientX:200,clientY:200}]});
  listeners.touchend({preventDefault(){}});assert.deepEqual(sent.at(-1),{type:'click',x:.5,y:.5});
  context.window.livePC.command({type:'key',key:'ctrl+l'});assert.equal(sent.at(-1).key,'ctrl+l');
  context.window.livePC.mute(true);assert.equal(nodes.video.muted,true);
  const count=sent.length;context.window.livePC.stop();
  context.window.livePC.command({type:'key',key:'enter'});assert.equal(sent.length,count);
  assert.equal(nodes.video.srcObject,null);
  console.log('8 live-page checks passed: bridge, offer, letterbox, drag release, tap, keys, audio mute, cleanup.');
})().catch(e=>{console.error(e);process.exitCode=1;});
