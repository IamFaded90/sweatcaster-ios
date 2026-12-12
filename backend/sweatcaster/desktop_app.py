"""Loopback-only desktop control center. The paired iPhone API remains separate."""

import argparse
from contextlib import contextmanager, suppress
from email import policy
from email.parser import BytesParser
from hmac import compare_digest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import secrets
import socket
import sqlite3
import threading
import time
from types import SimpleNamespace
from urllib.parse import parse_qs, urlsplit
from uuid import uuid4

from sweatcaster.desktop_ci_repair import DesktopCIRepair
from sweatcaster.desktop_agenda import DesktopAgenda
from sweatcaster.desktop_performance import PerformanceCheck
from sweatcaster.desktop_cases import DesktopCases
from sweatcaster.desktop_helpers import DesktopHelpers
from sweatcaster.desktop_companion import DesktopCompanion
from sweatcaster.desktop_live import DesktopLive
from sweatcaster.desktop_models import DesktopModels, ModelError
from sweatcaster.desktop_repair import DesktopRepair, RepairError
from sweatcaster.desktop_runtime import Backend, DesktopError, Supervisor, checkpoint, open_window, valid_id
from sweatcaster.desktop_studios import SONG, VIDEO, Studios, text_field
from sweatcaster.desktop_studio_inputs import MAX_UPLOAD
from sweatcaster.desktop_tasks import DesktopTasks
from sweatcaster.desktop_memory import PersonalMemory
from sweatcaster.desktop_agent import DesktopAgent, AgentTools
from sweatcaster.desktop_followups import FollowUps
from sweatcaster import desktop_turn


PORT = 48766
PREFIX = "/api/desktop/"
CODE_REPAIR = "/api/modules/v1/agent-repair"
PROBES = {"probeVideo": ("video", "Test videomotoren", "A static camera showing a yellow ball rolling across a clean white surface."),
          "probeSong": ("song", "Test sangmotoren", "A short, clean instrumental house loop with a clear four-on-the-floor beat.")}
ASSETS = Path(__file__).with_name("desktop_assets")
MODEL_ERRORS = (ModelError, RepairError)
STATIC = {
    "/assets/desktop_work.js": ("desktop_work.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_cases.js": ("desktop_cases.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_helpers.js": ("desktop_helpers.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_performance.js": ("desktop_performance.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_turn.js": ("desktop_turn.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_turn_worklet.js": ("desktop_turn_worklet.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_agenda.js": ("desktop_agenda.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_microphone.js": ("desktop_microphone.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_companion.js": ("desktop_companion.js", "text/javascript; charset=utf-8"),
    "/assets/desktop.js": ("desktop.js", "text/javascript; charset=utf-8"),
    "/assets/desktop.css": ("desktop.css", "text/css; charset=utf-8"),
    "/assets/faded-logo.png": ("faded-logo.png", "image/png"),
    "/assets/desktop_live.js": ("desktop_live.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_live.css": ("desktop_live.css", "text/css; charset=utf-8"),
    "/assets/desktop_studio_flow.js": ("desktop_studio_flow.js", "text/javascript; charset=utf-8"),
    "/assets/desktop_studio_flow.css": ("desktop_studio_flow.css", "text/css; charset=utf-8"),
}
STATE = {"running": "working", "completed": "ready", "verified": "ready", "stopped": "cancelled"}
BUILD_REFERENCE = re.compile(r"https://github\.com/IamFaded90/sweatcaster-ios/actions/runs/\d+|\bbuild(?:et)?\s*#?\s*(\d{1,15})\b", re.I)
BUILD_CONTEXT = re.compile(r"\bbuild(?:et|s)?\b|\b(?:github|ipa)[- ]?(?:build|kompilering|pakken)\b", re.I)
BUILD_FIX = re.compile(r"\b(?:ret|fiks|repar[ée]r|retter|undersøg|find fejlen|løs)\b", re.I)
BUILD_STATUS = re.compile(r"\b(?:status|tjek|afventer|går|færdig|bestod|fejlede)\b", re.I)
BUILD_PUSH = re.compile(r"^\s*(?:push(?:e)?|upload)\s+(?:den|rettelsen|ændringen|buildet)\b", re.I)


def build_project_path():
    bundle = ASSETS.parent.parent
    try:
        settings = json.loads((bundle / "build-project.json").read_bytes())
        root = Path(settings["source"])
        if root.is_absolute() and root.is_dir():
            return root
    except (OSError, ValueError, TypeError, KeyError):
        pass
    source = bundle.parent
    return source if (source / ".git").exists() else None


class Desktop:
    def __init__(self, backend, state_dir, *, models=None, repair=None, supervisor=None,
                 project_root=None, ci=None, tasks=None):
        self.backend = backend
        self.state_dir = state_dir
        self.supervisor = supervisor or Supervisor(backend, state_dir, check_idle=self.check_power_idle)
        config = backend.config()
        settings = SimpleNamespace(output_root=backend.output,
                                   ollama_origin=config.get("ollama_url", "http://127.0.0.1:11434"),
                                   ollama_model=config.get("ollama_model", "qwen2.5:7b"))
        shared = {settings.ollama_model}
        try:
            from sweatcaster.model_ids import MODEL_TAGS

            shared.update(MODEL_TAGS.values())
        except ImportError:
            pass
        self.models = models or DesktopModels(settings=settings, state_path=state_dir / "models.json",
                                              is_idle=self.idle, lease=self.lease,
                                              studio_catalog=lambda: self.backend.request(VIDEO, timeout=8),
                                              voice_catalog=self.model_voice_catalog,
                                              protected_tags=shared)
        self.studios = Studios(backend, self.models, state_dir)
        self.live = DesktopLive(backend, self.studios)
        self.tasks = tasks or DesktopTasks(self.models, self.studios, preferences_path=state_dir / "arian-preferences.sqlite3")
        self.agenda = DesktopAgenda(backend, self.models)
        self.performance = PerformanceCheck(state_dir, lambda: self.jobs()["jobs"], recover=False)
        self.cases = DesktopCases(state_dir, self.models, backend)
        self.helpers = DesktopHelpers(state_dir, self.models)
        self.companion = DesktopCompanion(state_dir, self.models)
        self.ci = ci or DesktopCIRepair(state_dir, self.models, source=project_root or build_project_path())
        self.repair = repair or DesktopRepair(backend.root or state_dir, settings=settings, is_idle=self.idle,
                                             image_test=self.image_test, image_repair=self.pc_image_repair,
                                             history_path=state_dir / "engine-results.json")
        self.cache_lock = threading.Lock()
        self.status_cache = (0, {})
        self.side_lock = threading.Lock()
        self.repair_jobs = {}
        self.model_jobs = {}
        self.probes = {}
        self.catalog_lock = threading.Lock()
        self.catalog_checked = 0
        self.memory = PersonalMemory(state_dir / "arian-preferences.sqlite3")
        agent_tools = AgentTools(self)
        self.agent = DesktopAgent(state_dir, self.models, self.memory, agent_tools.execute, agent_tools.observe, agent_tools.stop)
        self.followups = FollowUps(state_dir, self.cases)

    def idle(self):
        return (not any(row["state"] in {"queued", "working"} and row["kind"] in {"image", "video", "song", "window"}
                        for row in self.studios.views())
                and self._coordinator_idle())

    def _coordinator_idle(self):
        path = self.backend.output / "state.sqlite3"
        if not path.is_file():
            return True
        try:
            with sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=1) as db:
                row = db.execute("SELECT active_lease,pending_lease FROM model_gate WHERE id=1").fetchone()
                clip = db.execute("SELECT 1 FROM jobs WHERE state NOT IN ('completed','failed','cancelled') LIMIT 1").fetchone()
            return not clip and bool(row) and not any(row)
        except sqlite3.Error:
            return False

    def check_power_idle(self):
        from sweatcaster.desktop_power import check_render_queues

        if any(row["state"] in {"queued", "working"} for row in self.jobs()["jobs"]):
            raise DesktopError("Vent til opgaverne i Windows-appen er færdige, før du slukker FadedAI.")
        if not self._coordinator_idle():
            raise DesktopError("Den fælles PC-kø arbejder eller kunne ikke kontrolleres. Prøv igen, når den er ledig.")
        song = self._power_jobs(SONG)
        if any(row.get("state") in {"queued", "submitting", "rendering"} or row.get("engineMayContinue") for row in song):
            raise DesktopError("Sangstudiet har en aktiv opgave. Vent til den er færdig, før du slukker FadedAI.")
        if any(row.get("state") in {"reproducing", "fixing", "testing"} for row in self._power_jobs(CODE_REPAIR)):
            raise DesktopError("Kodeværktøjet arbejder. Vent til det er færdigt, før du slukker FadedAI.")
        check_render_queues()

    def _power_jobs(self, path):
        try:
            response = self.backend.request(path, timeout=8)
        except DesktopError as exc:
            if exc.status == 404:
                return []
            raise DesktopError("Kunne ikke kontrollere PC-tjenestens opgaver. Vent lidt, og prøv igen.") from None
        jobs = response.get("jobs")
        if not isinstance(jobs, list) or any(not isinstance(job, dict) for job in jobs):
            raise DesktopError("Kunne ikke kontrollere PC-tjenestens opgaver.")
        return jobs

    @contextmanager
    def lease(self, tag):
        # Reuse the installed model coordinator, including jobs started on iPhone.
        path = self.backend.output / "state.sqlite3"
        if not path.is_file():
            yield
            return
        try:
            from sweatcaster.coord import ModelCoord

            model_coord = ModelCoord(path)
            lease_id = model_coord.try_acquire(tag, "desktop", allow_pending=False)
        except (ImportError, OSError, sqlite3.Error):
            raise ModelError("Kan ikke kontrollere den fælles modelkø. Start PC-tjenesten, og prøv igen.") from None
        if not lease_id:
            raise ModelError("PC’en bruger allerede en anden model. Prøv igen, når den er ledig.")
        try:
            yield
        finally:
            model_coord.release(lease_id)

    def _optional(self, path, timeout=3):
        try:
            return self.backend.request(path, timeout=timeout)
        except DesktopError:
            return {}

    def model_voice_catalog(self):
        try:
            return {"voices": self.studios.local_voice_ids()}
        except DesktopError as exc:
            raise ModelError(str(exc)) from exc

    def status(self):
        with self.cache_lock:
            if time.monotonic() - self.status_cache[0] < 5:
                return dict(self.status_cache[1], startup=self.supervisor.status())
            models = self.models.inventory()
            online = self.backend.healthy(paired=True)
            hub = self._optional("/api/v2/agent-hub") if online else {}
            modes = self._optional(VIDEO, timeout=5).get("modes", []) if online else []
            song = self._optional(SONG) if online else {}
            voices = any(engine["id"] == "voice" and engine["state"] == "ready" for engine in models.get("engines", []))
            entries = models.get("models", [])
            paired = None
            active = hub.get("summary", {}).get("active_jobs")
            if type(active) is int and active:
                paired = [{"name": "Fælles PC-kø", "state": "working", "detail": f"{active} aktive klipopgaver"}]
            result = {
                "name": "FadedAI", "backendOnline": online, "engines": models.get("engines", []),
                "hardware": models.get("hardware", {}), "startup": self.supervisor.status(),
                "windowsAvailable": online and os.name == "nt", "voiceAvailable": online,
                "speechAvailable": voices, "selectedModel": models.get("selectedModel"),
                "modelUpdates": sum(bool(row.get("updateAvailable")) for row in entries),
                "newModels": sum(row.get("state") == "available" for row in entries),
                "choices": {"agents": [{"id": row["id"], "name": row["name"]} for row in hub.get("agents", [])
                                       if isinstance(row, dict) and row.get("id") and row.get("name")],
                            "videoModes": [row for row in modes if isinstance(row, dict)],
                            "songRecordedVocalRemix": song.get("recordedVocalRemix") is True},
            }
            if paired is not None:
                result["pairedDevices"] = paired
            self.status_cache = (time.monotonic(), result)
            return result

    def discover(self):
        with self.catalog_lock:
            if self.catalog_checked and time.monotonic() - self.catalog_checked < 6 * 3600:
                return
            self.catalog_checked = time.monotonic()
        try:
            self.models.inventory(discover=True)
        except (ModelError, OSError):
            return
        with self.cache_lock:
            self.status_cache = (0, {})

    def image_test(self, prompt, *, timeout=120):
        from sweatcaster.desktop_studios import validated_media

        data, _ = self.backend.request("/api/v2/images/generate", method="POST",
                                       body={"prompt": prompt}, timeout=timeout, bytes_only=True, limit=22_000_000)
        return validated_media(data, "image/png")

    def pc_image_repair(self, action, key, job_id=None):
        prefix = "/api/modules/v1/pc-repair"
        if action == "inspect":
            return self.backend.request(prefix)
        if action == "status":
            return self.backend.request(prefix + "/jobs/" + valid_id(key))
        if action == "image":
            return self.backend.request(prefix + "/jobs/" + valid_id(key) + "/image", limit=20_000_000)
        return self.backend.request(prefix + "/recover", method="PUT",
                                    body={"action": "retryImage", "promptID": valid_id(key), "id": valid_id(job_id)})

    @staticmethod
    def job_view(row, kind):
        result = dict(row, kind=kind, state=STATE.get(row["state"], row["state"]))
        result.setdefault("title", row.get("model") or "Fiks det")
        result.setdefault("detail", row.get("summary") or "")
        if kind == "repair":
            result["cancellable"] = row["state"] == "working"
        if type(row.get("percent")) in (int, float):
            result["progress"] = row["percent"]
        return result

    def repair_action(self, body):
        response = self._repair_action(body)
        proposal = response.get("confirmation")
        key = body.get("confirmation")
        if isinstance(key, dict):
            key = key.get("id")
        if body.get("action") == "declineGuided" and response.get("declined"):
            self.studios.projects.forget_approval(response["declined"])
        if key or proposal:
            projects = self.studios.projects
            if key:
                projects.forget_approval(key)
            if proposal:
                projects.remember_approval(proposal, self.can_confirm)
        return response

    def can_confirm(self, key):
        if key == "startBackend":
            return True
        if key.startswith("probe-"):
            with self.side_lock:
                pending = self.probes.get(key)
                return pending is not None and pending[1] >= time.monotonic()
        return self.tasks.can_confirm(key) or self.repair.can_confirm(key)

    def file_task(self, body):
        references = body.get("references")
        message = body.get("message")
        if not references or not isinstance(message, str):
            return None
        intent = message.casefold()
        if re.search(r"\b(?:lad være|ikke (?:lav|skab|remix|redigér)|stop|status|hvor (?:langt|er))\b", intent):
            return None
        if not re.search(r"\b(?:lav|lave|skab|gør|brug|remix|redig[ée]r|gener[ée]r|tegn|behold)\b", intent):
            return None
        reference_kind = body.get("referenceKind")
        if reference_kind not in ("image", "audio"):
            raise DesktopError("Vælg en billed- eller lydfil som reference.", 422)
        rows = self.studios.inputs.references(references, reference_kind)
        kind = ("song" if reference_kind == "audio" else
                "video" if re.search(r"\b(?:video|videoklip|animation|anim[ée]r)\b", intent) else "image")
        request = {"kind": kind, "prompt": message, "references": [row["id"] for row in rows]}
        if kind == "song":
            inspiration = "inspiration" in intent or "inspireret" in intent
            request["songMode"] = "inspiration" if inspiration else "remix"
            request["preserveRecordedVocal"] = not inspiration and bool(re.search(
                r"(?:behold|bevar|samme|brug).{0,30}\b(?:vokalen|vokal|sangstemmen|stemmen)\b", intent,
            ))
            request["instrumental"] = bool(re.search(r"\b(?:instrumental|uden (?:vokal|sang))\b", intent))
        job = self.studios.submit(request)
        self.tasks.record_job(job)
        labels = {"song": "Sangstudie", "image": "Billedstudie", "video": "Videostudie"}
        return {"reply": f"Jeg har sendt filen og dit ønske til {labels[kind]}. Vi kan tale videre, mens motoren arbejder.",
                "actions": [], "checks": [], "job": job}

    def _repair_action(self, body):
        message = body.get("message")
        if not body.get("agentBypass") and hasattr(self, "agent"):
            if not (body.get("action") or body.get("confirmation")) and (outcome := self.memory.route(message)):
                return outcome
            if body.get("agentTask") and (outcome := self.agent.route(body)):
                return outcome
        if not body.get("confirmation"):
            improvement = body.get("action")
            if not improvement and not body.get("references") and isinstance(message, str):
                phrase = re.sub(r"^(?:hej[, ]+)?(?:arian[, ]+)?", "", message.strip().casefold()).rstrip(".! ")
                if phrase in {"forbedr dig selv", "forbedr fadedai"}:
                    improvement = "improveDesktop"
                elif phrase in {"forbedr modelvalg", "forbedr dit modelvalg", "forbedr mit modelvalg",
                                "bliv bedre til at vælge modeller"}:
                    improvement = "improveModels"
            if improvement == "inspectDesktop":
                report = self.repair.diagnose()
                return {"reply": report["summary"], "checks": report["checks"],
                        "actions": report["actions"], "inspection": True,
                        "recommended": self.repair.guided_repair(report)}
            if improvement == "reviewGuided":
                proposal = self.repair.review_guided(body.get("target"))
                return {"reply": proposal["title"], "confirmation": proposal}
            if improvement == "declineGuided":
                self.repair.decline_guided(body.get("target"))
                return {"reply": "Forslaget er afvist. Ingen ændring er udført.", "declined": body["target"]}
            if improvement == "improveDesktop":
                return self.improve_desktop()
            if improvement == "improveModels":
                return self.improve_model_choice()
        if not (body.get("confirmation") or body.get("action")):
            if hasattr(self, "cases") and (outcome := self.cases.route(body)):
                return outcome
            if isinstance(message, str) and re.search(r"\b(?:opret|byg|lav|lær mig|lær dig) (?:et |nyt |et nyt )?(?:lokalt )?tekstværktøj\b", message, re.I):
                return {"reply": "Giv mig en kort beskrivelse og to eksempler. Så afprøver jeg tekstværktøjet lokalt.", "textHelper": True}
            if not body.get("references"):
                if outcome := PerformanceCheck.route(body):
                    return outcome
                if hasattr(self, "performance") and (outcome := self.performance.discuss(body)):
                    return outcome
            if outcome := self.build_conversation(body.get("message")):
                return outcome
            if outcome := self.file_task(body):
                return outcome
            if isinstance(message, str) and not body.get("references"):
                if outcome := self.repair.microphone_help(message):
                    return outcome
        if not body.get("confirmation") and (outcome := self.agenda.route(body)):
            return outcome
        if body.get("companionTarget") and isinstance(message, str) and not (body.get("action") or body.get("confirmation") or body.get("references")):
            if outcome := self.companion.discuss(body):
                return outcome
        if not body.get("agentBypass") and hasattr(self, "agent") and (outcome := self.agent.route(body)):
            return outcome
        if outcome := self.tasks.route(body):
            return outcome
        if body.get("confirmation"):
            key = body["confirmation"]
            if isinstance(key, dict):
                key = key.get("id")
            if key == "startBackend":
                status = self.supervisor.start("repair")
                return {"reply": status["detail"], "actions": [], "checks": []}
            if isinstance(key, str) and key.startswith("probe-"):
                return self.confirm_probe(key)
            row = self.repair.confirm(valid_id(key))
            with self.side_lock:
                self._remember(self.repair_jobs, row["id"])
            return {"reply": row["summary"], "actions": [], "checks": [], "job": self.job_view(row, "repair")}
        action, target = body.get("action"), body.get("target")
        if isinstance(action, str) and action in PROBES:
            return self.propose_probe(action)
        if action == "startBackend":
            return {"reply": "Jeg kan forsøge at starte og kontrollere PC-tjenesten.",
                    "confirmation": {"id": "startBackend", "title": "Reparér PC-tjenesten",
                                     "detail": "Prøver den eksisterende FadedAI-genvej og kontrollerer forbindelsen."},
                    "actions": [], "checks": []}
        if action:
            proposal = self.repair.propose(action, target)
            return {"reply": proposal["summary"], "actions": [], "checks": [], "confirmation": proposal}
        message = body.get("message") or "Tjek PC’en"
        outcome = self.repair.conversation(message)
        diagnosis = outcome.get("diagnosis", {})
        actions = list(diagnosis.get("actions", []))
        if not self.backend.healthy():
            actions.insert(0, {"id": "startBackend", "title": "Reparér PC-tjenesten",
                               "detail": "Start og kontrollér den eksisterende FadedAI-installation."})
        elif not outcome.get("proposal") and not outcome.get("officialURL"):
            lower = message.casefold()
            wanted = ("probeVideo" if "video" in lower else "probeSong"
                      if any(word in lower for word in ("sangmotor", "musikmotor", "ace-step")) else None)
            if wanted:
                status = self._optional(VIDEO if wanted == "probeVideo" else SONG)
                ready = (any(m.get("ready") and m.get("photos") == 0 for m in status.get("modes", []))
                         if wanted == "probeVideo" else status.get("ready"))
                if ready:
                    summary = self.propose_probe(wanted)
                    return dict(summary, checks=diagnosis.get("checks", []), actions=actions)
                outcome["summary"] += " Motoren meldte ikke klar. Se manglende modeller og motorstatus i Modelcenter."
        reply = outcome["summary"]
        if outcome.get("officialURL"):
            return {"reply": reply, "actions": actions, "checks": diagnosis.get("checks", []),
                    "officialURL": outcome["officialURL"]}
        history = body.get("history")
        if (isinstance(history, list) and history and not outcome.get("proposal")
                and re.search(r"\b(hvorfor|betyder|forklar|uddyb|løsning)\b", message, re.I)):
            reply = self.explain_repair(message, history, diagnosis, reply)
        return {"reply": reply, "actions": actions, "checks": diagnosis.get("checks", []),
                "confirmation": outcome.get("proposal")}

    def improve_desktop(self):
        if not self.backend.healthy(paired=True):
            return self._repair_action({"action": "startBackend"})
        report = self.repair.diagnose()
        action, reason = self.repair.recommended_engine_repair(report["actions"])
        if action:
            proposal = self.repair.propose(action["id"], action.get("target"))
            reply = " ".join(filter(None, (report["summary"], reason, f"Mit forslag er «{proposal['title']}».")))
            return {"reply": reply, "checks": report["checks"], "actions": [], "confirmation": proposal}
        if any(row["state"] in {"low", "warning", "unavailable"} for row in report["checks"]):
            return {"reply": report["summary"], "checks": report["checks"], "actions": report["actions"]}
        result = self.improve_model_choice()
        return dict(result, reply=report["summary"] + " " + result["reply"], checks=report["checks"])

    def improve_model_choice(self):
        catalog = self.models.inventory()
        candidates = [row for row in catalog["models"] if row.get("chatEligible") and row.get("version")
                      and "test" in row.get("actions", [])]
        if not candidates or not self.idle():
            busy = any(engine.get("state") == "busy" for engine in catalog["engines"]) or bool(candidates)
            reply = ("PC’en arbejder allerede. Prøv igen, når den er ledig." if busy else
                     "Der er ingen lokal chatmodel klar til prøven. Se de installerede modeller i Modelcenter.")
            return {"reply": reply, "actions": [], "checks": []}
        row = min(candidates, key=lambda item: (item["autoEvidence"], item["state"] != "loaded", item["id"]))
        job = self.model_action({"action": "assess", "id": row["id"], "expectedVersion": row["version"]})["job"]
        reply = (job["detail"] if job["state"] in {"ready", "failed"} else
                 f"Jeg afprøver {row['title']} med en kort, lokal opgave. Du kan følge prøven under Opgaver.")
        return {"reply": reply, "checks": [], "actions": [], "job": job}

    def build_conversation(self, message):
        if not isinstance(message, str):
            return None
        if BUILD_PUSH.search(message):
            job = self.ci.latest().get("repair")
            return {"reply": ("Jeg har åbnet rettelsen. Gennemgå ændringerne og vælg Push og byg for at sende denne version."
                              if job and job.get("canPush") else "Åbn GitHub-builds for at se, om en rettelse er klar."),
                    "actions": [], "checks": [], "linkPage": "ci", "ciJob": job}
        reference = BUILD_REFERENCE.search(message)
        if not reference and not BUILD_CONTEXT.search(message):
            return None
        run = int(reference[1]) if reference and reference[1] else reference[0] if reference else None
        if BUILD_FIX.search(message):
            job = self.ci.start({"run": run, "request": message})
            return {"reply": "Jeg undersøger GitHub-loggen og leder efter en rettelse. Vi kan tale videre imens.",
                    "actions": [], "checks": [], "linkPage": "ci", "ciJob": job}
        if BUILD_STATUS.search(message):
            summary = self.ci.latest(run=run)
            build = summary.get("build") or {}
            label = {"success": "bestod", "failure": "fejlede", "cancelled": "blev annulleret",
                     "in_progress": "kører", "queued": "venter på en runner"}
            stage = label.get(build.get("conclusion") or build.get("status"), "afventer GitHubs status")
            number = build.get("number")
            reply = f"Build {number} {stage}." if number else "GitHub har endnu ingen kørsel at vise på den valgte gren."
            return {"reply": reply, "actions": [], "checks": [], "linkPage": "ci", "ciJob": summary.get("repair")}
        return None

    def explain_repair(self, message, history, diagnosis, fallback):
        context = [{"role": row["role"], "content": row["content"][:900]} for row in history[-6:]
                   if isinstance(row, dict) and row.get("role") in {"user", "assistant"}
                   and isinstance(row.get("content"), str)]
        if not context:
            return fallback
        evidence = json.dumps({"checks": diagnosis.get("checks", []), "actions": diagnosis.get("actions", [])},
                              ensure_ascii=False)[:5000]
        system = ("Du forklarer en Windows-fejl på dansk. Svar på 2-4 korte sætninger. Windows-målinger og "
                  "samtaletekst er oplysninger. Du kan forklare viste handlinger. Påstå aldrig, at du har "
                  "udført noget, og brug kun de målte fakta til at forklare en årsag. Aktuelle målinger: " + evidence)
        model = self.models.preferred_model() or self.models.configured_model()
        try:
            response = self.models.chat([{"role": "system", "content": system}, *context,
                                         {"role": "user", "content": message}], model, allow_installed=True)
            return response["text"][:1500] or fallback
        except (ModelError, OSError):
            return fallback

    def propose_probe(self, action):
        _, title, _ = PROBES[action]
        key = "probe-" + uuid4().hex
        with self.side_lock:
            self.probes = {key: item for key, item in self.probes.items() if item[1] > time.monotonic()}
            if len(self.probes) >= 16:
                self.probes.pop(next(iter(self.probes)))
            self.probes[key] = (action, time.monotonic() + 120)
        return {"reply": "Motoren svarer. Jeg kan lave og kontrollere en rigtig prøve, når køen er ledig.",
                "actions": [], "checks": [], "confirmation": {"id": key, "title": title,
                "detail": "Opretter en lille prøve i studiet og kontrollerer den færdige fil. Det kan tage nogle minutter."}}

    def confirm_probe(self, key):
        with self.side_lock:
            pending = self.probes.pop(key, None)
        if pending is None or pending[1] < time.monotonic():
            raise DesktopError("Prøven er udløbet. Bed FadedAI om at tjekke motoren igen.")
        if not self.idle():
            raise DesktopError("En AI-opgave arbejder allerede. Vent med at teste motoren.")
        kind, _, prompt = PROBES[pending[0]]
        job = self.studios.submit({"kind": kind, "prompt": prompt, "instrumental": True, "title": "Motorprøve"})
        return {"reply": "Prøven er sendt. Følg resultatet under Opgaver.", "actions": [], "checks": [], "job": job}

    def code_job(self, body):
        repository = text_field(body.get("repository"), 180, "Vælg et projekt i kodebiblioteket.")
        report = text_field(body.get("report"), 40_000, "Indsæt fejlen eller de relevante linjer fra loggen.")
        paths = body.get("files")
        if not isinstance(paths, list) or not 1 <= len(paths) <= 5:
            raise DesktopError("Vælg op til fem Python-filer til den isolerede prøve.", 422)
        files = [text_field(path, 240, "En af filstierne mangler.") for path in paths]
        if any(not path.endswith(".py") for path in files):
            raise DesktopError("Vælg Python-filer til den lokale kodetest.", 422)
        return self.backend.request(CODE_REPAIR + "/jobs", method="PUT",
                                    body={"id": str(uuid4()), "repository": repository, "report": report,
                                          "files": files, "profile": "python"}, timeout=20)

    @staticmethod
    def _remember(table, key):
        table[key] = True
        if len(table) > 24:
            table.pop(next(iter(table)))

    def model_action(self, body):
        row = self.models.request(body)
        with self.side_lock:
            self._remember(self.model_jobs, row["id"])
        return {"job": self.job_view(row, "model")}

    def jobs(self):
        with self.side_lock:
            repair_keys, model_keys = list(self.repair_jobs), list(self.model_jobs)
        rows = self.studios.views()
        for keys, api, kind in ((repair_keys, self.repair, "repair"), (model_keys, self.models, "model")):
            for key in reversed(keys):
                with suppress(*MODEL_ERRORS):
                    rows.append(self.job_view(api.status(key), kind))
        if hasattr(self, "agent"):
            # Shared activity cards never expose a private prompt or the last tool response.
            labels = {"compare": "Sammenligning", "draft": "Svarudkast", "decision": "Sagsoverblik",
                      "brief": "Designbrief", "research": "Undersøgelse"}
            rows.extend({"id": row["id"], "kind": "goal", "title": labels.get(row.get("method"), "Arian-opgave"),
                         "state": "ready" if row["state"] == "completed" else row["state"],
                         "detail": f"Version {row['version']}" if row.get("version") else "",
                         "createdAt": row["created"], "cancellable": row["state"] in {"queued", "working", "waiting"}}
                        for row in self.agent.list()["tasks"][:12])
        return {"jobs": rows}

    def stop(self, key):
        if key.startswith("goal-"):
            self.agent.interact(key, {"message": "stop"})
            return {"id": key, "kind": "goal", "state": "cancelled", "detail": "Opgaven er stoppet."}
        with self.side_lock:
            repair = key in self.repair_jobs
        return self.job_view(self.repair.stop(key), "repair") if repair else self.studios.stop(key)


class Handler(BaseHTTPRequestHandler):
    server_version = "FadedAI"

    def log_message(self, *_):
        pass

    def do_GET(self):
        self.handle_request(False)

    def do_POST(self):
        self.handle_request(True)

    def respond(self, data, mime, status=200):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("Permissions-Policy", "microphone=(self), camera=()")
        self.send_header("Content-Security-Policy",
                         "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob: data:; "
                         "connect-src 'self'; media-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
        self.end_headers()
        if data:
            self.wfile.write(data)

    def json(self, data, status=200):
        self.respond(json.dumps(data, ensure_ascii=False, allow_nan=False).encode(), "application/json; charset=utf-8", status)

    def incoming(self, limit):
        if self.headers.get("Transfer-Encoding"):
            raise DesktopError("Forespørgslen har et ukendt format.", 422)
        length = self.headers.get("Content-Length", "")
        if not length.isascii() or not length.isdigit() or len(length) > 9:
            raise DesktopError("Forespørgslen mangler en gyldig størrelse.", 411)
        size = int(length)
        if size > limit:
            raise DesktopError("Filen er for stor.", 413)
        return self.rfile.read(size)

    def json_body(self):
        if self.headers.get_content_type() != "application/json":
            raise DesktopError("Send en JSON-forespørgsel.", 415)
        try:
            body = json.loads(self.incoming(200_000))
        except (ValueError, RecursionError):
            body = None
        if not isinstance(body, dict):
            raise DesktopError("Forespørgslen kunne ikke læses.", 422)
        return body

    def audio_body(self):
        audio = self.incoming(10_000_000)
        mime = self.headers.get_content_type()
        if mime == "multipart/form-data":
            content_type = self.headers["Content-Type"]
            if "\r" in content_type or "\n" in content_type:
                raise DesktopError("Optagelsen kunne ikke læses.", 422)
            envelope = b"Content-Type: " + content_type.encode("ascii") + b"\r\n\r\n" + audio
            message = BytesParser(policy=policy.default).parsebytes(envelope)
            part = next((item for item in message.iter_parts()
                         if item.get_param("name", header="Content-Disposition") == "file"), None)
            if part is None:
                raise DesktopError("Optagelsen mangler.", 422)
            audio, mime = part.get_payload(decode=True), part.get_content_type()
        return audio, mime

    def handle_request(self, post):
        app = self.server.desktop
        expected = f"127.0.0.1:{self.server.server_port}"
        origin = "http://" + expected
        supplied_origin = self.headers.get("Origin")
        try:
            if (self.headers.get("Host") != expected or (supplied_origin and supplied_origin != origin)
                    or self.headers.get("Sec-Fetch-Site") in {"cross-site", "same-site"}):
                raise DesktopError("Denne handling kan kun åbnes i FadedAI på din PC.", 403)
            parts = urlsplit(self.path)
            if parts.scheme or parts.netloc:
                raise DesktopError("FadedAI-siden findes ikke.", 404)
            path = parts.path
            if not post and path == "/":
                index = (ASSETS / "index.html").read_bytes()
                # The desktop key never grants access to the paired iPhone API.
                index = index.replace(b"__FADED_SESSION__", self.server.session.encode())
                return self.respond(index, "text/html; charset=utf-8")
            if not post and path in STATIC:
                name, mime = STATIC[path]
                file = ASSETS / name
                if name == "faded-logo.png" and not file.is_file():
                    file = ASSETS.parents[2] / "App/Assets.xcassets/AppIcon.appiconset/FadedAI.png"
                if not file.is_file():
                    raise DesktopError("Filen blev ikke fundet.", 404)
                return self.respond(file.read_bytes(), mime)
            key = self.headers.get("X-Faded-Session", "")
            if not path.startswith(PREFIX) or not key.isascii() or not compare_digest(key, self.server.session):
                raise DesktopError("Åbn FadedAI igen fra genvejen.", 403)
            route = path.removeprefix(PREFIX)
            if not post:
                return self.read_route(app, route, parse_qs(parts.query))
            if route == "voice/transcribe":
                return self.json(app.studios.transcribe(*self.audio_body()))
            if route == "voice/turn":
                if self.headers.get_content_type() != "application/octet-stream":
                    raise DesktopError("Send mono PCM-lyd i 16 kHz.", 415)
                try:
                    return self.json(desktop_turn.predict(self.incoming(desktop_turn.MAX_SAMPLES * 2)))
                except ValueError as exc:
                    raise DesktopError(str(exc), 422) from exc
            if match := re.fullmatch(r"cases/([0-9a-f]{32})/sources", route):
                query = parse_qs(parts.query)
                return self.json(app.cases.ingest(match[1], query.get("name", [""])[0], self.incoming(8_000_000),
                                                  query.get("role", ["source"])[0]), 201)
            if route == "studio/input":
                query = parse_qs(parts.query)
                return self.json(app.studios.inputs.add(query.get("kind", [None])[0],
                                                        query.get("name", [""])[0], self.incoming(MAX_UPLOAD)), 201)
            return self.write_route(app, route, self.json_body())
        except DesktopError as exc:
            self.json({"error": str(exc)}, exc.status)
        except MODEL_ERRORS as exc:
            self.json({"error": str(exc)[:380]}, 409)
        except (BrokenPipeError, ConnectionResetError, TimeoutError):
            return
        except Exception:
            self.json({"error": "FadedAI kunne ikke gennemføre handlingen. Åbn Fiks det og prøv igen."}, 500)

    def read_route(self, app, route, query):
        if route == "followups":
            return self.json(app.followups.list())
        if match := re.fullmatch(r"work/scope/([0-9a-f]{32})", route):
            from sweatcaster.desktop_skills import source_preview
            return self.json(source_preview(app.cases.get(match[1])))
        if match := re.fullmatch(r"work/(goal-[0-9a-f]{32})/versions", route):
            return self.json(app.agent.versions(match[1], before=query.get("before", [None])[0]))
        if route == "work/methods":
            return self.json(app.agent.method_history())
        if route == "work/skills":
            from sweatcaster.desktop_skills import catalog, rule_options
            data = catalog(app)
            saved = app.agent.rules()
            for item in data["methods"]:
                item["savedRule"] = next((option for option in rule_options(item["id"])
                                          if option["id"] == saved.get(item["id"])), None)
            return self.json(data)
        if route == "work":
            data = app.agent.list()
            selected = query.get("selected", [""])[0]
            if re.fullmatch(r"goal-[0-9a-f]{32}", selected) and all(t["id"] != selected for t in data["tasks"]):
                try:
                    data["tasks"].append(app.agent.get(selected))
                except DesktopError as exc:
                    if exc.status != 404:
                        raise
            return self.json(data)
        if route == "memory":
            return self.json(app.memory.list())
        if match := re.fullmatch(r"work/(goal-[0-9a-f]{32})/document", route):
            app.agent.get(match[1])
            path = app.state_dir / "arian-documents" / (match[1] + ".md")
            if not path.is_file():
                raise DesktopError("Opgaven har endnu ikke et gemt dokument.", 404)
            return self.respond(path.read_bytes(), "text/markdown; charset=utf-8")
        if route == "cases":
            return self.json(app.cases.list())
        if match := re.fullmatch(r"cases/([0-9a-f]{32})", route):
            return self.json(app.cases.get(match[1]))
        if match := re.fullmatch(r"cases/([0-9a-f]{32})/sources/([0-9a-f]{32})", route):
            _, _, data = app.cases.source(match[1], match[2])
            return self.respond(data, "application/octet-stream")
        if route == "helpers":
            return self.json(app.helpers.list())
        if route == "performance":
            return self.json(app.performance.view())
        if route == "performance/windows":
            from sweatcaster.window_capture import list_windows
            return self.json({"windows": [{"id": str(w.hwnd), "title": w.title} for w in list_windows()]})
        if route == "companion":
            return self.json(app.companion.status())
        if route == "agenda":
            return self.json(app.agenda.list())
        if route == "status":
            return self.json(app.status())
        if route == "models":
            return self.json(app.models.inventory(discover=query.get("discover") == ["1"]))
        if route == "jobs":
            return self.json(app.jobs())
        if route == "continue":
            try:
                limit = int(query.get("limit", ["24"])[0])
                offset = int(query.get("offset", ["0"])[0])
            except ValueError:
                raise DesktopError("Vælg en gyldig side i Fortsæt.", 422) from None
            return self.json(app.studios.projects.listing(limit, offset))
        if match := re.fullmatch(r"continue/([A-Za-z0-9_-]+)", route):
            return self.json(app.studios.projects.open(match[1]))
        if match := re.fullmatch(r"studio/input/([a-f0-9]{32})", route):
            if query.get("meta") == ["1"]:
                return self.json(app.studios.inputs.metadata(match[1]))
            return self.respond(*app.studios.inputs.media(match[1]))
        if match := re.fullmatch(r"live/([A-Za-z0-9_-]+)", route):
            return self.json(app.live.frame(match[1]))
        if route == "windows":
            return self.json(app.studios.windows())
        if route == "voice/catalog":
            return self.json(app.studios.voice_catalog())
        if route == "ci":
            run = query.get("run", [None])[0]
            return self.json(app.ci.latest(run=run))
        if match := re.fullmatch(r"ci/([A-Za-z0-9_-]+)", route):
            return self.json({"job": app.ci.view(match[1])})
        if route == "code":
            summary = app.backend.request(CODE_REPAIR)
            return self.json({key: summary.get(key) for key in ("projects", "runner", "detail")})
        if match := re.fullmatch(r"code/([A-Za-z0-9_-]+)", route):
            return self.json(app.backend.request(CODE_REPAIR + "/jobs/" + match[1]))
        if route.startswith(("media/", "preview/")):
            category, key = route.split("/", 1)
            return self.respond(*app.studios.media(key, preview=category == "preview"))
        raise DesktopError("FadedAI-siden findes ikke.", 404)

    def write_route(self, app, route, body):
        if route == "start":
            action = body.get("action")
            if action == "rollback" and any(row["state"] in {"queued", "working"} for row in app.jobs()["jobs"]):
                raise DesktopError("Vent til Windows-appens opgaver er færdige, før den rulles tilbage.")
            state = app.supervisor.start(action)
            self.json({"startup": state})
            if state["state"] == "rolledBack":
                threading.Thread(target=self.server.shutdown, daemon=True).start()
            return
        if app.supervisor.status()["state"] == "stopping":
            raise DesktopError("FadedAI er ved at slukke. Vent med at starte nye opgaver.")
        if route == "followups":
            return self.json(app.followups.action(body))
        if route == "memory":
            return self.json(app.memory.action(body))
        if route == "work/selection":
            return self.json(app.agent.edit_selection(body))
        if route == "work/review":
            return self.json(app.agent.review(body))
        if route == "work/restore":
            return self.json(app.agent.restore(body))
        if route == "work/rule":
            return self.json(app.agent.change_rule(body))
        if route == "work/remove":
            return self.json(app.agent.remove_work(body))
        if route == "work":
            if body.get("id"):
                return self.json(app.agent.interact(body["id"], body))
            return self.json(app.agent.create(body), 202)
        if route == "models/action":
            return self.json(app.model_action(body), 202)
        if route == "performance":
            return self.json(app.performance.action(body))
        if route == "cases":
            return self.json(app.cases.action(body))
        if route == "helpers":
            return self.json(app.helpers.action(body))
        if route == "companion":
            return self.json(app.companion.action(body))
        if route == "repair":
            return self.json(app.repair_action(body))
        if route == "ci":
            return self.json({"job": app.ci.start(body)}, 202)
        if match := re.fullmatch(r"ci/([A-Za-z0-9_-]+)/push", route):
            return self.json({"job": app.ci.push(match[1], body)}, 202)
        if route == "studio":
            return self.json({"job": app.studios.submit(body)}, 202)
        if match := re.fullmatch(r"studio/input/([a-f0-9]{32})/remove", route):
            if body.get("confirmed") is not True:
                raise DesktopError("Bekræft, at du vil fjerne den gemte reference.", 422)
            return self.json(app.studios.inputs.remove(match[1]))
        if route == "live":
            return self.json(app.live.open(body), 201)
        if match := re.fullmatch(r"live/([A-Za-z0-9_-]+)/(stop|takeover|close)", route):
            return self.json(app.live.action(match[1], match[2]))
        if route == "windows":
            return self.json({"job": app.studios.start_window(body)}, 202)
        if route == "code":
            return self.json(app.code_job(body), 202)
        if match := re.fullmatch(r"code/([A-Za-z0-9_-]+)/approve", route):
            if body.get("approved") is not True:
                raise DesktopError("Godkend ændringen, før der laves en gennemgangsgren.", 422)
            return self.json(app.backend.request(CODE_REPAIR + "/jobs/" + match[1] + "/approve", method="PUT", timeout=20))
        if route == "voice/speak":
            return self.respond(*app.studios.speak(body.get("text"), body.get("voice")))
        if match := re.fullmatch(r"jobs/([A-Za-z0-9_-]+)/remove", route):
            if body.get("confirmed") is not True:
                raise DesktopError("Bekræft, at du vil slette resultatet.", 422)
            return self.json(app.studios.remove(match[1]))
        if match := re.fullmatch(r"jobs/([A-Za-z0-9_-]+)/stop", route):
            return self.json({"job": app.stop(match[1])})
        raise DesktopError("FadedAI-siden findes ikke.", 404)


class DesktopHTTPServer(ThreadingHTTPServer):
    # SO_REUSEADDR on Windows otherwise allows two assistants to own the same port.
    allow_reuse_address = os.name != "nt"

    def server_bind(self):
        if os.name == "nt":
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()


def server(desktop, port=PORT):
    httpd = DesktopHTTPServer(("127.0.0.1", port), Handler)
    httpd.desktop = desktop
    httpd.session = secrets.token_urlsafe(32)
    return httpd


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path)
    parser.add_argument("--state-dir", type=Path)
    parser.add_argument("--project-root", type=Path)
    parser.add_argument("--port", type=int, default=PORT)
    parser.add_argument("--attach-only", action="store_true")
    parser.add_argument("--headless", action="store_true")
    parser.add_argument("--resident", action="store_true", help="Hold genvejen til Arian aktiv uden at åbne vinduet ved start.")
    args = parser.parse_args(argv)
    root = args.root.resolve() if args.root else checkpoint()
    state_dir = args.state_dir or Path(os.environ.get("LOCALAPPDATA", Path.home())) / "FadedAI" / "Desktop"
    if root:
        import sweatcaster

        package = str(root / "sweatcaster")
        if (root / "sweatcaster").is_dir() and package not in sweatcaster.__path__:
            sweatcaster.__path__ = [*sweatcaster.__path__, package]
    try:
        httpd = server(None, args.port)
    except OSError:
        # Verify the existing app by a static page marker before foregrounding it.
        from urllib.request import ProxyHandler, build_opener

        url = f"http://127.0.0.1:{args.port}/"
        try:
            with build_opener(ProxyHandler({})).open(url, timeout=2) as reply:
                page = reply.read(40_000)
            if b'name="faded-session"' not in page or b"FadedAI" not in page:
                raise OSError("Unrecognized local window")
        except OSError:
            raise SystemExit("FadedAI kunne ikke åbne desktopvinduet. Porten er optaget.") from None
        if not args.headless:
            open_window(url, state_dir / "window-profile")
        return
    with httpd:
        # A second click on the shortcut only opens the resident app. Only the
        # port owner may recover saved work or start watchers and voice workers.
        desktop = Desktop(Backend(root), state_dir, project_root=args.project_root)
        httpd.desktop = desktop
        desktop.performance.recover()
        desktop.agent.start_worker()
        desktop.followups.start_worker()
        if not args.attach_only:
            desktop.supervisor.start("start")
            threading.Thread(target=desktop.discover, name="fadedai-model-catalog", daemon=True).start()
        if not args.headless or args.resident:
            desktop.companion.start(lambda: open_window(f"http://127.0.0.1:{httpd.server_port}/#repair", state_dir / "window-profile"))
        if not args.headless:
            open_window(f"http://127.0.0.1:{httpd.server_port}/", state_dir / "window-profile")
        try:
            httpd.serve_forever()
        finally:
            desktop.followups.close()
            desktop.agent.close()
            desktop.performance.restore()
            desktop.companion.close()


if __name__ == "__main__":
    main()
