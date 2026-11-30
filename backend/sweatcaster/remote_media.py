"""Optional aiortc media adapters. No frames/audio are written to disk."""
import asyncio
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction
import time

from aiortc import MediaStreamTrack
from aiortc.mediastreams import MediaStreamError
from av import AudioFrame, VideoFrame


class DesktopVideo(MediaStreamTrack):
    kind = "video"

    def __init__(self, display, fps=24, width=1280):
        super().__init__()
        self.display, self.fps, self.width = display, fps, width
        self.worker = ThreadPoolExecutor(max_workers=1, thread_name_prefix="live-pc-video")
        self.screen = None
        self.started = None
        self.next_frame = 0
        self.checked = 0

    def _grab(self):
        from mss import MSS
        if self.screen is None: self.screen = MSS()
        now = time.monotonic()
        if now - self.checked > 1:
            with MSS() as probe: self.monitors = list(probe.monitors)
            self.checked = now
        monitors = self.monitors
        i = self.display["id"]
        if i >= len(monitors) or any(monitors[i][k] != self.display[k] for k in ("left", "top", "width", "height")):
            raise OSError("Skærmen er blevet ændret.")
        rect = monitors[i]
        shot = self.screen.grab(rect)
        # Copy the current frame only; there is no growing frame queue.
        from PIL import Image, ImageDraw
        import ctypes
        from ctypes import wintypes as wt
        image = Image.frombytes("RGB", shot.size, shot.rgb)
        pointer = wt.POINT()
        if ctypes.windll.user32.GetCursorPos(ctypes.byref(pointer)):
            x, y = pointer.x - rect["left"], pointer.y - rect["top"]
            if 0 <= x < shot.width and 0 <= y < shot.height:
                ImageDraw.Draw(image).polygon([(x, y), (x, y + 21), (x + 5, y + 16),
                    (x + 10, y + 25), (x + 14, y + 23), (x + 9, y + 14), (x + 17, y + 14)],
                    fill="white", outline="black", width=2)
        frame = VideoFrame.from_image(image)
        width = min(self.width, shot.width) // 2 * 2
        height = max(2, round(shot.height * width / shot.width) // 2 * 2)
        frame = frame.reformat(width=width, height=height, format="yuv420p")
        return frame

    async def recv(self):
        if self.readyState != "live": raise MediaStreamError
        now = time.monotonic()
        if self.started is None: self.started = now
        await asyncio.sleep(max(0, self.next_frame - (now - self.started)))
        try:
            frame = await asyncio.get_running_loop().run_in_executor(self.worker, self._grab)
        except Exception:
            self.stop()
            raise MediaStreamError
        if self.readyState != "live": raise MediaStreamError
        elapsed = time.monotonic() - self.started
        frame.pts = round(elapsed * 90000)
        frame.time_base = Fraction(1, 90000)
        self.next_frame = max(self.next_frame + 1 / self.fps, elapsed)
        return frame

    def _close(self):
        if self.screen is not None:
            self.screen.close(); self.screen = None

    def stop(self):
        if self.readyState == "ended": return
        super().stop()
        self.worker.submit(self._close)
        self.worker.shutdown(wait=False)


class DesktopAudio(MediaStreamTrack):
    kind = "audio"

    def __init__(self):
        super().__init__()
        self.loop = asyncio.get_running_loop()
        self.queue = asyncio.Queue(maxsize=8)
        self.manager = None
        self.stream = None
        self.stamp = 0
        self.started = None

    def open(self):
        import pyaudiowpatch as pa
        self.manager = pa.PyAudio()
        try:
            device = self.manager.get_default_wasapi_loopback()
            self.rate = int(device["defaultSampleRate"])
            self.channels = min(2, int(device["maxInputChannels"]))
            if self.channels < 1: raise OSError("Ingen lydudgang.")
            self.samples = self.rate // 50
            def receive(data, frames, timing, status):
                if self.readyState == "live":
                    try: self.loop.call_soon_threadsafe(self._push, data)
                    except RuntimeError: pass
                return None, pa.paContinue
            self.stream = self.manager.open(format=pa.paInt16, channels=self.channels, rate=self.rate,
                input=True, input_device_index=device["index"], frames_per_buffer=self.samples,
                stream_callback=receive)
        except Exception:
            self.stop(); raise

    def _push(self, data):
        if self.readyState != "live": return
        if self.queue.full(): self.queue.get_nowait()
        self.queue.put_nowait(data)

    async def recv(self):
        if self.readyState != "live": raise MediaStreamError
        if self.started is None: self.started = time.monotonic()
        await asyncio.sleep(max(0, self.stamp / self.rate - (time.monotonic() - self.started)))
        try: data = self.queue.get_nowait()
        except asyncio.QueueEmpty: data = bytes(self.samples * self.channels * 2)
        samples = len(data) // (self.channels * 2)
        frame = AudioFrame(format="s16", layout="stereo" if self.channels == 2 else "mono", samples=samples)
        frame.planes[0].update(data)
        frame.sample_rate = self.rate
        frame.pts, frame.time_base = self.stamp, Fraction(1, self.rate)
        self.stamp += samples
        return frame

    def stop(self):
        if self.readyState == "ended": return
        super().stop()
        if self.stream:
            self.stream.stop_stream(); self.stream.close(); self.stream = None
        if self.manager:
            self.manager.terminate(); self.manager = None


async def create_media(display, audio):
    video = DesktopVideo(display)
    sound = None
    notice = None
    if audio:
        sound = DesktopAudio()
        opening = asyncio.create_task(asyncio.to_thread(sound.open))
        try: await asyncio.shield(opening)
        except asyncio.CancelledError:
            video.stop()
            # An OS audio-open call cannot be cancelled. Close a late result too.
            def late_close(done):
                try: done.result()
                except Exception: pass
                sound.stop()
            opening.add_done_callback(late_close)
            raise
        except Exception:
            sound = None
            notice = "PC-lyden kunne ikke åbnes. Video og fjernbetjening er stadig tilgængelig."
    return video, sound, notice
