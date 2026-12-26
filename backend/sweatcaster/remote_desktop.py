"""Paired WebRTC desktop. Signaling uses the API; media/input use DTLS.

One explicit display session, no STUN/TURN services, no recording, no shell.
Optional dependencies are imported only after the owner starts Live PC.
"""
import asyncio
from collections import deque
from contextlib import asynccontextmanager
from importlib.util import find_spec
import json
import os
import secrets
import time

from fastapi import Body
from sweatcaster.dto import ApiError
from sweatcaster import remote_native as native


class RemoteDesktop:
    def __init__(self, desktop=native, media=None, clock=time.monotonic):
        self.desktop, self.media, self.clock = desktop, media, clock
        self.sessions = {}
        self.gate = asyncio.Lock()

    def capabilities(self):
        ready = os.name == "nt" and all(find_spec(name) for name in ("aiortc", "av", "mss"))
        screens = []
        if ready:
            try: screens = self.desktop.displays()
            except OSError: ready = False
        return dict(ready=ready, displays=screens, audio=bool(find_spec("pyaudiowpatch")), fps=24,
                    message=None if ready else "Live PC-komponenterne skal installeres med PC-opdateringen.")

    async def start(self, sdp, display_id, audio):
        if not isinstance(sdp, str) or not 1 <= len(sdp) <= 64000 or not sdp.startswith("v=0"):
            raise ApiError(400, "INVALID_INPUT", "Ugyldigt tilbud om liveforbindelse.")
        async with self.gate:
            if self.sessions:
                raise ApiError(409, "NOT_READY", "Live PC er allerede åben. Stop den anden session først.")
            try:
                from aiortc import RTCPeerConnection, RTCConfiguration, RTCSessionDescription
                if self.media is None:
                    from sweatcaster.remote_media import create_media
                else: create_media = self.media
                displays = await asyncio.to_thread(self.desktop.displays)
                display = next((d for d in displays if d["id"] == display_id), None)
                if display is None: raise ValueError("Vælg en tilgængelig PC-skærm.")
            except (ImportError, OSError, ValueError) as exc:
                raise ApiError(409, "NOT_READY", str(exc) if not isinstance(exc, ImportError)
                               else "Installér Live PC-komponenterne på PC’en.") from exc
            pc = RTCPeerConnection(RTCConfiguration(iceServers=[]))
            sid = secrets.token_urlsafe(24)
            row = dict(pc=pc, input=self.desktop.DesktopInput(display), tracks=[], stamp=self.clock(),
                       events=deque(), closing=False, watchdog=None, pending=set(), input_task=None)
            self.sessions[sid] = row
            try:
                await pc.setRemoteDescription(RTCSessionDescription(sdp=sdp, type="offer"))
                # Desktop is receive-only for this peer: ignore incoming media.
                video, sound, notice = await asyncio.wait_for(create_media(display, audio), 8)
                row["tracks"] = [t for t in (video, sound) if t is not None]
                pc.addTrack(video)
                if sound is not None: pc.addTrack(sound)
                @pc.on("datachannel")
                def channel_open(channel):
                    if channel.label != "faded-input": channel.close(); return
                    @channel.on("message")
                    def message(raw):
                        self._receive(row, channel, raw)
                @pc.on("connectionstatechange")
                async def connection_changed():
                    if pc.connectionState in {"closed", "failed"}: await self.stop(sid)
                await asyncio.wait_for(pc.setLocalDescription(await pc.createAnswer()), 12)
                row["watchdog"] = asyncio.create_task(self._watch(sid))
                return dict(id=sid, type=pc.localDescription.type, sdp=pc.localDescription.sdp,
                            audio=sound is not None, notice=notice, fps=24)
            except BaseException as exc:
                await self.stop(sid)
                if isinstance(exc, (asyncio.CancelledError, ApiError)): raise
                raise ApiError(409, "NOT_READY", "Liveforbindelsen kunne ikke startes. Prøv igen.") from exc

    def _receive(self, row, channel, raw):
        if row["closing"] or row["pc"].connectionState != "connected": return
        try:
            if not isinstance(raw, str) or len(raw) > 8000: raise ValueError("Handlingen er for stor.")
            payload = json.loads(raw)
            request_id = None
            if isinstance(payload, dict) and "requestID" in payload:
                request_id = payload["requestID"]
                if (set(payload) != {"requestID", "input"} or type(request_id) is not int
                        or not row.get("last_review_id", 0) < request_id <= 9007199254740991):
                    raise ValueError("Ugyldig eller gentaget godkendelse.")
                payload = payload["input"]
            action = self.desktop.validate_input(payload)
            if request_id is not None:
                # The ordered WebRTC stream uses increasing review IDs. Reserve
                # before queueing so duplicates cannot enter during execution.
                row["last_review_id"] = request_id
            release = action["type"] in {"release", "up"}
            if release:
                action = {"type": "release"}
                pending_release = row.get("release_task")
                if pending_release is not None and not pending_release.done(): return
            now = self.clock()
            while row["events"] and row["events"][0] < now - 1: row["events"].popleft()
            if len(row["events"]) >= 90 and not release: raise ValueError("For mange handlinger. Slip skærmen og prøv igen.")
            row["events"].append(now)
            if len(row["pending"]) >= 4 and not release: raise ValueError("PC’en er ved at udføre en handling.")
            task = asyncio.create_task(self._input(row, channel, action, row["input_task"], request_id))
            row["input_task"] = task
            if release: row["release_task"] = task
            row["pending"].add(task)
            task.add_done_callback(row["pending"].discard)
        except (ValueError, TypeError):
            if channel.readyState == "open": channel.send(json.dumps({"error": "Handlingen kunne ikke udføres. Prøv igen."}))

    async def _input(self, row, channel, action, previous, request_id=None):
        try:
            if previous: await asyncio.shield(previous)
            if row["closing"]: return
            if row["pc"].connectionState != "connected" and action["type"] != "release": return
            await asyncio.to_thread(row["input"].perform, action)
        except Exception:
            await asyncio.to_thread(row["input"].release)
            reply = {"error": "Windows afviste handlingen. PC’en kan være låst."}
            if request_id is not None:
                reply.update(requestID=request_id, inputAccepted=False)
        else:
            if request_id is None: return
            # Input delivery only. The remote application may still reject a click.
            reply = {"requestID": request_id, "inputAccepted": True}
        if not row["closing"] and channel.readyState == "open":
            try:
                channel.send(json.dumps(reply))
            except Exception:
                # A lost acknowledgement must never replay the input.
                return

    async def _watch(self, sid):
        try:
            while sid in self.sessions:
                await asyncio.sleep(3)
                row = self.sessions.get(sid)
                video_ended = row and any(t.kind == "video" and t.readyState != "live" for t in row["tracks"])
                if row and (self.clock() - row["stamp"] > 20 or video_ended):
                    await self.stop(sid); return
        except asyncio.CancelledError: pass

    def heartbeat(self, sid):
        row = self.sessions.get(sid)
        if row is None or row["closing"]:
            raise ApiError(409, "NOT_READY", "Liveforbindelsen er afsluttet. Start igen.")
        row["stamp"] = self.clock()
        return {"state": row["pc"].connectionState}

    async def stop(self, sid):
        row = self.sessions.get(sid)
        if row is None or row["closing"]: return {"stopped": True}
        row["closing"] = True
        task = row["watchdog"]
        if task is not None and task is not asyncio.current_task(): task.cancel()
        # Let an already running short input finish before releasing any button.
        if row["pending"]: await asyncio.gather(*tuple(row["pending"]), return_exceptions=True)
        try:
            try: await asyncio.to_thread(row["input"].release)
            except Exception: pass
            for track in row["tracks"]:
                try: track.stop()
                except Exception: pass
            await row["pc"].close()
        finally:
            self.sessions.pop(sid, None)
        return {"stopped": True}

    async def shutdown(self):
        await asyncio.gather(*(self.stop(sid) for sid in list(self.sessions)))


def register_remote_desktop(router, app):
    service = RemoteDesktop()
    @router.get("/live")
    def capabilities(): return service.capabilities()
    @router.put("/live")
    async def start(sdp: str = Body(..., max_length=64000), display: int = Body(..., ge=1, le=32),
                    audio: bool = Body(False)):
        return await service.start(sdp, display, audio)
    @router.put("/live/{session}/heartbeat")
    async def heartbeat(session: str): return service.heartbeat(session)
    @router.put("/live/{session}/stop")
    async def stop(session: str): return await service.stop(session)
    original_lifespan = app.router.lifespan_context
    @asynccontextmanager
    async def lifespan(application):
        async with original_lifespan(application) as state:
            try: yield state
            finally: await service.shutdown()
    app.router.lifespan_context = lifespan
    return service
