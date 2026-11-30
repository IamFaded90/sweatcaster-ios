# Local Qwen and Dolphin model choices

The additions are text/chat model options. They do not change the selected model
automatically or replace the existing Dolphin 3B download.

| Model | iPhone file | Download | Current conservative RAM estimate |
| --- | --- | --- | --- |
| Qwen3.5 9B, HauhauCS Aggressive | Q4_K_M | 5.63 GB | 7,128 MiB |
| Dolphin 3.0, Llama 3.1 8B | Q3_K_M | 4.02 GB | 5,211 MiB |

The PC uses the exact publisher Qwen GGUF and the existing Ollama `dolphin3:8b`
Q4_K_M model. iPhone Dolphin uses a more compressed quantization to reduce memory
requirements. Quantization can affect quality.

## iPhone

Open Settings → AI models → Models and storage → Models. Both models have pinned
download entries. Repository revision, exact byte count and SHA-256 must match
before installation. Catalog downloads keep stable selection ids and appear in
the shared text model registry without duplicate installed entries.

After downloading, select the model in ordinary chat or an agent's iPhone model
picker. The same registry supplies browser and local agent work. In private local
chat, Settings → Local chat model selects an installed model for that session.
Private conversations do not use a persistent prompt cache or a PC/cloud fallback.
The existing Dolphin 3B remains the initial private-session model.

The runtime uses a 2,048-token context. Qwen uses a smaller 128-token processing
batch and disables its trailing reasoning opening without rewriting user text.
Models are freed after generation. The existing memory guard remains enabled.
A download is not evidence that the model fits in the current process allowance:
Qwen's conservative requirement exceeds a 6 GB allowance. Dolphin is a better
candidate at that allowance, but both need a physical iPhone test.

## PC

`tools/Install-PinnedChatModel.py` downloads a revision-pinned GGUF with resume,
size and SHA-256 checks. An existing final file that fails verification is
preserved for inspection. `--register` adds the verified model to Ollama without
changing the default model. The active Ollama cache location stays as configured.

The combined backend installer stages Qwen's opaque id, text capabilities and
non-thinking profile. Its catalogue patch preserves existing models and is
idempotent. Apply the approved backend update and refresh the agent container
with the updated model catalogue before expecting the new Qwen option in live
PC chat. This work has not restarted or deployed the running backend.

Durable agent tasks advertise these local models only when Ollama reports them
installed. Their requests use the existing local model queue and never route to
OpenRouter. Missing models fail explicitly; the provider does not silently change.
The app identifies local task results with a computer icon.

## Validation

- Both verified files loaded and answered a neutral arithmetic prompt with
  llama.cpp **b8668**, the version pinned by the iPhone package. Native chat
  template formatting also succeeded. The smoke run used the Windows CPU backend;
  it does not verify Metal, iPhone memory use, speed or battery consumption.
- PC Ollama tests passed Danish arithmetic, synthetic multi-turn name recall
  and a structured JSON result for each model.
- Four portable Swift tests cover stable model identities, quantization
  mismatch handling and reasoning-template boundaries. Xcode contract tests
  additionally cover catalog entries and verified download identity; these need
  an Apple SDK to execute.
- Python tests cover catalogue staging, paired discovery, provider isolation,
  missing-model behavior and preservation of task instructions/attached text.

No IPA was built and nothing was pushed for this change.

Sources: [Qwen publisher](https://huggingface.co/HauhauCS/Qwen3.5-9B-Uncensored-HauhauCS-Aggressive),
[Dolphin publisher](https://huggingface.co/dphn/Dolphin3.0-Llama3.1-8B),
[Dolphin GGUF files](https://huggingface.co/bartowski/Dolphin3.0-Llama3.1-8B-GGUF).
