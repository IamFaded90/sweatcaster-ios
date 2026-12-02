"""Talk to a ComfyUI process on this PC. This does not download ComfyUI or start it."""

from __future__ import annotations

import requests
import time

LOCAL = "http://127.0.0.1:8188"
CHECKPOINT = "v1-5-pruned-emaonly.safetensors"


def generation_failure(entry: dict) -> str:
    """Explain known engine failures without exposing prompts, paths or stack traces."""
    messages = entry.get("status", {}).get("messages", [])
    for event in messages if isinstance(messages, list) else []:
        if not isinstance(event, (list, tuple)) or len(event) != 2 or event[0] != "execution_error":
            continue
        details = event[1]
        if not isinstance(details, dict):
            continue
        text = (str(details.get("exception_type", "")) + " " + str(details.get("exception_message", ""))).lower()
        if any(reason in text for reason in ("out of memory", "outofmemory", "cuda_error_out_of_memory", "cudamemoryallocation")):
            return ("PC’ens billedmotor løb tør for GPU-hukommelse. Stop andre AI-opgaver, og prøv igen. "
                    "Hvis fejlen fortsætter, genstart ComfyUI på PC’en. Modellen skal ikke hentes igen.")
    return "Billedgenereringen fejlede på PC'en. Se billedmotorens status under Fejlfinding."


def release_if_idle(client: requests.Session) -> None:
    # Never unload models belonging to another queued/running job, including our
    # own job if the HTTP caller timed out before Comfy finished.
    try:
        response = client.get(LOCAL + "/queue", timeout=(2, 3), allow_redirects=False)
        response.raise_for_status()
        queue = response.json()
        if queue.get("queue_running") != [] or queue.get("queue_pending") != []:
            return
        client.post(LOCAL + "/free", json={"unload_models": True, "free_memory": True},
                    timeout=(2, 3), allow_redirects=False)
    except (requests.RequestException, ValueError, AttributeError):
        pass  # Cleanup cannot hide the rendered image or the original failure.


def submit_prompt(workflow: dict, session: requests.Session | None = None) -> dict:
    if not isinstance(workflow, dict) or not workflow:
        raise ValueError("The workflow must be a JSON object.")
    if len(str(workflow)) > 200_000:
        raise ValueError("That workflow is too large.")
    client = session or requests.Session()
    client.trust_env = False
    try:
        response = client.post(
            LOCAL + "/prompt",
            json={"prompt": workflow},
            timeout=(2, 20),
            allow_redirects=False,
        )
    except requests.RequestException as exc:
        raise ConnectionError("ComfyUI is not running on 127.0.0.1:8188. This call did not start it.") from exc
    if response.status_code != 200:
        raise ConnectionError("ComfyUI refused the workflow. Nothing was invented.")
    try:
        body = response.json()
    except ValueError as exc:
        raise ConnectionError("ComfyUI did not return a prompt id.") from exc
    prompt_id = str(body.get("prompt_id") or "")
    if not prompt_id:
        raise ConnectionError("ComfyUI did not return a prompt id.")
    return {"prompt_id": prompt_id, "host": LOCAL}


def generate_png(prompt: str, session: requests.Session | None = None, *, timeout: float = 180) -> bytes:
    """Generate one image through localhost ComfyUI; expose no arbitrary workflow or file path."""
    if not isinstance(prompt, str) or not 1 <= len(prompt.strip()) <= 1000:
        raise ValueError("Write a short image description (1–1000 characters).")
    client = session or requests.Session()
    client.trust_env = False
    started = False
    try:
        models = client.get(LOCAL + "/object_info/CheckpointLoaderSimple", timeout=(2, 10), allow_redirects=False)
        models.raise_for_status()
        choices = models.json()["CheckpointLoaderSimple"]["input"]["required"]["ckpt_name"][0]
        if CHECKPOINT not in choices:
            raise ConnectionError("PC'en mangler Stable Diffusion 1.5-billedmodellen.")
        workflow = {
            "1": {"class_type": "CheckpointLoaderSimple", "inputs": {"ckpt_name": CHECKPOINT}},
            "2": {"class_type": "CLIPTextEncode", "inputs": {"text": prompt.strip(), "clip": ["1", 1]}},
            "3": {"class_type": "CLIPTextEncode", "inputs": {"text": "", "clip": ["1", 1]}},
            "4": {"class_type": "EmptyLatentImage", "inputs": {"width": 512, "height": 512, "batch_size": 1}},
            "5": {"class_type": "KSampler", "inputs": {"seed": int(time.time_ns() % (2**53)), "steps": 20,
                  "cfg": 7, "sampler_name": "euler", "scheduler": "normal", "denoise": 1,
                  "model": ["1", 0], "positive": ["2", 0], "negative": ["3", 0], "latent_image": ["4", 0]}},
            "6": {"class_type": "VAEDecode", "inputs": {"samples": ["5", 0], "vae": ["1", 2]}},
            "7": {"class_type": "SaveImage", "inputs": {"filename_prefix": "FadedAI", "images": ["6", 0]}},
        }
        submitted = client.post(LOCAL + "/prompt", json={"prompt": workflow},
                                timeout=(2, 20), allow_redirects=False)
        submitted.raise_for_status()
        prompt_id = submitted.json()["prompt_id"]
        started = True
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                history = client.get(LOCAL + "/history/" + prompt_id, timeout=(2, 10), allow_redirects=False)
                history.raise_for_status()
                entry = history.json().get(prompt_id) or {}
                status = entry.get("status", {}).get("status_str")
                if status == "error":
                    raise ConnectionError(generation_failure(entry))
                images = entry.get("outputs", {}).get("7", {}).get("images", [])
                if images:
                    item = images[0]
                    result = client.get(LOCAL + "/view", params={"filename": item["filename"],
                                        "subfolder": item.get("subfolder", ""), "type": item.get("type", "output")},
                                        timeout=(2, 20), allow_redirects=False)
                    result.raise_for_status()
                    media_type = result.headers.get("Content-Type", "").partition(";")[0].strip().lower()
                    if media_type != "image/png" or len(result.content) > 15_000_000 or \
                       not result.content.startswith(b"\x89PNG\r\n\x1a\n"):
                        raise ConnectionError("ComfyUI leverede en billedfil, som ikke kunne læses som PNG.")
                    return result.content
                if status == "success":
                    raise ConnectionError("ComfyUI afsluttede opgaven uden at levere et billede. Prøv igen.")
            except requests.Timeout:
                # The engine can be busy while loading a model or returning the
                # file. Read the same job again without submitting another prompt.
                pass
            time.sleep(1)
    except requests.RequestException as exc:
        raise ConnectionError("ComfyUI kan ikke nås på PC'en.") from exc
    finally:
        if started:
            release_if_idle(client)
        if session is None:
            client.close()
    raise ConnectionError("Billedgenereringen tog for lang tid på PC'en.")
