"""Explicit local task models; these ids must never be sent to OpenRouter."""

MODELS = {
    "qwen35-9b-hauhaucs-aggressive": {
        "tag": "hf.co/HauhauCS/Qwen3.5-9B-Uncensored-HauhauCS-Aggressive:Q4_K_M",
        "label": "Qwen3.5 9B · HauhauCS Aggressive", "thinking": False,
    },
    "dolphin3-8b": {"tag": "dolphin3:8b", "label": "Dolphin 3.0 · Llama 3.1 8B"},
}


def installed(settings):
    from sweatcaster.ollama_runtime import installed_tags

    tags = installed_tags(settings)
    return [model for model, spec in MODELS.items() if tags is not None and spec["tag"] in tags]


def payload(settings, model, messages):
    spec = MODELS[model]
    options = {"num_ctx": min(settings.ollama_num_ctx, 2048), "num_predict": 900, "temperature": 0.2}
    if settings.ollama_num_gpu is not None:
        options["num_gpu"] = settings.ollama_num_gpu
    body = {"model": spec["tag"], "messages": messages, "stream": False, "options": options}
    if "thinking" in spec:
        body["think"] = spec["thinking"]
    return body
