"""Windows model inventory, compatibility estimates and verified Ollama changes."""
from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager, nullcontext
import csv
import ctypes
from hashlib import sha256
from html.parser import HTMLParser
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from tempfile import NamedTemporaryFile
from threading import Lock, Thread
import time
from urllib.parse import urlsplit
from uuid import uuid4

GIB = 1024 ** 3
LIBRARY = "https://ollama.com"
REGISTRY = "https://registry.ollama.ai"
FAMILY = r"[a-z0-9][a-z0-9.-]{0,62}"
PUBLIC_TAG = re.compile(rf"({FAMILY}):([A-Za-z0-9_.-]{{1,70}})\Z")
LOCAL_TAG = re.compile(r"(?:[a-zA-Z0-9_.-]+/){0,3}[a-zA-Z0-9_.-]+:[a-zA-Z0-9_.-]+\Z")
DIGEST = re.compile(r"[a-f0-9]{64}\Z")
BACKUP_PREFIX = "fadedai-backup-"
SERVICE_PROFILE = "iamfaded:local"
MAX_METADATA = 1_000_000
DISCOVERY_TTL = 15 * 60
NETWORK_ERRORS = (OSError, http.client.HTTPException)
SUGGESTED = {
    "nemotron-3.5-bolt:e4b": ("Nemotron 3.5 Bolt · E4B", "Samtaler, ræsonnement og værktøjsbrug. Kræver ekstra RAM på et 8 GB-grafikkort.", "chat"),
    "qwen3.5:2b": ("Qwen 3.5 · 2B", "Hurtig chat og korte, enkle opgaver.", "chat"),
    "qwen3.5:4b": ("Qwen 3.5 · 4B", "Hurtig dansk og engelsk samtale. Auto foretrækker den til korte svar.", "chat"),
    "qwen3.5:9b": ("Qwen 3.5 · 9B", "Arians opgaver med flere trin, dokumenter og sværere spørgsmål. Auto foretrækker den til agentarbejde.", "chat"),
    "qwen3-vl:4b": ("Qwen 3 VL · 4B", "Skærmbilleder, dokumenter og ting på et foto.", "chat"),
    "qwen2.5-coder:7b": ("Qwen 2.5 Coder · 7B", "Kodeforklaring, fejlfinding og forslag til ændringer.", "chat"),
    "gemma4:e2b": ("Gemma 4 · E2B", "Chat, tekst, billeder og lette agentopgaver.", "chat"),
    "gemma4:e4b": ("Gemma 4 · E4B", "Multimodal chat og mere sammensatte opgaver.", "chat"),
    "llama3.1:8b": ("Llama 3.1 · 8B", "Længere samtaler, forklaringer og tekstbearbejdning.", "chat"),
    "dolphin3:8b": ("Dolphin 3 · 8B", "Kreativ skrivning og chat med en fast rolle.", "chat"),
    "embeddinggemma:300m": ("EmbeddingGemma", "Finder beslægtede afsnit i dine tekster.", "embed"),
}
LOCAL_USE = {
    "moondream": "Beskriver billeder og finder visuelle detaljer.",
    "qwen2.5": "Almindelig chat, forklaringer og opsummering.",
    "dolphin3": "Kreativ skrivning og chat med en fast rolle.",
    "gemma4": "Chat og forståelse af tekst og billeder.",
}


class ModelError(RuntimeError):
    """Action error suitable for display without engine paths or private prompts."""


def _bytes(value):
    return value if type(value) is int and 0 < value <= 10_000 * GIB else None


def _text(value, limit=200):
    return value.strip()[:limit] if isinstance(value, str) else ""


def _tag(value):
    return (value if isinstance(value, str) and len(value) <= 180 and LOCAL_TAG.fullmatch(value)
            and all(part not in {".", ".."} for part in value.split("/")) else None)


def _digest(value):
    value = value.removeprefix("sha256:").lower() if isinstance(value, str) else ""
    return value if DIGEST.fullmatch(value) else None


def _local_origin(origin):
    parsed = urlsplit(origin)
    if (parsed.scheme != "http" or parsed.hostname not in {"localhost", "127.0.0.1", "::1"}
            or parsed.path not in ("", "/") or parsed.username or parsed.password or parsed.query or parsed.fragment):
        raise ValueError("Motoren skal køre på denne PC.")
    return origin.rstrip("/")


@contextmanager
def _http(method, url, *, body=None, timeout=(3, 5)):
    parsed = urlsplit(url)
    conn_type = http.client.HTTPSConnection if parsed.scheme == "https" else http.client.HTTPConnection
    connection = conn_type(parsed.hostname, parsed.port, timeout=timeout[0])
    try:
        connection.connect()
        connection.sock.settimeout(timeout[1])
        target = parsed.path or "/"
        if parsed.query:
            target += "?" + parsed.query
        data = json.dumps(body).encode("utf-8") if body is not None else None
        headers = {"User-Agent": "FadedAI-Modelcenter"}
        if data is not None:
            headers["Content-Type"] = "application/json"
        connection.request(method, target, body=data, headers=headers)
        with connection.getresponse() as response:
            yield response
    finally:
        connection.close()


def _request_bytes(method, url, *, body=None, timeout=(3, 5), max_bytes=MAX_METADATA):
    with _http(method, url, body=body, timeout=timeout) as response:
        if response.status != 200:
            raise ModelError("Tjenesten svarede ikke som forventet.")
        data = response.read(max_bytes + 1)
        if len(data) > max_bytes:
            raise ModelError("Svaret fra tjenesten var for stort.")
        return data


def _object(data):
    try:
        value = json.loads(data)
    except (ValueError, RecursionError) as exc:
        raise ModelError("Tjenestens svar kunne ikke læses.") from exc
    if not isinstance(value, dict):
        raise ModelError("Tjenestens svar kunne ikke læses.")
    return value


class Registry:
    """Discover public local weights and compare the actual manifests with /api/tags."""

    def get(self, url):
        return _request_bytes("GET", url)

    def manifest(self, tag):
        match = PUBLIC_TAG.fullmatch(tag)
        if not match or "cloud" in match[2].lower():
            return None
        family, variant = match.groups()
        try:
            raw = self.get(f"{REGISTRY}/v2/library/{family}/manifests/{variant}")
            value = _object(raw)
            layers = value.get("layers")
            if value.get("schemaVersion") != 2 or not isinstance(layers, list) or not 1 <= len(layers) <= 128:
                return None
            if any(not isinstance(layer, dict) for layer in layers):
                return None
            weights = [layer for layer in layers if layer.get("mediaType") == "application/vnd.ollama.image.model"]
            if not any((_bytes(layer.get("size")) or 0) >= 64 * 1024**2 for layer in weights):
                return None
            return {"digest": sha256(raw).hexdigest(),
                    "size": sum(_bytes(layer.get("size")) or 0 for layer in layers)}
        except NETWORK_ERRORS + (ModelError,):
            return None

    def newest(self):
        parser = LibraryIndex()
        parser.feed(self.get(f"{LIBRARY}/search?o=newest").decode("utf-8", "replace"))
        if not parser.models:
            raise ModelError("Det nye katalogformat kunne ikke læses.")
        return parser.models


class LibraryIndex(HTMLParser):
    """Read model cards using their public links and short capability badges."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.family = None
        self.badges = set()
        self.models = {}

    def handle_starttag(self, tag, attrs):
        if tag != "a":
            return
        url = dict(attrs).get("href") or ""
        match = re.fullmatch(rf"/library/({FAMILY})", url)
        self.family = match[1] if match else None
        self.badges = set()

    def handle_data(self, data):
        value = data.strip().lower()
        if self.family and value in {"audio", "cloud", "embedding", "thinking", "tools", "vision"}:
            self.badges.add(value)

    def handle_endtag(self, tag):
        if tag == "a" and self.family:
            self.models.setdefault(self.family, frozenset(self.badges))
            self.family = None


def _kind(tag, badges=()):
    family = tag.split("/")[-1].split(":")[0].lower()
    if "embedding" in badges or "embed" in family or family.startswith(("bge-", "snowflake-arctic-embed", "all-minilm")):
        return "embed"
    return "chat"


def _use(kind, badges):
    if kind == "embed":
        return "Vektorsøgning og genfinding af relevante afsnit."
    if "vision" in badges:
        return "Chat med billeder, skærmbilleder og dokumenter."
    if "tools" in badges:
        return "Chat, ræsonnement og opgaver, hvor en agent bruger værktøjer."
    return "Tekst, spørgsmål og samtale. Prøv den med en af dine egne opgaver."


def _profile(tag, installed, badges=()):
    """Keep the original Ollama tag for inference. Display the identifiable model and its purpose."""
    kind = _kind(tag, badges)
    if tag in SUGGESTED:
        return SUGGESTED[tag]
    family, variant = tag.rsplit("/", 1)[-1].lower().split(":", 1)
    details = installed.get("details")
    details = details if isinstance(details, dict) else {}
    if family in {"iamfaded", "fadedai"}:
        parent = _tag(details.get("parent_model"))
        if parent == "qwen2.5:7b":
            return "Qwen 2.5 · 7B (lokal profil)", "Dansk chat, forklaringer og opsummering med PC’ens FadedAI-profil.", kind
        return "Lokal chatprofil · " + tag, "Almindelig chat med denne PC’s egne modelindstillinger.", kind
    if family.startswith("qwen3.5-9b-") and "hauhaucs" in family:
        return "Qwen 3.5 · 9B (HauhauCS Aggressive)", "Kreativ dialog, rollespil og fri tekst.", kind
    if family.startswith("lumimaid-v0.2-12b"):
        return "Lumimaid 0.2 · 12B", "Karakterdialog, længere fortællinger og rollespil.", kind
    if family == "gemma4" and variant.startswith(("e2b-", "e4b-")):
        return SUGGESTED["gemma4:" + variant[:3]]
    names = {"qwen2.5": "Qwen 2.5", "qwen2.5-coder": "Qwen 2.5 Coder", "moondream": "Moondream",
             "llama3.1": "Llama 3.1", "dolphin3": "Dolphin 3", "qwen3.5": "Qwen 3.5", "qwen3-vl": "Qwen 3 VL"}
    title = tag
    if family in names and re.fullmatch(r"[0-9.]+b", variant):
        title = f"{names[family]} · {variant.upper()}"
    return title, LOCAL_USE.get(family) or _use(kind, badges), kind


def _chat_task(messages):
    if any(msg.get("role") == "system" and "AGENT_WORKFLOW" in str(msg.get("content", "")) for msg in messages):
        return "agent"
    user = next((msg for msg in reversed(messages) if msg.get("role") == "user"), {})
    if user.get("images"):
        return "vision"
    text = _text(user.get("content"), 6000).lower()
    if "```" in text or re.search(r"\b(kode|koden|programmering|debug|python|javascript|swift|sql|compiler|traceback|typescript)\b", text):
        return "code"
    if re.search(r"\b(rollespil|roleplay|historie|fortælling|novelle|sangtekst|digt|karakterdialog)\b", text):
        return "creative"
    if re.search(r"\b(analys[eé]r|analyse|sammenlign|argumenter|vurd[eé]r|udred|årsager)\b", text):
        return "analysis"
    return "chat"


TASK_PREFERENCES = {
    "agent": ("qwen3.5:9b", "qwen3.5:4b", "nemotron-3.5-bolt:e4b", "gemma4:e2b"),
    "code": ("coder", "qwen3.5:9b", "qwen3.5:4b", "llama3.1"),
    "creative": ("lumimaid", "dolphin", "hauhaucs", "llama3.1"),
    "analysis": ("qwen3.5:9b", "llama3.1:8b", "qwen3.5:4b", "qwen2.5:7b"),
    "vision": ("qwen3-vl", "gemma4", "qwen3.5:", "moondream"),
    "chat": ("qwen3.5:4b", "qwen2.5:7b", "gemma4:e2b", "llama3.1:8b", "qwen3.5:2b"),
}
TASK_LABELS = {"agent": "sammenhængende agentopgaver", "code": "kode", "creative": "kreativ tekst", "analysis": "analyse", "vision": "billeder", "chat": "samtale"}


def _assessment(tag):
    family = tag.rsplit("/", 1)[-1].lower()
    if "coder" in family:
        return ("Beregning og JSON", {"role": "user", "content":
                'Beregn 7 + 5. Svar kun med et JSON-objekt med nøglen "sum" og resultatet som tal.'},
                {"sum": 12})
    if family.startswith(("qwen3-vl", "gemma4:", "moondream:")):
        # A locally generated 64 × 64 red RGB square. No network or user photograph is involved.
        image = ("iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAS0lEQVR42u3PQQkA"
                 "AAgAsetfWiP4FgYrsKZeS0BAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBA"
                 "QEBAQEBAQEBAQEBAQEDgsqnc8OJg6Ln3AAAAAElFTkSuQmCC")
        return ("Farvegenkendelse", {"role": "user", "images": [image], "content":
                "Hvilken farve har billedet? Svar med ét dansk farveord."}, "rød")
    if any(name in family for name in ("lumimaid", "dolphin", "hauhaucs")):
        return ("Karakterens hukommelse", {"role": "user", "content":
                "I en scene giver Eva sin nøgle til Adam, som lægger den i en blå skuffe. "
                "Hvem lagde nøglen i skuffen? Svar kun med fornavnet."}, "Adam")
    return ("Udtræk fra en dansk besked", {"role": "user", "content":
            "Besked: Vores møde var aftalt til 10:15, men er flyttet til 13:45. "
            "Svar kun med det nye klokkeslæt i formatet HH:MM."}, "13:45")


def _passes_assessment(reply, expected):
    if isinstance(expected, dict):
        try:
            return json.loads(reply) == expected
        except (ValueError, TypeError):
            return False
    return reply.strip().rstrip(".!").strip().casefold() == expected.casefold()


def fit_model(size, hardware, *, installed=False):
    """Estimate a short-context single model run; show how current and total capacity differ."""
    if not size:
        return {"state": "unknown", "detail": "Der er endnu ingen verificeret størrelse at beregne ud fra."}
    disk = hardware.get("diskFree")
    if not installed and type(disk) is int and disk < size + GIB:
        return {"state": "blocked", "detail": "Der er for lidt ledig plads på drevet med modellerne."}
    estimate = round(size * 1.25) + GIB
    cards = hardware.get("gpus", [])
    for card in cards:
        total, used = card.get("totalMiB"), card.get("usedMiB")
        if type(total) is int and type(used) is int and total >= used >= 0 and (total - used) * 1024**2 >= estimate:
            return {"state": "fit", "detail": "Estimat: kan køre på grafikkortet med en kort samtale.",
                    "memoryBytes": estimate}
    if any(type(card.get("totalMiB")) is int and card["totalMiB"] * 1024**2 >= estimate for card in cards):
        return {"state": "limited", "detail": "Grafikkortet er stort nok, når der er mere ledig grafikhukommelse.",
                "memoryBytes": estimate}
    memory, used = hardware.get("memoryTotal"), hardware.get("memoryUsed")
    if type(memory) is int and type(used) is int and memory >= used >= 0:
        if memory - used >= estimate:
            return {"state": "limited", "detail": "Estimat: kan køre med system-RAM. Svarene kan være langsommere.",
                    "memoryBytes": estimate}
        if memory >= estimate:
            return {"state": "limited", "detail": "Der skal frigøres RAM, før modellen sandsynligvis kan køre.",
                    "memoryBytes": estimate}
        return {"state": "blocked", "detail": "Modellen er større end den målte RAM og grafikhukommelse tillader.",
                "memoryBytes": estimate}
    return {"state": "unknown", "detail": "Kunne ikke måle nok hukommelse til at vurdere modellen.",
            "memoryBytes": estimate}


class Ollama:
    def __init__(self, origin):
        self.base = _local_origin(origin)

    def call(self, endpoint, body=None, *, timeout=4):
        try:
            data = _request_bytes("POST" if body is not None else "GET", self.base + endpoint,
                                  body=body, timeout=(2, timeout))
            return _object(data) if data else {}
        except NETWORK_ERRORS as exc:
            raise ModelError("Ollama svarer ikke på PC’en.") from exc

    def models(self, endpoint="/api/tags"):
        rows = self.call(endpoint).get("models")
        if not isinstance(rows, list):
            raise ModelError("Ollama returnerede ingen læsbar modelliste.")
        return {name: row for row in rows if isinstance(row, dict)
                and (name := _tag(row.get("model") or row.get("name")))}

    def pull(self, tag, progress, *, size=None):
        last_percent = 0
        # Ollama streams individual blob download counters.
        started = time.monotonic()
        blobs = {}
        try:
            with _http("POST", self.base + "/api/pull", body={"model": tag, "stream": True},
                       timeout=(4, 120)) as response:
                if response.status != 200:
                    raise ModelError("Hentningen kunne ikke begynde.")
                while line := response.readline(16_385):
                    if time.monotonic() - started > 6 * 3600:
                        raise ModelError("Hentningen overskred seks timer.")
                    if len(line) > 16_384:
                        raise ModelError("Status fra modelhentningen kunne ikke læses.")
                    if not line.strip():
                        continue
                    row = _object(line)
                    if row.get("error"):
                        raise ModelError("Ollama kunne ikke hente eller verificere modelpakken.")
                    layer = _digest(row.get("digest"))
                    total, done = _bytes(row.get("total")), _bytes(row.get("completed"))
                    if layer and total and len(blobs) < 128:
                        blobs[layer] = (min(done or 0, total), total)
                        completed = sum(item[0] for item in blobs.values())
                        expected = max(size or 0, sum(item[1] for item in blobs.values()))
                        percent = min(97, round(100 * completed / expected))
                        last_percent = max(last_percent, percent)
                        progress(last_percent)
                    if row.get("status") == "success":
                        return
        except NETWORK_ERRORS as exc:
            raise ModelError("Forbindelsen til modelhentningen blev afbrudt. Du kan prøve igen.") from exc
        raise ModelError("Ollama bekræftede ikke, at hentningen blev færdig.")

    def test(self, tag, kind):
        if kind == "embed":
            self.assert_local(tag, "embedding")
            output = self.call("/api/embed", {"model": tag, "input": "FadedAI modelprøve",
                                               "keep_alive": 0}, timeout=180).get("embeddings")
            if isinstance(output, list) and output and isinstance(output[0], list) and output[0]:
                return
        else:
            reply = self.chat(tag, [{"role": "user", "content": "Svar kun med ét dansk ord: Klar"}], probe=True)
            if reply:
                return
        raise ModelError("Modellen kunne åbnes, men returnerede intet brugbart prøvesvar.")

    def assert_local(self, tag, capability):
        model = self.call("/api/show", {"model": tag})
        capabilities = model.get("capabilities")
        modelfile = _text(model.get("modelfile"), 2000)
        if (model.get("remote_host") or model.get("remote_model") or tag.lower().endswith("-cloud")
                or re.search(r"(?im)^\s*FROM\s+(?:https?://|[^ \r\n]+-cloud(?:\s|$))", modelfile)):
            raise ModelError("Denne model bruger en ekstern server. Vælg en lokal model.")
        if isinstance(capabilities, list) and capability not in capabilities:
            raise ModelError("Den installerede model understøtter ikke denne opgave.")

    def chat(self, tag, messages, *, probe=False, schema=None):
        self.assert_local(tag, "vision" if any(item.get("images") for item in messages) else "completion")
        payload = {"model": tag, "messages": messages, "stream": False, "keep_alive": 0,
                   "options": {"num_ctx": 2048 if probe else 4096, "num_predict": 32 if probe else 800}}
        if not probe and _chat_task(messages) == "agent":
            payload["options"].update(num_ctx=8192, num_predict=1200)
        family = tag.rsplit("/", 1)[-1].lower()
        if schema is not None:
            payload["format"] = schema
            payload["options"]["temperature"] = 0.2
        if family.startswith(("qwen3.5", "gemma4:", "lfm3:", "gpt-oss:", "nemotron-3.5-bolt:")):
            payload["think"] = False
        output = self.call("/api/chat", payload, timeout=180)
        message = output.get("message")
        return _text(message.get("content"), 24_000) if isinstance(message, dict) else ""


def _disk_path():
    root = Path(os.environ.get("OLLAMA_MODELS", Path.home() / ".ollama/models")).expanduser().absolute()
    while not root.exists() and root != root.parent:
        root = root.parent
    return root


def _hardware():
    directory = _disk_path()
    try:
        from sweatcaster.pc_metrics import read_metrics

        return read_metrics(directory)
    except (ImportError, OSError):
        hardware = {"gpus": []}
    try:
        disk = shutil.disk_usage(directory)
        hardware.update(diskFree=disk.free, diskTotal=disk.total)
    except OSError:
        pass
    if os.name == "nt":
        class Memory(ctypes.Structure):
            _fields_ = [("length", ctypes.c_uint32), ("load", ctypes.c_uint32)] + [
                (name, ctypes.c_uint64) for name in (
                    "total", "available", "page_total", "page_available", "virtual_total", "virtual_available", "reserved",
                )
            ]

        memory = Memory()
        memory.length = ctypes.sizeof(memory)
        if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(memory)):
            hardware.update(memoryTotal=memory.total, memoryUsed=memory.total - memory.available)
    command = shutil.which("nvidia-smi")
    if command:
        try:
            result = subprocess.run(
                [command, "--query-gpu=index,name,memory.used,memory.total", "--format=csv,noheader,nounits"],
                check=True, capture_output=True, timeout=3, encoding="utf-8", errors="replace",
                creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
            )
            for fields in csv.reader(result.stdout.splitlines(), skipinitialspace=True):
                if len(fields) == 4:
                    index, name, used, total = fields
                    if all(value.isascii() and value.isdigit() for value in (index, used, total)):
                        hardware["gpus"].append({"id": index, "name": name, "usedMiB": int(used), "totalMiB": int(total)})
        except (OSError, subprocess.SubprocessError):
            pass
    return hardware


def _state_file(path, payload):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = None
    try:
        with NamedTemporaryFile(mode="w", encoding="utf-8", dir=path.parent, delete=False) as handle:
            temporary = Path(handle.name)
            json.dump(payload, handle, ensure_ascii=False)
        temporary.replace(path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def _model_row(tag, *, title, engine, state, detail, use, fit, hardware, size=None,
               version=None, candidate=None, source="På denne PC", url=None, actions=(), **extra):
    return {"id": tag, "title": title, "engine": engine, "state": state, "detail": detail, "use": use,
            "sizeBytes": size, "version": version, "candidateVersion": candidate,
            "updateAvailable": bool(version and candidate and version != candidate),
            "fit": fit or fit_model(size, hardware, installed=bool(version)),
            "source": source, "sourceUrl": url, "actions": list(actions), "action": next(iter(actions), None), **extra}


def _engine(id, title, state, detail, queue=None):
    return {"id": id, "title": title, "state": state, "detail": detail, "queue": queue}


def _read_engine(base, path, limit=MAX_METADATA):
    return _object(_request_bytes("GET", base + path, timeout=(2, 4), max_bytes=limit))


def _choices(base, node, field):
    payload = _read_engine(base, f"/object_info/{node}", 200_000)
    try:
        values = payload[node]["input"]["required"][field][0]
    except (KeyError, TypeError, IndexError):
        return []
    return [value for value in values if isinstance(value, str) and len(value) <= 180] if isinstance(values, list) else []


class DesktopModels:
    def __init__(self, ollama_origin="http://127.0.0.1:11434", *, settings=None, state_path=None,
                 is_idle=None, lease=None, studio_catalog=None, voice_catalog=None, hardware=_hardware, protected_tags=(),
                 ollama=None, registry=None, media=None, launch=None, clock=time.monotonic):
        self.settings = settings
        self.protected_tags = frozenset(protected_tags)
        self.ollama = ollama or Ollama(getattr(settings, "ollama_origin", ollama_origin))
        self.registry = registry or Registry()
        self.state_path = Path(state_path) if state_path is not None else None
        self.is_idle = is_idle or (lambda: True)
        self.lease = lease or (lambda _tag: nullcontext())
        self.studio_catalog = studio_catalog
        self.voice_catalog = voice_catalog
        self.hardware = hardware
        self.media = media or self._media
        self.launch = launch or (lambda task: Thread(target=task, name="fadedai-model", daemon=True).start())
        self.clock = clock
        self.lock = Lock()
        self.discovery_lock = Lock()
        self.jobs = {}
        self.active = None
        self.cache = {}
        self.last_discovery = None
        self.discovery_detail = "Tjek Ollamas modelkatalog for aktuelle forslag og ændrede versioner."
        self.preferences = self._load_preferences()
        self.outcomes_path = self.state_path.with_suffix(".auto.json") if self.state_path else None
        self.outcomes = self._load_outcomes()

    def _load_outcomes(self):
        if self.outcomes_path is None:
            return {}
        try:
            if self.outcomes_path.stat().st_size <= 48_000:
                data = _object(self.outcomes_path.read_bytes())
                return {digest: values for digest, values in list(data.items())[-96:]
                        if _digest(digest) == digest and isinstance(values, list) and 0 < len(values) <= 8
                        and all(type(value) is bool for value in values)}
        except (OSError, ModelError):
            pass
        return {}

    def record_auto_result(self, tag, digest, success):
        if not _tag(tag) or not digest or _digest(digest) != digest or type(success) is not bool:
            return
        # Evidence belongs to model bytes. Store only eight booleans per version, never conversation data.
        with self.lock:
            values = self.outcomes.pop(digest, [])[-7:] + [success]
            self.outcomes[digest] = values
            if len(self.outcomes) > 96:
                del self.outcomes[next(iter(self.outcomes))]
            if self.outcomes_path:
                try:
                    _state_file(self.outcomes_path, self.outcomes)
                except OSError:
                    pass  # An unavailable preferences folder must not discard a completed chat reply.

    def _load_preferences(self):
        empty = {"selectedModel": None, "verified": {}, "rollback": {}}
        if self.state_path is None:
            return empty
        try:
            if self.state_path.stat().st_size > 200_000:
                return empty
            raw = _object(self.state_path.read_bytes())
            valid = {k: digest for k, v in raw.get("verified", {}).items() if _tag(k) and (digest := _digest(v))}
            rollback = {k: v for k, v in raw.get("rollback", {}).items()
                        if _tag(k) and _tag(v) and v.startswith(BACKUP_PREFIX)}
            return {"selectedModel": _tag(raw.get("selectedModel")), "verified": valid, "rollback": rollback}
        except (OSError, ModelError, AttributeError, TypeError):
            return empty

    def _save_preferences(self, prefs):
        with self.lock:
            if self.state_path is not None:
                _state_file(self.state_path, prefs)
            self.preferences = prefs

    def _media(self, hardware):
        rows = []
        comfy_state = "offline"
        count = None
        comfy = "http://127.0.0.1:8188"
        try:
            status = _read_engine(comfy, "/system_stats", 65_536)
            version = status.get("system", {}).get("comfyui_version")
            if not isinstance(version, str) or not version:
                raise ModelError("Svaret kom fra en anden tjeneste end ComfyUI.")
            comfy_state = "ready"
            queue = _read_engine(comfy, "/queue")
            if all(isinstance(queue.get(name), list) for name in ("queue_running", "queue_pending")):
                count = len(queue["queue_running"]) + len(queue["queue_pending"])
            if count is not None and count > 0:
                comfy_state = "busy"
            images = _choices(comfy, "CheckpointLoaderSimple", "ckpt_name")
            for name in images:
                rows.append(_model_row(f"image:{name}", title=name, engine="image", state="installed",
                                       detail="ComfyUI finder denne billedmodel.",
                                       use="Tekst til billede, når studiets opskrift understøtter modellen.",
                                       hardware=hardware, fit=None))
            unets = _choices(comfy, "UNETLoader", "unet_name")
            for name in unets:
                if "flux" in name.lower():
                    rows.append(_model_row(f"image:{name}", title=name, engine="image", state="installed",
                                           detail="ComfyUI finder vægtene. Se opskriftens øvrige krav i billedstudiet.",
                                           use="Billedgenerering og redigering med en kompatibel FLUX-opskrift.",
                                           hardware=hardware, fit=None))
        except NETWORK_ERRORS + (ModelError, AttributeError):
            pass
        try:
            song_url = _local_origin(os.environ.get("FADEDAI_SONG_ENGINE", "http://127.0.0.1:8001"))
            health = _read_engine(song_url, "/health", 50_000)
            status = health.get("data", health)
            music_ready = isinstance(status, dict) and status.get("status") == "ok" and status.get("service") == "ACE-Step API"
        except NETWORK_ERRORS + (ModelError, ValueError):
            music_ready = False
        songs = "ready" if music_ready else "offline"
        video = comfy_state
        if self.studio_catalog is not None:
            try:
                catalog = self.studio_catalog()
                for mode in catalog.get("modes", []):
                    missing = mode.get("missing") or []
                    rows.append(_model_row(f"video:{mode['id']}", title=mode["title"], engine="video",
                                           state="installed" if mode["ready"] else "offline",
                                           detail=("Klar til en videoopgave." if mode["ready"]
                                                   else f"Afventer model eller motor. {', '.join(missing)}".strip()),
                                           use="Billede til video." if mode.get("photos") else "Tekst til video.",
                                           hardware=hardware, fit=None))
                if any(mode.get("ready") for mode in catalog.get("modes", [])) and video == "offline":
                    video = "ready"
            except NETWORK_ERRORS + (ModelError, KeyError, TypeError, AttributeError):
                pass
        rows.append(_model_row("music:ace-step", title="ACE-Step", engine="music",
                               state="installed" if music_ready else "offline",
                               detail="ACE-Step svarer på PC’en." if music_ready else "ACE-Step er ikke tilgængelig.",
                               use="Lav og remix sange, eller brug en eksisterende lydfil som inspiration.",
                               hardware=hardware, fit=None))
        engines = [
            _engine("image", "ComfyUI · billeder", comfy_state,
                    "ComfyUI svarer." if comfy_state != "offline" else "ComfyUI svarer ikke.", count),
            _engine("video", "PC-videostudie", video,
                    "Deler genereringskø med ComfyUI." if video != "offline" else "PC-videostudiet er ikke tilgængeligt.", count),
            _engine("music", "ACE-Step · musik", songs,
                    "ACE-Step svarer." if music_ready else "ACE-Step svarer ikke."),
        ]
        if self.voice_catalog is not None:
            try:
                voices = self.voice_catalog().get("voices", [])
                for voice in voices:
                    if not isinstance(voice, str) or not re.fullmatch(r"[a-z0-9-]{1,60}", voice):
                        continue
                    engine, _, name = voice.partition("-")
                    label = {"roest": "Røst", "kokoro": "Kokoro"}.get(engine, engine.capitalize())
                    rows.append(_model_row(f"voice:{voice}", title=f"{label} · {name.capitalize()}",
                                           engine="voice", state="installed", detail="Installeret stemme på PC’en.",
                                           use="Dansk oplæsning." if engine in {"roest", "piper"} else "Engelsk oplæsning.",
                                           hardware=hardware, fit=None))
                voice_ready = any(row["engine"] == "voice" for row in rows)
                engines.append(_engine("voice", "Lokale stemmer", "ready" if voice_ready else "offline",
                                       "Stemmerne kan vælges i agenterne." if voice_ready else "Ingen lokale stemmer blev fundet."))
            except NETWORK_ERRORS + (ModelError, AttributeError, TypeError):
                engines.append(_engine("voice", "Lokale stemmer", "offline", "Stemmekataloget kunne ikke læses."))
        return engines, rows

    def _query_discovery(self, installed):
        with self.discovery_lock:
            now = self.clock()
            if self.last_discovery is not None and now - self.last_discovery < DISCOVERY_TTL:
                return
            sources = dict.fromkeys(SUGGESTED, ())
            for tag in installed:
                if PUBLIC_TAG.fullmatch(tag) and not tag.startswith(BACKUP_PREFIX) and tag != SERVICE_PROFILE:
                    sources.setdefault(tag, ())
            newest = {}
            try:
                newest = self.registry.newest()
            except NETWORK_ERRORS + (ModelError,):
                pass
            # Try new public families alongside the stable, explicitly described options.
            safe_recent = [(name, badges) for name, badges in newest.items()
                           if "cloud" not in badges and "audio" not in badges and name not in LOCAL_USE]
            for family, badges in safe_recent[:10]:
                sources.setdefault(f"{family}:latest", badges)
            with ThreadPoolExecutor(max_workers=8) as pool:
                tags = list(sources)[:36]
                found = {tag: dict(result, badges=sources[tag], recent=tag.split(":")[0] in newest)
                         for tag, result in zip(tags, pool.map(self.registry.manifest, tags)) if result}
            old = self.cache
            self.cache = found or old
            self.last_discovery = now
            if not found:
                self.discovery_detail = "Kataloget kunne ikke nås. Tidligere forslag er bevaret."
            elif not newest:
                self.discovery_detail = "Versionerne er kontrolleret. Listen over de nyeste modeller kunne ikke hentes."
            else:
                self.discovery_detail = "Nyeste modeller og versionsændringer i det offentlige Ollama-katalog er kontrolleret."

    def inventory(self, discover=False):
        hardware = self.hardware()
        ollama_state = "ready"
        try:
            installed = self.ollama.models()
        except ModelError:
            installed, ollama_state = {}, "offline"
        if discover:
            self._query_discovery(installed)
        try:
            loaded = self.ollama.models("/api/ps") if ollama_state == "ready" else {}
        except ModelError:
            loaded = {}
        with self.lock:
            prefs = self.preferences
            outcomes = dict(self.outcomes)
            jobs = [dict(job) for job in reversed(list(self.jobs.values()))]
            active = self.active is not None
        candidates = self.cache
        rows = []
        for tag in dict.fromkeys([*installed, *candidates]):
            if tag.startswith(BACKUP_PREFIX):
                continue
            current, remote = installed.get(tag), candidates.get(tag, {})
            exists = current is not None
            current = current or {}
            digest = _digest(current.get("digest"))
            remote_digest = remote.get("digest")
            size = _bytes(current.get("size")) or remote.get("size")
            badges = remote.get("badges", ())
            title, use, kind = _profile(tag, current, badges)
            verified = bool(digest and prefs["verified"].get(tag) == digest)
            state = "available"
            detail = "Findes i det officielle modelkatalog."
            actions = []
            if exists:
                state = "loaded" if tag in loaded else "verified" if verified else "installed"
                detail = {"loaded": "Indlæst i hukommelsen.", "verified": "Hentet og afprøvet på denne PC.",
                          "installed": "Hentet på denne PC."}[state]
                actions = ["test"] if self._can_run(tag, current) else []
                if verified and kind == "chat":
                    actions.insert(0, "activate")
                if digest and remote_digest and digest != remote_digest:
                    if tag in self.protected_tags:
                        detail += " Ny version fundet. Denne model deles med iPhone, så vælg en anden model til Windows."
                    else:
                        actions.insert(0, "update")
                backup = installed.get(prefs["rollback"].get(tag), {})
                if tag not in self.protected_tags and backup and _digest(backup.get("digest")) != digest:
                    actions.append("rollback")
            elif remote and ollama_state == "ready":
                actions = ["download"]
            elif ollama_state == "offline":
                state, detail = "offline", "Start Ollama for at læse og bruge modellerne."
            if active:
                actions = []
            details = current.get("details")
            quant = _text(details.get("quantization_level"), 40) if isinstance(details, dict) else ""
            installed_fit = fit_model(size, hardware, installed=exists)
            row_fit = fit_model(remote["size"], hardware) if remote and digest and digest != remote_digest else installed_fit
            if row_fit["state"] == "blocked":
                actions = [action for action in actions if action not in {"download", "update"}]
            chat_eligible = bool(exists and kind == "chat" and self._can_run(tag, current)
                                 and digest and installed_fit["state"] != "blocked" and tag != SERVICE_PROFILE)
            if tag == SERVICE_PROFILE:
                detail = "Intern profil til PC-tjenesten. Vælg grundmodellen til almindelig chat."
                actions = []
            rows.append(_model_row(tag, title=title, engine="chat", state=state, detail=detail,
                                   use=use, hardware=hardware, fit=row_fit, size=size, version=digest or remote_digest,
                                   candidate=remote_digest, actions=actions, source="Ollama",
                                   url=f"{LIBRARY}/library/{tag}" if tag != SERVICE_PROFILE and PUBLIC_TAG.fullmatch(tag) else None,
                                   quantization=quant, selected=prefs["selectedModel"] == tag, kind=kind,
                                   chatEligible=chat_eligible, localProfile=tag == SERVICE_PROFILE,
                                   autoEvidence=len(outcomes.get(digest, [])),
                                   recent=remote.get("recent", False),
                                   candidateSizeBytes=remote.get("size"), loadedVram=_bytes(loaded.get(tag, {}).get("size_vram"))))
        try:
            engines, media_models = self.media(hardware)
        except (ImportError, OSError, ModelError):
            engines, media_models = [], []
        # Preview only the same actual local inventory and digest-bound outcomes.
        # This reads no personal prompts and never starts a model or HTTP request.
        preferred = prefs["selectedModel"] or self.configured_model()
        auto_choices = {}
        for task in TASK_PREFERENCES:
            selected = self._auto_candidate(task, installed, hardware, preferred, outcomes)
            if selected:
                recent = outcomes.get(selected["digest"], [])[-4:]
                auto_choices[task] = {"id": selected["model"], "title": selected["modelTitle"],
                                      "reason": selected["autoReason"],
                                      "tested": len(recent), "passed": sum(bool(item) for item in recent)}
        auto_state = ("offline" if ollama_state == "offline" else "busy" if active else
                      "available" if "chat" in auto_choices else "missing")
        info = "Ollama svarer på denne PC." if ollama_state == "ready" else "Ollama svarer ikke på denne PC."
        if active:
            ollama_state, info = "busy", "Modelcenter kører en opgave."
        return {"hardware": hardware, "engines": [_engine("chat", "Ollama · chat", ollama_state, info), *engines],
                "models": rows + media_models, "jobs": jobs,
                "autoPreview": {"state": auto_state, "choices": auto_choices},
                "selectedModel": prefs["selectedModel"], "configuredModel": getattr(self.settings, "ollama_model", None),
                "discovery": {"state": "checked" if self.last_discovery is not None else "idle",
                              "detail": self.discovery_detail}}

    @staticmethod
    def _can_run(tag, row):
        details = row.get("details")
        return (_tag(tag) and not tag.lower().endswith(("-cloud", ":cloud")) and not row.get("remote_host")
                and not row.get("remote_model") and not tag.startswith(BACKUP_PREFIX)
                and not (isinstance(details, dict) and (details.get("remote_host") or details.get("remote_model")))
                and (_bytes(row.get("size")) or 0) >= 64 * 1024**2)

    def _update_job(self, job, **values):
        with self.lock:
            job.update(values)

    def status(self, job_id):
        with self.lock:
            if job_id not in self.jobs:
                raise ModelError("Modelopgaven findes ikke.")
            return dict(self.jobs[job_id])

    def request(self, body):
        if not isinstance(body, dict):
            raise ModelError("Vælg en model og en handling.")
        tag, action = _tag(body.get("id")), body.get("action")
        if not tag or tag.startswith(BACKUP_PREFIX) or action not in ("download", "test", "assess", "activate", "update", "rollback"):
            raise ModelError("Vælg en model og en handling fra Modelcenter.")
        expected = _digest(body.get("expectedVersion"))
        if action == "assess" and (not expected or tag == SERVICE_PROFILE):
            raise ModelError("Vælg en installeret chatmodel med en kendt version til prøven.")
        if tag in self.protected_tags and action in ("update", "rollback"):
            raise ModelError("Modellen deles med iPhone. Vælg en særskilt model til Windows.")
        if action in ("download", "activate", "update", "rollback") and body.get("confirmed") is not True:
            raise ModelError("Godkend ændringen i Modelcenter først.")
        with self.lock:
            if self.active is not None:
                raise ModelError("Vent på den nuværende modelopgave.")
            manifest = self.cache.get(tag)
            if action in ("download", "update") and manifest is None:
                raise ModelError("Tjek modellens aktuelle version i Modelcenter først.")
            if len(self.jobs) >= 24:
                self.jobs.pop(next(iter(self.jobs)))
            job = {"id": str(uuid4()), "model": tag, "action": action, "state": "queued",
                   "detail": "Klargør modelopgaven på PC’en.", "percent": 0}
            if action == "assess":
                job["expectedVersion"] = expected
            self.active = job["id"]
            self.jobs[job["id"]] = job
        try:
            self.launch(lambda: self._run(job, manifest))
        except RuntimeError as error:
            self._update_job(job, state="failed", detail="Kunne ikke starte modelopgaven.")
            with self.lock:
                self.active = None
            raise ModelError(job["detail"]) from error
        return self.status(job["id"])

    def _run(self, job, manifest):
        tag, action = job["model"], job["action"]
        try:
            if not self.is_idle():
                raise ModelError("PC’en arbejder på en anden opgave. Vent til den er færdig.")
            # Keep paired iPhone inference separate from this model test or download.
            with self.lease(tag):
                current = self.ollama.models().get(tag, {})
                if action in ("test", "assess", "activate") and not self._can_run(tag, current):
                    raise ModelError("Der er ingen bekræftet lokal modelversion at bruge.")
                kind = _kind(tag, (manifest or {}).get("badges", ()))
                if action == "activate":
                    self._activate(tag, current, kind)
                    message = "Modelcenter bruger nu denne PC-model til din chat."
                elif action == "test":
                    self._test(job, tag, kind)
                    message = "Modellen gav et gyldigt prøvesvar på denne PC."
                elif action == "assess":
                    digest = _digest(current.get("digest"))
                    if kind != "chat" or digest != job["expectedVersion"]:
                        raise ModelError("Modelversionen er ændret eller kan ikke bruges til chat. Tjek listen igen.")
                    if fit_model(_bytes(current.get("size")), self.hardware(), installed=True)["state"] == "blocked":
                        raise ModelError("Modellen kræver mere hukommelse end denne PC har.")
                    label, prompt, expected = _assessment(tag)
                    self._update_job(job, state="running", detail=f"Prøver modellen på PC’en. {label}.")
                    reply = self.ollama.chat(tag, [prompt], probe=True)
                    if _digest(self.ollama.models().get(tag, {}).get("digest")) != digest:
                        raise ModelError("Modelversionen skiftede under prøven. Kør en ny prøve.")
                    passed = _passes_assessment(reply, expected)
                    self.record_auto_result(tag, digest, passed)
                    if not passed:
                        raise ModelError(f"{label}. Svaret ramte ikke facit. Auto vægter versionen lavere ved næste valg.")
                    message = f"{label}. Svaret matchede facit. Resultatet tæller med i Autos næste valg."
                elif action == "rollback":
                    self._rollback(job, tag, kind)
                    message = "Den tidligere version er gendannet og afprøvet."
                else:
                    self._download(job, tag, current, manifest, kind)
                    message = "Modellen er hentet og har bestået en lokal prøve. Du kan vælge den i Modelcenter."
                self._update_job(job, state="ready", percent=100, detail=message)
        except (ModelError, OSError, RuntimeError) as exc:
            message = str(exc) if isinstance(exc, ModelError) else "Kunne ikke gennemføre modelopgaven på PC’en."
            self._update_job(job, state="failed", detail=message)
        finally:
            with self.lock:
                self.active = None

    def _activate(self, tag, row, kind):
        prefs = self.preferences
        digest = _digest(row.get("digest"))
        if kind != "chat" or not digest or prefs["verified"].get(tag) != digest:
            raise ModelError("Modellen skal bestå en prøve på denne PC, før den kan blive aktiv i chat.")
        self._save_preferences(dict(prefs, selectedModel=tag))

    def _test(self, job, tag, kind):
        self._update_job(job, state="running", percent=max(job["percent"], 92),
                         detail="Laver en lokal prøve, så modellen rent faktisk skal svare.")
        old = self.ollama.models().get(tag, {})
        digest = _digest(old.get("digest"))
        if not digest or not self._can_run(tag, old):
            raise ModelError("Modellens lokale version kunne ikke genkendes.")
        self.ollama.test(tag, kind)
        if _digest(self.ollama.models().get(tag, {}).get("digest")) != digest:
            raise ModelError("Modellen skiftede version under prøven. Prøv igen.")
        prefs = self.preferences
        self._save_preferences(dict(prefs, verified={**prefs["verified"], tag: digest}))

    def _backup(self, tag, digest):
        backup = f"{BACKUP_PREFIX}{sha256(tag.encode()).hexdigest()[:16]}:{digest[:16]}"
        self.ollama.call("/api/copy", {"source": tag, "destination": backup})
        if _digest(self.ollama.models().get(backup, {}).get("digest")) != digest:
            raise ModelError("Kunne ikke sikre en kopi af den nuværende model. Ændringen blev afbrudt.")
        prefs = self.preferences
        self._save_preferences(dict(prefs, rollback={**prefs["rollback"], tag: backup}))
        return backup

    def _restore(self, tag, backup, digest):
        self.ollama.call("/api/copy", {"source": backup, "destination": tag})
        if _digest(self.ollama.models().get(tag, {}).get("digest")) != digest:
            raise ModelError("Kunne ikke bekræfte gendannelsen. Den tidligere modelkopi ligger stadig på PC’en.")

    def _download(self, job, tag, current, manifest, kind):
        latest = self.registry.manifest(tag)
        if not latest or latest.get("digest") != manifest["digest"]:
            self.last_discovery = None
            raise ModelError("Kildens modelversion er ændret. Tjek kataloget igen, før du henter.")
        size = latest["size"]
        if fit_model(size, self.hardware())["state"] == "blocked":
            raise ModelError("Modellen passer ikke til den målte lagerplads eller hukommelse.")
        old = _digest(current.get("digest"))
        if current and job["action"] != "update":
            raise ModelError("Modellen findes allerede. Vælg Prøv eller Opdatér.")
        if job["action"] == "update" and (not old or old == latest["digest"]):
            raise ModelError("Der er ingen ny verificeret version af den installerede model.")
        backup = self._backup(tag, old) if old else None
        self._update_job(job, state="running", detail="Henter modellen fra det officielle Ollama-katalog.")
        try:
            self.ollama.pull(tag, lambda percent: self._update_job(job, percent=percent), size=size)
            if _digest(self.ollama.models().get(tag, {}).get("digest")) != latest["digest"]:
                raise ModelError("Den hentede versions kontrolsum svarer ikke til modelkataloget.")
            self._test(job, tag, kind)
        except (ModelError, OSError) as exc:
            if backup is not None:
                self._restore(tag, backup, old)
                raise ModelError(f"{exc} Den tidligere version er gendannet.") from exc
            raise

    def _rollback(self, job, tag, kind):
        prefs = self.preferences
        backup = prefs["rollback"].get(tag)
        models = self.ollama.models()
        previous = _digest(models.get(backup, {}).get("digest"))
        current = _digest(models.get(tag, {}).get("digest"))
        if not backup or not previous or previous == current:
            raise ModelError("Der ligger ingen anden lokal version at gendanne.")
        current_backup = self._backup(tag, current) if current else None
        try:
            self._restore(tag, backup, previous)
            self._test(job, tag, kind)
        except (ModelError, OSError) as exc:
            if current_backup is not None:
                self._restore(tag, current_backup, current)
                raise ModelError(f"{exc} Den fungerende version er gendannet.") from exc
            raise

    def preferred_model(self):
        with self.lock:
            return self.preferences["selectedModel"]

    def configured_model(self):
        return getattr(self.settings, "ollama_model", None)

    def auto_model(self, messages, *, private=False):
        task = _chat_task(messages)
        hardware = self.hardware()
        preferred = self.preferred_model() or self.configured_model()
        with self.lock:
            outcomes = dict(self.outcomes)
        selection = self._auto_candidate(task, self.ollama.models(), hardware, preferred, outcomes)
        if selection is None:
            raise ModelError("Auto fandt ingen egnet lokal model. Åbn Modelcenter for at se mulighederne.")
        return selection

    def _auto_candidate(self, task, installed, hardware, preferred, outcomes):
        """One scoring path for the preview and live inference. Never probes or generates."""
        choices = []
        for tag, row in installed.items():
            digest = _digest(row.get("digest"))
            if not digest or tag == SERVICE_PROFILE or not self._can_run(tag, row):
                continue
            title, _, kind = _profile(tag, row)
            fit = fit_model(_bytes(row.get("size")), hardware, installed=True)["state"]
            if kind != "chat" or fit == "blocked":
                continue
            name = tag.rsplit("/", 1)[-1].lower()
            rank = next((index for index, pattern in enumerate(TASK_PREFERENCES[task]) if pattern in name), None)
            if task == "vision" and rank is None:
                continue
            score = 30 - 3 * rank if rank is not None else 0
            if task == "agent" and rank is not None:
                score = 45 - 10 * rank
            # Recent failures count more heavily than successes. A newer digest starts without a history.
            recent = outcomes.get(digest, [])
            score += sum(1 if ok else -12 for ok in recent[-4:])
            score += 6 if fit == "fit" else 0
            score += 2 if tag == preferred else 0
            reason = f"Valgt til {TASK_LABELS[task]}." if rank is not None else "Valgt blandt lokale chatmodeller."
            if recent and all(recent[-2:]):
                reason += " Modellen har svaret ved tidligere brug på PC’en."
            specialty = -rank if rank is not None else -100
            choices.append((score, specialty, tag, {"model": tag, "modelTitle": title, "digest": digest, "autoReason": reason}))
        return max(choices, key=lambda item: item[:3])[3] if choices else None

    def chat(self, messages, model=None, *, allow_installed=False, private=False, auto_selection=None, schema=None):
        if not self.is_idle():
            raise ModelError("PC’en bruger allerede en anden model. Prøv igen, når den er ledig.")
        with self.lock:
            if self.active is not None:
                raise ModelError("Vent på den nuværende modelopgave.")
            self.active = "chat"
        try:
            automatic = model == "auto"
            selection = None
            tag = _tag(model)
            if automatic:
                selection = auto_selection or self.auto_model(messages, private=private)
                tag = _tag(selection["model"])
            elif model is None:
                installed = self.ollama.models()
                preferred = self.preferred_model()
                defaults = (preferred, self.configured_model()) if allow_installed else (preferred,)
                tag = next((candidate for candidate in map(_tag, defaults) if candidate in installed), None)
            if not tag:
                raise ModelError("Vælg en installeret lokal chatmodel i modelvælgeren.")
            with self.lease(tag):
                row = self.ollama.models().get(tag, {})
                digest = _digest(row.get("digest"))
                if not digest or not self._can_run(tag, row):
                    raise ModelError("Vælg en installeret lokal chatmodel i modelvælgeren.")
                if automatic and selection["digest"] != digest:
                    raise ModelError("Modelversionen skiftede efter Autos valg. Prøv igen.")
                if not automatic and not allow_installed and self.preferences["verified"].get(tag) != digest:
                    raise ModelError("Prøv modellen i Modelcenter før næste samtale.")
                reply = self.ollama.chat(tag, messages, **({"schema": schema} if schema is not None else {}))
                if automatic and not private:
                    try:
                        if _digest(self.ollama.models().get(tag, {}).get("digest")) == digest:
                            self.record_auto_result(tag, digest, bool(reply))
                    except ModelError:
                        pass  # The answer is usable even if its model version can no longer be confirmed.
                if not reply:
                    raise ModelError("Modellen returnerede et tomt svar.")
                if automatic:
                    return {"model": tag, "text": reply, "modelTitle": selection["modelTitle"], "autoReason": selection["autoReason"]}
                return {"model": tag, "text": reply}
        finally:
            with self.lock:
                self.active = None
