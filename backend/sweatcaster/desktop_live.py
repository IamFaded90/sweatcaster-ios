"""Short-lived, read-only views of explicitly selected Windows windows."""

from base64 import b64encode
from dataclasses import dataclass, replace
from threading import Lock
from time import monotonic
from uuid import uuid4

from sweatcaster.desktop_runtime import DesktopError, valid_id
from sweatcaster.desktop_studios import WINDOW, decode_result, validated_media


_INTERVAL_MS = 1500
_MAX_SESSIONS = 12
_VIEW_TTL = 240
_FRAME_LIMIT = 4_000_000
_BUSY = ("vindue er ved at blive læst", "vindue bliver læst", "vinduet bliver opdateret")


@dataclass(frozen=True)
class View:
    key: str
    title: str
    window: str
    job: str | None
    expires: float
    observation: str | None = None


class DesktopLive:
    def __init__(self, backend, studios, *, clock=monotonic):
        self.backend = backend
        self.studios = studios
        self.clock = clock
        self.views = {}
        self.lock = Lock()
        self.direct_capture = True

    def open(self, body):
        if not isinstance(body, dict) or ("job" in body) == ("window" in body):
            raise DesktopError("Vælg ét vindue eller én Windows-opgave.", 422)
        if "job" in body:
            job = valid_id(body["job"])
            selected = self.studios.window_context(job)
            window, title = selected["window"], selected["title"]
        else:
            job = None
            window = valid_id(body["window"])
            title = body.get("title", "Valgt Windows-vindue")
        title = title.strip()[:120] if isinstance(title, str) else ""
        key = uuid4().hex
        with self.lock:
            now = self.clock()
            self.views = {item: view for item, view in self.views.items() if view.expires > now}
            if len(self.views) >= _MAX_SESSIONS:
                raise DesktopError("Luk en anden livevisning, før du åbner et nyt vindue.", 409)
            self.views[key] = View(key, title or "Valgt Windows-vindue", window, job, now + _VIEW_TTL)
        return {"id": key, "title": title or "Valgt Windows-vindue", "job": job, "interval": _INTERVAL_MS}

    def _view(self, key):
        with self.lock:
            view = self.views.get(valid_id(key))
            if view is None or view.expires <= self.clock():
                self.views.pop(key, None)
                raise DesktopError("Livevisningen er udløbet. Vælg vinduet igen.", 404)
            return view

    def _close(self, key):
        with self.lock:
            self.views.pop(valid_id(key), None)

    def _status(self, view):
        if view.job is None:
            return {"title": view.title, "state": "watching", "summary": "", "job": None, "cancellable": False}, None
        job = self.studios.window_context(view.job)
        return {"title": job["title"], "state": job["state"], "summary": job["summary"], "job": view.job,
                "cancellable": job["cancellable"], "steps": job["steps"]}, job["preview"]

    @staticmethod
    def _picture(row, pixels):
        if pixels is not None and 0 < len(pixels) <= _FRAME_LIMIT:
            valid = validated_media(pixels, "image/jpeg")
            return dict(row, jpeg=b64encode(valid).decode("ascii"))
        return row

    def _legacy_frame(self, view):
        # Older paired services already expose this capture-only operator observation.
        if view.observation is None:
            row = self.backend.request(WINDOW + "/session", method="PUT",
                                       body={"token": view.window, "goal": ""}, timeout=8, limit=6_000_000)
            observation = valid_id(row.get("job"))
            with self.lock:
                if self.views.get(view.key) == view:
                    self.views[view.key] = replace(view, observation=observation)
        else:
            observation = view.observation
            row = self.backend.request(f"{WINDOW}/jobs/{observation}", timeout=5, limit=6_000_000)
            if not row.get("running"):
                try:
                    row = self.backend.request(WINDOW + "/refresh", method="PUT",
                                               body={"job": observation}, timeout=6, limit=6_000_000)
                except DesktopError as exc:
                    if exc.status != 409 or "agenten arbejder" not in str(exc).casefold():
                        raise
                    row = self.backend.request(f"{WINDOW}/jobs/{observation}", timeout=5, limit=6_000_000)
        return row.get("observation") or {}

    def _paired_frame(self, view):
        if self.direct_capture:
            try:
                # The paired service validates the chosen HWND/PID generation on each capture.
                return self.backend.request(WINDOW + "/frame", method="PUT",
                                            body={"token": view.window}, timeout=5, limit=6_000_000)
            except DesktopError as exc:
                if exc.status != 404:
                    raise
                self.direct_capture = False
        return self._legacy_frame(view)

    def frame(self, key):
        view = self._view(key)
        result, snapshot = self._status(view)
        if view.job is not None and result["state"] in {"queued", "working"}:
            # A second PrintWindow capture can collide with the active operator.
            return self._picture(result, snapshot)
        try:
            row = self._paired_frame(view)
        except DesktopError as exc:
            unavailable = exc.status in {404, 410} or (exc.status == 409 and
                          not any(marker in str(exc).casefold() for marker in _BUSY))
            if unavailable:
                self._close(view.key)
                return dict(result, state="unavailable", summary="Vinduet er lukket eller valget er udløbet.")
            if exc.status in {409, 502, 503, 504}:
                return dict(result, state="waiting", summary="Venter på et nyt billede fra Windows.")
            raise

        title = row.get("title")
        title = title[:120] if isinstance(title, str) and title.strip() else result["title"]
        result["title"] = title
        self._view(view.key)
        if not row.get("jpeg"):
            return dict(result, state="waiting", summary="Åbn vinduet på PC’en for at se det igen.")
        return self._picture(result, decode_result(row["jpeg"]))

    def action(self, key, action):
        if action == "close":
            # Closing the picture leaves existing authorized control untouched.
            self._close(key)
            return {"state": "closed", "summary": "Livevisningen er lukket."}
        if action not in {"stop", "takeover"}:
            raise DesktopError("Handlingen findes ikke.", 404)
        view = self._view(key)
        if view.job is None:
            raise DesktopError("Der er ingen Arian-opgave i dette vindue.", 409)
        result, _ = self._status(view)
        if result["cancellable"]:
            self.studios.stop(view.job)
        result, _ = self._status(view)
        if result["cancellable"]:
            raise DesktopError("Windows har endnu ikke bekræftet stoppet.", 409)
        if action == "takeover":
            self._close(view.key)
            return dict(result, state="handedOver", summary="Du kan nu selv arbejde i vinduet på PC’en.")
        return result
