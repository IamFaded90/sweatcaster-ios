"""Opt-in browser test of the actual embedded page, with synthetic media/input."""
import asyncio
import os
from pathlib import Path
import re

import pytest

from sweatcaster.remote_desktop import RemoteDesktop
from test_remote_desktop import FakeDesktop


@pytest.mark.skipif(not os.getenv('FADEDAI_TEST_BROWSER'), reason='Needs an explicit isolated headless browser')
def test_embedded_page_negotiates_and_plays_real_webrtc():
    from aiortc import VideoStreamTrack, AudioStreamTrack
    from playwright.async_api import async_playwright
    from av import VideoFrame
    class Video(VideoStreamTrack):
        count = 0
        async def recv(self):
            pts, base = await self.next_timestamp()
            self.count += 1
            frame = VideoFrame(320, 180, 'yuv420p')
            for i, plane in enumerate(frame.planes): plane.update(bytes([40 + self.count % 100 if i == 0 else 128]) * plane.buffer_size)
            frame.pts, frame.time_base = pts, base
            return frame
    async def media(display, audio): return Video(), AudioStreamTrack() if audio else None, None
    source = (Path(__file__).resolve().parents[1] / 'App' / 'RemoteDesktopPage.swift').read_text(encoding='utf-8')
    html = re.search(r'static let html = #"""\n([\s\S]*?)\n\s*"""#', source)[1]
    async def run():
        service = RemoteDesktop(FakeDesktop, media=media)
        messages, errors = [], []
        async with async_playwright() as p:
            browser = await p.chromium.launch(executable_path=os.environ['FADEDAI_TEST_BROWSER'], headless=True,
                args=['--autoplay-policy=no-user-gesture-required', '--disable-background-networking'])
            page = await browser.new_page(viewport={'width': 390, 'height': 700})
            page.on('pageerror', lambda error: errors.append(str(error)))
            async def bridge(value):
                messages.append(value)
                if value['type'] == 'offer':
                    answer = await service.start(value['sdp'], 1, True)
                    await page.evaluate('(v)=>window.livePC.accept(v)', {'sdp':answer['sdp'], 'type':answer['type']})
            await page.expose_function('testBridge', bridge)
            await page.add_init_script("window.webkit={messageHandlers:{livePC:{postMessage:v=>window.testBridge(v)}}};")
            await page.route('https://fadedai.invalid/**', lambda route: route.fulfill(status=200, content_type='text/html', body=html))
            try:
                await page.goto('https://fadedai.invalid/')
                await page.evaluate('window.livePC.start(true)')
                # The production page intentionally disallows unsafe-eval, which
                # Playwright's wait_for_function uses internally.
                playing = False
                for _ in range(60):
                    playing = await page.evaluate('document.querySelector("video").videoWidth===320 && document.querySelector("video").currentTime>1 && document.querySelector("video").readyState>=2')
                    if playing: break
                    await asyncio.sleep(.25)
                assert playing, {'errors': errors, 'messages': [m for m in messages if m['type'] != 'offer']}
                assert not errors and not [m for m in messages if m['type']=='error']
                assert any(m['type']=='frame' for m in messages)
                await page.evaluate('window.livePC.command({type:"key",key:"enter"})')
                for _ in range(25):
                    if next(iter(service.sessions.values()))['input'].actions: break
                    await asyncio.sleep(.04)
                assert next(iter(service.sessions.values()))['input'].actions == [{'type':'key', 'key':'enter'}]
                await page.evaluate('window.livePC.stop()')
                assert await page.evaluate('document.querySelector("video").srcObject===null')
            finally:
                await service.shutdown(); await browser.close()
    asyncio.run(run())
