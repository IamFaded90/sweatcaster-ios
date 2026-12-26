import asyncio
import json
from types import SimpleNamespace

import pytest
from fastapi import APIRouter, Depends, FastAPI, HTTPException, Request, Response
from fastapi.testclient import TestClient

from sweatcaster.dto import ApiError
from sweatcaster.remote_desktop import RemoteDesktop, register_remote_desktop
from sweatcaster.remote_native import validate_input


@pytest.mark.parametrize("raw", [None, [], {}, {"type": "shell", "text": "whoami"},
    {"type": "click", "x": True, "y": .5}, {"type": "move", "x": float('nan'), "y": .2},
    {"type": "click", "x": 1.01, "y": .2}, {"type": "scroll", "x": .5, "y": .5, "amount": 0},
    {"type": "scroll", "x": .5, "y": .5, "amount": True}, {"type": "key", "key": "powershell"},
    {"type": "type", "text": "line\nline"}, {"type": "type", "text": "a" * 1001}])
def test_input_rejects_unbounded_coordinates_commands_and_control_characters(raw):
    with pytest.raises(ValueError): validate_input(raw)


@pytest.mark.parametrize("raw", [{"type": "click", "x": 0, "y": 1}, {"type": "release"},
    {"type": "key", "key": "ctrl+l"}, {"type": "type", "text": "Æble og blåbær 🫐"},
    {"type": "scroll", "x": .5, "y": .5, "amount": -2}])
def test_input_allows_phone_controls_and_unicode(raw):
    assert validate_input(raw) == raw


class FakeInput:
    def __init__(self, display): self.actions = []; self.released = 0
    def perform(self, action): self.actions.append(action)
    def release(self): self.released += 1


class FakeDesktop:
    DesktopInput = FakeInput
    validate_input = staticmethod(validate_input)
    @staticmethod
    def displays(): return [dict(id=1, title="Fixture", width=160, height=90, left=0, top=0)]


def test_all_live_routes_require_pairing():
    app = FastAPI()
    def paired(request: Request, response: Response):
        if request.headers.get('Authorization') != 'Bearer test': raise HTTPException(401)
        response.headers['Cache-Control'] = 'no-store'
    router = APIRouter(prefix='/live-test', dependencies=[Depends(paired)])
    register_remote_desktop(router, app)
    app.include_router(router)
    with TestClient(app) as client:
        assert client.get('/live-test/live').status_code == 401
        assert client.put('/live-test/live', json={'sdp': 'v=0', 'display': 1}).status_code == 401
        for suffix in ('heartbeat', 'stop'):
            assert client.put('/live-test/live/unknown/' + suffix, json={}).status_code == 401
        reply = client.get('/live-test/live', headers={'Authorization': 'Bearer test'})
        assert reply.status_code == 200 and reply.headers['cache-control'] == 'no-store'


def test_invalid_offer_never_opens_capture_and_unknown_sessions_cannot_be_renewed():
    service = RemoteDesktop(FakeDesktop)
    async def run():
        with pytest.raises(ApiError): await service.start('not-sdp', 1, False)
        with pytest.raises(ApiError): service.heartbeat('unknown')
        assert await service.stop('unknown') == {'stopped': True}
        assert service.sessions == {}
    asyncio.run(run())


def test_input_queue_stops_and_releases_buttons_before_closing():
    class Peer:
        connectionState = 'connected'
        async def close(self): self.connectionState = 'closed'
    class Channel:
        readyState = 'open'
        def __init__(self): self.errors = []
        def send(self, value): self.errors.append(value)
    async def run():
        service = RemoteDesktop(FakeDesktop)
        row = dict(pc=Peer(), input=FakeInput({}), tracks=[], events=__import__('collections').deque(),
                   closing=False, watchdog=None, pending=set(), input_task=None, stamp=0)
        service.sessions['test'] = row
        channel = Channel()
        service._receive(row, channel, json.dumps(dict(type='down', x=.3, y=.7)))
        service._receive(row, channel, json.dumps(dict(type='up', x=.3, y=.7)))
        await asyncio.gather(*tuple(row['pending']))
        assert [x['type'] for x in row['input'].actions] == ['down', 'release']
        service._receive(row, channel, '{bad json')
        assert channel.errors
        await service.stop('test')
        assert row['input'].released == 1 and row['pc'].connectionState == 'closed'
        service._receive(row, channel, json.dumps(dict(type='key', key='enter')))
        assert len(row['input'].actions) == 2 and not service.sessions
    asyncio.run(run())


def test_review_id_validation_deduplication_and_failure_receipt():
    async def run():
        service = RemoteDesktop(FakeDesktop)
        replies = []
        channel = SimpleNamespace(readyState='open', send=lambda raw: replies.append(json.loads(raw)))
        row = dict(pc=SimpleNamespace(connectionState='connected'), input=FakeInput({}),
                   events=__import__('collections').deque(), closing=False, pending=set(), input_task=None)
        click = dict(type='click', x=.1, y=.7)
        def send(i, action=click):
            service._receive(row, channel, json.dumps(dict(requestID=i, input=action)))
        for i in [True, -3, 0, '5', 1.1, 2**53]:
            send(i)
        send(100, dict(type='click', x=2, y=0))
        assert not row['pending'] and len(replies) == 7
        send(5); send(5); send(4)
        assert len(row['pending']) == 1 and all('error' in reply for reply in replies)
        await row['input_task']
        assert replies[-1] == dict(requestID=5, inputAccepted=True)
        assert row['input'].actions == [click]
        def denied(action):
            raise OSError('refused')
        row['input'].perform = denied
        send(6)
        await row['input_task']
        assert replies[-1]['requestID'] == 6 and replies[-1]['inputAccepted'] is False
        assert row['input'].released == 1
    asyncio.run(run())


def test_idle_session_expires_and_releases_input_without_an_http_stop():
    async def run():
        service = RemoteDesktop(FakeDesktop, clock=lambda: 100)
        class Peer:
            async def close(self): pass
        controller = FakeInput({})
        row = dict(pc=Peer(), input=controller, tracks=[], closing=False, watchdog=None, pending=set(), stamp=0)
        service.sessions['idle'] = row
        await asyncio.wait_for(service._watch('idle'), 4)
        assert not service.sessions and controller.released == 1
    asyncio.run(run())


def test_release_is_not_lost_when_input_queue_is_full():
    class Channel:
        readyState = 'open'
        def send(self, value): pass
    async def run():
        service = RemoteDesktop(FakeDesktop)
        gate = asyncio.Event()
        blocker = asyncio.create_task(gate.wait())
        row = dict(pc=SimpleNamespace(connectionState='connected'), input=FakeInput({}),
                   events=__import__('collections').deque(), closing=False,
                   pending={blocker, object(), object(), object()}, input_task=blocker)
        service._receive(row, Channel(), json.dumps({'type':'release'}))
        release = row['release_task']
        for _ in range(10): service._receive(row, Channel(), json.dumps({'type':'release'}))
        assert row['release_task'] is release and len(row['pending']) == 5
        gate.set(); await release
        assert row['input'].actions == [{'type':'release'}]
    asyncio.run(run())


def test_audio_cleanup_error_does_not_leave_the_peer_or_session_open():
    class BrokenAudio:
        def stop(self): raise OSError('Output device was disconnected')
    class Peer:
        closed = False
        async def close(self): self.closed = True
    async def run():
        service = RemoteDesktop(FakeDesktop)
        peer, controller = Peer(), FakeInput({})
        service.sessions['test'] = dict(pc=peer, input=controller, tracks=[BrokenAudio()],
                                       closing=False, watchdog=None, pending=set())
        await service.stop('test')
        assert peer.closed and controller.released == 1 and not service.sessions
    asyncio.run(run())


def test_real_webrtc_receives_changing_video_audio_and_authenticated_channel_input():
    aiortc = pytest.importorskip('aiortc')
    from av import VideoFrame, AudioFrame
    from fractions import Fraction
    class Video(aiortc.VideoStreamTrack):
        count = 0
        async def recv(self):
            pts, base = await self.next_timestamp()
            self.count += 1
            frame = VideoFrame(160, 90, 'yuv420p')
            for i, plane in enumerate(frame.planes): plane.update(bytes([30 + self.count % 100 if i == 0 else 128]) * plane.buffer_size)
            frame.pts, frame.time_base = pts, base
            return frame
    class Audio(aiortc.AudioStreamTrack):
        count = 0
        async def recv(self):
            await asyncio.sleep(.02)
            frame = AudioFrame(format='s16', layout='mono', samples=960)
            frame.planes[0].update(bytes(1920))
            frame.sample_rate = 48000; frame.pts = self.count * 960; frame.time_base = Fraction(1, 48000)
            self.count += 1
            return frame
    tracks = []
    async def media(display, audio):
        video, sound = Video(), Audio() if audio else None
        tracks.extend(t for t in (video, sound) if t)
        return video, sound, None
    async def run():
        service = RemoteDesktop(FakeDesktop, media=media)
        client = aiortc.RTCPeerConnection(aiortc.RTCConfiguration(iceServers=[]))
        channel = client.createDataChannel('faded-input')
        replies = asyncio.Queue()
        channel.on('message', lambda raw: replies.put_nowait(json.loads(raw)))
        opened = asyncio.Event()
        channel.on('open', lambda: opened.set())
        video_pts, audio_pts, luminance = [], [], []
        readers = []
        async def collect(track):
            samples = video_pts if track.kind == 'video' else audio_pts
            while len(samples) < 10:
                frame = await track.recv(); samples.append(frame.pts)
                if track.kind == 'video': luminance.append(bytes(frame.planes[0])[0])
        @client.on('track')
        def track_in(track): readers.append(asyncio.create_task(collect(track)))
        client.addTransceiver('video', direction='recvonly')
        client.addTransceiver('audio', direction='recvonly')
        try:
            await client.setLocalDescription(await client.createOffer())
            answer = await service.start(client.localDescription.sdp, 1, True)
            assert answer['audio'] and answer['type'] == 'answer'
            # A second start must not replace a running session.
            with pytest.raises(ApiError): await service.start(client.localDescription.sdp, 1, False)
            await client.setRemoteDescription(aiortc.RTCSessionDescription(sdp=answer['sdp'], type='answer'))
            await asyncio.wait_for(opened.wait(), 12)
            channel.send(json.dumps(dict(type='click', x=.25, y=.6)))
            reviewed = dict(type='rightClick', x=.3, y=.2)
            channel.send(json.dumps(dict(requestID=8, input=reviewed)))
            assert await asyncio.wait_for(replies.get(), 5) == dict(requestID=8, inputAccepted=True)
            await asyncio.wait_for(asyncio.gather(*readers), 12)
            row = service.sessions[answer['id']]
            assert len(video_pts) == len(audio_pts) == 10
            assert len(set(video_pts)) == len(set(audio_pts)) == 10 and len(set(luminance)) > 2
            assert row['input'].actions == [dict(type='click', x=.25, y=.6), reviewed]
            assert service.heartbeat(answer['id'])['state'] == 'connected'
            await service.stop(answer['id'])
            assert not service.sessions and row['input'].released == 1
            assert all(t.readyState == 'ended' for t in tracks)
        finally:
            await service.shutdown(); await client.close()
            for reader in readers: reader.cancel()
    asyncio.run(run())
