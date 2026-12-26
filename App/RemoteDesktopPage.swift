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
    #dot{display:none;position:absolute;width:38px;height:38px;border-radius:50%;border:2px dashed #ffc98c;background:radial-gradient(circle,#fff 2px,#ffac5344 3px);box-shadow:0 0 18px #ffa34c99;pointer-events:none;transform:translate(-50%,-50%)}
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
      let frameCallback=null,frameTimeout=null,lastReported=-Infinity,fresh=false;
      function invalidate(){
        clearTimeout(frameTimeout);fresh=false;lastReported=-Infinity;
        cancelAction();finishDrag();touch=null;dot.style.display='none';
        video.style.opacity='0';hint.textContent='Venter på nyt billede…';hint.style.display='grid';
        post('stale');
      }
      function presented(){
        if(!pc||pc.connectionState!=='connected'||video.paused||!video.videoWidth||!video.videoHeight)return;
        const now=performance.now();
        if(now-lastReported<500)return;
        fresh=true;lastReported=now;video.style.opacity='1';hint.style.display='none';post('frame');
        clearTimeout(frameTimeout);frameTimeout=setTimeout(invalidate,3000);
      }
      function point(clientX,clientY){
        if(!video.videoWidth||!video.videoHeight)return null;
        const box=stage.getBoundingClientRect(),scale=Math.min(box.width/video.videoWidth,box.height/video.videoHeight);
        const w=video.videoWidth*scale,h=video.videoHeight*scale;
        const x=(clientX-box.left-(box.width-w)/2)/w,y=(clientY-box.top-(box.height-h)/2)/h;
        return x>=0&&x<=1&&y>=0&&y<=1?{x,y}:null;
      }
      let pendingAction=null, actionNumber=0, guarded=true, showMarker=true;
      let waiting=null;
      function acknowledge(id,ok){
        if(!waiting||waiting.id!==id||waiting.run!==epoch||waiting.link!==channel)return;
        clearTimeout(waiting.timer);waiting=null;
        post('inputReceipt',{id,ok});
      }
      function cancelAction(){
        if(!pendingAction)return;
        clearTimeout(pendingAction.timer);
        pendingAction=null;dot.style.display='none';post('clearAction');
      }
      function decide(id,allow){
        const p=pendingAction;
        if(!p||id!==p.id)return;
        cancelAction();
        if(!allow)return;
        if(!fresh||p.run!==epoch||channel!==p.channel||document.hidden||performance.now()>=p.until||
           p.w!==video.videoWidth||p.h!==video.videoHeight||!p.sameTarget()||!transmit({requestID:id,input:p.action})){
          post('inputReceipt',{id,ok:false});
          post('notice',{message:'Handlingen udløb eller forbindelsen skiftede. Vælg igen.'});
          return;
        }
        waiting={id,run:epoch,link:channel,timer:setTimeout(()=>acknowledge(id,false),10000)};
      }
      function send(action){
        if(action.type!=='release'&&(!fresh||!pc||pc.connectionState!=='connected'||document.hidden))return false;
        if(action.type!=='release' && (action.x!=null || action.y!=null) &&
           (!Number.isFinite(action.x)||!Number.isFinite(action.y)||action.x<0||action.x>1||action.y<0||action.y>1))return false;
        if(!guarded||action.type==='release')return transmit(action);
        if(waiting||pendingAction||!channel||channel.readyState!=='open'||!video.videoWidth||!video.videoHeight)return false;
        if(action.type==='move')return false;
        if(!['click','rightClick','down','key','type','scroll'].includes(action.type))return false;
        const id=++actionNumber,w=video.videoWidth,h=video.videoHeight;
        const copy={...action};
        if(copy.type==='down')copy.type='click';
        pendingAction={id,action:copy,run:epoch,channel,w,h,until:performance.now()+20000,timer:setTimeout(cancelAction,20000)};
        pendingAction.sameTarget=()=>true;
        const details={id,frameWidth:w,frameHeight:h,kind:copy.type,detail:copy.text||copy.key||''};
        if(Number.isFinite(copy.x)&&Number.isFinite(copy.y)){
          pendingAction.sameTarget=()=>false;
          details.x=Math.round(copy.x*(w-1));details.y=Math.round(copy.y*(h-1));
          if(w>0 && h>0 && copy.x>=0 && copy.x<=1 && copy.y>=0 && copy.y<=1){
            try {
              const crop=document.createElement('canvas');
              crop.width=192;crop.height=108;
              const ctx=crop.getContext('2d');
              ctx.drawImage(video,96-details.x,54-details.y);
              ctx.strokeStyle='#ffae5d';ctx.lineWidth=2;ctx.beginPath();ctx.arc(96,54,10,0,Math.PI*2);ctx.stroke();
              details.crop=crop.toDataURL('image/jpeg',0.85).split(',')[1];
              const original=details.crop;
              pendingAction.sameTarget=()=>{
                try {
                  ctx.clearRect(0,0,192,108);
                  ctx.drawImage(video,96-details.x,54-details.y);
                  ctx.beginPath();ctx.arc(96,54,10,0,Math.PI*2);ctx.stroke();
                  return !!original&&crop.toDataURL('image/jpeg',0.85).split(',')[1]===original;
                }catch(_){return false;}
              };
            } catch (_) {}
          }
          const box=video.getBoundingClientRect(),scale=Math.min(box.width/w,box.height/h);
          dot.style.left=(box.width/2+(copy.x-.5)*scale*w)+'px';
          dot.style.top=(box.height/2+(copy.y-.5)*scale*h)+'px';
          dot.style.display=showMarker?'block':'none';
        }
        post('reviewAction',details);
        return false;
      }
      function transmit(action){
        if(channel&&channel.readyState==='open'&&channel.bufferedAmount<16384){try{channel.send(JSON.stringify(action));return true;}catch(_){return false;}}
        return false;
      }
      function finishDrag(){if(dragging)send({type:'release'});dragging=false;}
      function close(){
        if(frameCallback!==null)video.cancelVideoFrameCallback(frameCallback);
        frameCallback=null;video.ontimeupdate=null;clearTimeout(frameTimeout);fresh=false;lastReported=-Infinity;
        if(waiting){clearTimeout(waiting.timer);waiting=null;}cancelAction();guarded=true;showMarker=true;++epoch;finishDrag();touch=null;clearInterval(statsTimer);statsTimer=null;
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
          channel.onmessage=e=>{if(run!==epoch||e.target!==channel)return;try{const value=JSON.parse(e.data);if(value.requestID!=null)acknowledge(value.requestID,value.inputAccepted===true);if(value.error)post('notice',{message:value.error});}catch(_){}};
          const stream=new MediaStream();video.srcObject=stream;video.muted=!audio;
          video.style.opacity='0';
          if(video.requestVideoFrameCallback&&video.cancelVideoFrameCallback){
            const next=()=>{if(run!==epoch||pc!==peer)return;presented();frameCallback=video.requestVideoFrameCallback(next);};
            frameCallback=video.requestVideoFrameCallback(next);
          }else{
            let frames=0;
            video.ontimeupdate=()=>{if(run!==epoch||pc!==peer)return;
              const count=video.getVideoPlaybackQuality?.().totalVideoFrames??video.webkitDecodedFrameCount;
              if(count>frames){frames=count;presented();}
            };
          }
          peer.ontrack=e=>{if(run!==epoch)return;stream.addTrack(e.track);video.play().catch(()=>{if(run===epoch)play.style.display='block';});};
          peer.onconnectionstatechange=()=>{
            if(run!==epoch)return;
            if(peer.connectionState==='disconnected')invalidate();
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
      play.onclick=()=>{video.play().then(()=>{play.style.display='none';}).catch(()=>post('notice',{message:'Tryk igen for at tillade lyd.'}));};
      stage.addEventListener('pointerdown',e=>{
        if(e.pointerType==='touch'||(guarded&&e.button!==0))return;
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
        if(pendingAction){e.preventDefault();return;}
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
          touch.moved=true;if(guarded)return;dragging=send({type:'down',...touch.p});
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
        touch=null;if(!pendingAction)dot.style.display='none';
      },{passive:false});
      stage.addEventListener('touchcancel',()=>{finishDrag();touch=null;if(!pendingAction)dot.style.display='none';});
      window.addEventListener('blur',finishDrag);
      document.addEventListener('visibilitychange',()=>{if(document.hidden){close();post('ended');}});
      window.livePC={decide,guard:value=>{cancelAction();finishDrag();touch=null;guarded=value;},
        marker:value=>{showMarker=value;dot.style.display=value&&pendingAction&&pendingAction.action.x!=null?'block':'none';},start,accept:async value=>{try{if(pc)await pc.setRemoteDescription(value);}catch(_){post('error',{message:'PC’ens videosvar kunne ikke åbnes.'});}},
        stop:()=>{close();hint.textContent='Live PC er stoppet.';hint.style.display='grid';},command:send,
        mute:value=>{video.muted=value;}};
      post('ready');
    })();
    </script></body></html>
    """#
}
