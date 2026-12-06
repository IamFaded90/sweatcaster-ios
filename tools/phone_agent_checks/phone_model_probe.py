"""Development-only adapter for the existing, hash-pinned phone model.

No install/download or product server. Owns one transient loopback-only process
using the already present validation binaries, and closes it after the probe.
"""
import ctypes as c
import hashlib
import http.client
import json
import os
import socket
import subprocess
import time


class PhoneModelProbe:
    label = "phone-qwen3-4b-instruct2507-q4"
    digest = "3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597"

    def __init__(self, root):
        self.root = root
        self.process = None
        self.log = None
        self.dll_path = None

    def __enter__(self):
        model = self.root / "build/offline-agent-check/Qwen3-4B-Instruct-2507-Q4_K_M.gguf"
        runtime = self.root / "build/local-validation/minicpm-test/runtime"
        if not model.is_file() or not (runtime / "llama-server.exe").is_file():
            raise RuntimeError("Existing phone-model validation artifacts are missing; nothing was downloaded")
        with model.open("rb") as file:
            if hashlib.file_digest(file, "sha256").hexdigest() != self.digest:
                raise RuntimeError("Phone model hash differs from OfflineAgentModels.chat")
        self.dll_path = os.add_dll_directory(str(runtime))
        self.library = c.CDLL(str(runtime / "llama.dll"))

        class Message(c.Structure):
            _fields_ = [("role", c.c_char_p), ("content", c.c_char_p)]

        self.message_type = Message
        self.format = self.library.llama_chat_apply_template
        self.format.argtypes = [c.c_char_p, c.POINTER(Message), c.c_size_t, c.c_bool, c.c_char_p, c.c_int32]
        with socket.socket() as socket_handle:
            socket_handle.bind(("127.0.0.1", 0))
            self.port = socket_handle.getsockname()[1]
        log_path = self.root / ".build/agent-eval-output" / ("phone-model-runtime-" + str(os.getpid()) + ".log")
        self.log = log_path.open("w", encoding="utf-8")
        try:
            self.process = subprocess.Popen([
                str(runtime / "llama-server.exe"), "-m", str(model), "-ngl", "0", "-c", "8192",
                "-b", "256", "-ub", "256", "-t", "4", "-np", "1", "--host", "127.0.0.1",
                "--port", str(self.port), "--no-webui", "--no-warmup"], stdout=self.log, stderr=self.log,
                stdin=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW)
            for _ in range(150):
                try:
                    self.template = self.request("/props")["chat_template"].encode()
                    return self
                except (OSError, RuntimeError):
                    if self.process.poll() is not None:
                        raise RuntimeError("Phone-model validation process stopped; see " + str(log_path))
                    time.sleep(.2)
            raise TimeoutError("Phone-model validation startup timed out")
        except BaseException:
            self.__exit__(None, None, None)
            raise

    def request(self, path, data=None):
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=300)
        try:
            connection.request("GET" if data is None else "POST", path,
                None if data is None else json.dumps(data), {"Content-Type": "application/json"})
            response = connection.getresponse()
            result = json.loads(response.read())
            if response.status != 200:
                raise RuntimeError("Phone-model probe request failed: " + str(result)[:600])
            return result
        finally:
            connection.close()

    def reply(self, messages, options):
        values = (self.message_type * len(messages))(*(
            self.message_type(item["role"].encode(), item["content"].encode()) for item in messages))
        buffer = c.create_string_buffer(131072)
        used = self.format(self.template, values, len(values), True, buffer, len(buffer))
        if not 0 < used < len(buffer):
            raise RuntimeError("Phone chat template exceeded validation buffer")
        tokens = self.request("/tokenize", {"content": buffer.value.decode(), "parse_special": True, "add_special": True})["tokens"]
        if len(tokens) + options["num_predict"] > 8192:
            raise RuntimeError("Phone task exceeds its actual 8192-token context")
        result = self.request("/completion", {"prompt": tokens, "n_predict": options["num_predict"],
            "temperature": options["temperature"], "top_k": options["top_k"], "top_p": options["top_p"],
            "samplers": ["top_k", "top_p", "temperature"], "seed": options["seed"], "cache_prompt": False})
        # Native generation does not impose an extra JSON grammar.
        return {"message": {"content": result["content"]}, "eval_count": result.get("tokens_predicted")}

    def __exit__(self, *_):
        if self.process is not None and self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        if self.log is not None:
            self.log.close()
        if self.dll_path is not None:
            self.dll_path.close()
