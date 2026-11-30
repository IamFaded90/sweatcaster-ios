import Foundation

/// Local receive-only WebRTC page. Pairing credentials never enter JavaScript.
enum RemoteDesktopPage {
    static let html = #"""
    <!doctype html><html lang="da"><head><meta charset="utf-8">
    <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; media-src blob:; connect-src 'none'">
    <style>
    *{box-sizing:border-box}html,body{margin:0;width:100%;height:100%;background:#101b30;color:#eef4ff;font:16px -apple-system,sans-serif;overflow:hidden}
    #stage{position:absolute;inset:0;touch-action:none}video{width:100%;height:100%;object-fit:contain;pointer-events:none}
    #hint{position:absolute;inset:0;display:grid;place-content:center;text-align:center;padding:24px;color:#bdd4f6;pointer-events:none}
    #play{display:none;position:absolute;left:50%;top:50%;transform:translate(-50%,-50%);border:0;border-radius:18px;padding:18px 24px;background:#8dbaff;color:#0c1c34;font:600 17px -apple-system}
    #dot{display:none;position:absolute;width:12px;height:12px;border-radius:50%;border:2px solid white;background:#438fff;pointer-events:none;transform:translate(-50%,-50%)}
    </style></head><body>
    <div id="stage"><video id="video" autoplay playsinline></video><div id="hint">Start Live PC for at se skærmen her.</div><i id="dot"></i></div>
    <button id="play">Afspil livevideo og lyd</button>
    <script>
    (()=>{
      'use strict';
      const video=document.getElementById('video'),stage=document.getElementById('stage'),hint=document.getElementById('hint'),dot=document.getElementById('dot'),play=document.getElementById('play');
      const post=(type,data={})=>window.webkit.messageHandlers.livePC.postMessage({type,...data});
      let pc=null,channel=null,statsTimer=null,epoch=0,dragging=false,touch=null,lastMove=0,lastTap=0,lastPoint=null;
      let lastFrames=0,lastBytes=0,lastStatsTime=0;
      function point(clientX,clientY){
        if(!video.videoWidth||!video.videoHeight)return null;
        const box=stage.getBoundingClientRect(),scale=Math.min(box.width/video.videoWidth,box.height/video.videoHeight);
        const w=video.videoWidth*scale,h=video.videoHeight*scale;
        const x=(clientX-box.left-(box.width-w)/2)/w,y=(clientY-box.top-(box.height-h)/2)/h;
        return x>=0&&x<=1&&y>=0&&y<=1?{x,y}:null;
      }
      function send(action){
        if(channel&&channel.readyState==='open'&&channel.bufferedAmount<16384){channel.send(JSON.stringify(action));return true;}
        return false;
      }
      function finishDrag(){if(dragging)send({type:'release'});dragging=false;}
      function close(){
        ++epoch;finishDrag();touch=null;clearInterval(statsTimer);statsTimer=null;
        if(pc){pc.onconnectionstatechange=null;pc.close();pc=null;}channel=null;
        video.pause();video.srcObject=null;dot.style.display='none';play.style.display='none';
      }
      async function start(audio){
        close();const run=epoch;hint.textContent='Forbinder livevideo…';hint.style.display='grid';
        if(!window.RTCPeerConnection){post('error',{message:'Denne iPhone kunne ikke åbne WebRTC.'});return;}
        try{
          const peer=new RTCPeerConnection({iceServers:[]});pc=peer;
          peer.addTransceiver('video',{direction:'recvonly'});
          if(audio)peer.addTransceiver('audio',{direction:'recvonly'});
          channel=peer.createDataChannel('faded-input',{ordered:true});
          channel.onmessage=e=>{try{const value=JSON.parse(e.data);if(value.error)post('notice',{message:value.error});}catch(_){}};
          const stream=new MediaStream();video.srcObject=stream;video.muted=!audio;
          peer.ontrack=e=>{stream.addTrack(e.track);video.play().catch(()=>{play.style.display='block';});};
          peer.onconnectionstatechange=()=>{
            if(run!==epoch)return;
            post('state',{state:peer.connectionState});
            if(peer.connectionState==='failed'){post('error',{message:'Liveforbindelsen blev afbrudt. Tjek Wi-Fi eller Tailscale og start igen.'});}
          };
          await peer.setLocalDescription(await peer.createOffer());
          await new Promise((resolve,reject)=>{
            if(peer.iceGatheringState==='complete'){resolve();return;}
            const timeout=setTimeout(()=>{cleanup();reject(new Error('ICE timeout'));},7000);
            const check=()=>{if(peer.iceGatheringState==='complete'){cleanup();resolve();}};
            const cleanup=()=>{clearTimeout(timeout);peer.removeEventListener('icegatheringstatechange',check);};
            peer.addEventListener('icegatheringstatechange',check);
          });
          if(run!==epoch)return;
          post('offer',{sdp:peer.localDescription.sdp});
          lastFrames=lastBytes=lastStatsTime=0;
          statsTimer=setInterval(async()=>{
            if(run!==epoch||peer.connectionState!=='connected')return;
            try{const stats=await peer.getStats();stats.forEach(r=>{
              if(r.type==='inbound-rtp'&&(r.kind==='video'||r.mediaType==='video')){
                const elapsed=(r.timestamp-lastStatsTime)/1000;
                if(lastStatsTime&&elapsed>0)post('stats',{fps:Math.round(((r.framesDecoded||0)-lastFrames)/elapsed),kbps:Math.round((r.bytesReceived-lastBytes)*8/elapsed/1000)});
                lastFrames=r.framesDecoded||0;lastBytes=r.bytesReceived;lastStatsTime=r.timestamp;
              }
            });}catch(_){}
          },2000);
        }catch(_){if(run===epoch)post('error',{message:'Videoopkoblingen kunne ikke oprettes. Prøv igen.'});}
      }
      video.onloadeddata=()=>{hint.style.display='none';post('frame');};
      play.onclick=()=>{video.play().then(()=>{play.style.display='none';}).catch(()=>post('notice',{message:'Tryk igen for at tillade lyd.'}));};
      stage.addEventListener('pointerdown',e=>{
        if(e.pointerType==='touch')return;
        const p=point(e.clientX,e.clientY);if(!p)return;
        stage.setPointerCapture(e.pointerId);dragging=send({type:'down',...p});
      });
      stage.addEventListener('pointermove',e=>{
        if(e.pointerType==='touch'||!dragging||performance.now()-lastMove<40)return;
        const p=point(e.clientX,e.clientY);if(p){send({type:'move',...p});lastMove=performance.now();}
      });
      stage.addEventListener('pointerup',e=>{if(e.pointerType!=='touch')finishDrag();});
      stage.addEventListener('pointercancel',finishDrag);
      stage.addEventListener('contextmenu',e=>{e.preventDefault();const p=point(e.clientX,e.clientY);if(p)send({type:'rightClick',...p});});
      stage.addEventListener('wheel',e=>{e.preventDefault();const p=point(e.clientX,e.clientY);if(p)send({type:'scroll',...p,amount:e.deltaY>0?-2:2});},{passive:false});
      stage.addEventListener('touchstart',e=>{
        e.preventDefault();
        if(e.touches.length===2){finishDrag();touch={two:true,y:e.touches[0].clientY};return;}
        const t=e.touches[0],p=point(t.clientX,t.clientY);if(!p)return;
        touch={x:t.clientX,y:t.clientY,p,start:performance.now(),moved:false};
        dot.style.left=t.clientX-stage.getBoundingClientRect().left+'px';dot.style.top=t.clientY-stage.getBoundingClientRect().top+'px';dot.style.display='block';
      },{passive:false});
      stage.addEventListener('touchmove',e=>{
        e.preventDefault();if(!touch)return;
        const t=e.touches[0];
        if(touch.two){
          if(e.touches.length!==2)return;
          const dy=t.clientY-touch.y,p=point(t.clientX,t.clientY);
          if(Math.abs(dy)>18&&p){send({type:'scroll',...p,amount:dy>0?2:-2});touch.y=t.clientY;}return;
        }
        const p=point(t.clientX,t.clientY);if(!p)return;
        if(!touch.moved&&Math.hypot(t.clientX-touch.x,t.clientY-touch.y)>8){
          touch.moved=true;dragging=send({type:'down',...touch.p});
        }
        if(dragging&&performance.now()-lastMove>40){send({type:'move',...p});lastMove=performance.now();}
        dot.style.left=t.clientX-stage.getBoundingClientRect().left+'px';dot.style.top=t.clientY-stage.getBoundingClientRect().top+'px';
      },{passive:false});
      stage.addEventListener('touchend',e=>{
        e.preventDefault();if(!touch)return;
        if(dragging)finishDrag();
        else if(!touch.two&&!touch.moved){
          const now=performance.now(),held=now-touch.start>550;
          const double=!held&&now-lastTap<350&&lastPoint&&Math.hypot(touch.x-lastPoint.x,touch.y-lastPoint.y)<20;
          // A second click completes a Windows double-click; do not add two more clicks.
          send({type:held?'rightClick':'click',...touch.p});
          lastTap=double?0:now;lastPoint={x:touch.x,y:touch.y};
        }
        touch=null;dot.style.display='none';
      },{passive:false});
      stage.addEventListener('touchcancel',()=>{finishDrag();touch=null;dot.style.display='none';});
      window.addEventListener('blur',finishDrag);
      document.addEventListener('visibilitychange',()=>{if(document.hidden){close();post('ended');}});
      window.livePC={start,accept:async value=>{try{if(pc)await pc.setRemoteDescription(value);}catch(_){post('error',{message:'PC’ens videosvar kunne ikke åbnes.'});}},
        stop:()=>{close();hint.textContent='Live PC er stoppet.';hint.style.display='grid';},command:send,
        mute:value=>{video.muted=value;}};
      post('ready');
    })();
    </script></body></html>
    """#
}
