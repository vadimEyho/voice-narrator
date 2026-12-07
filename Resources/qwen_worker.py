"""Private, local worker. Only public, pinned Hugging Face model files are requested."""
import json
import math
import os
from pathlib import Path
import sys
import time

REPO = "mlx-community/Qwen3-TTS-12Hz-1.7B-Base-8bit"
REVISION = "e7dd0585652209fa0d7783659aad4e8a324de11c"
PATTERNS = [
    "config.json", "generation_config.json", "model.safetensors",
    "model.safetensors.index.json", "merges.txt", "vocab.json",
    "tokenizer_config.json", "preprocessor_config.json",
    "speech_tokenizer/model.safetensors", "speech_tokenizer/config.json",
    "speech_tokenizer/configuration.json", "speech_tokenizer/preprocessor_config.json",
]
REQUIRED = {"model.safetensors", "config.json", "tokenizer_config.json", "merges.txt",
            "vocab.json", "speech_tokenizer/model.safetensors", "speech_tokenizer/config.json"}

VOX_REPO = "mlx-community/VoxCPM2-bf16"
VOX_REV = "a7fb80d9056983135a54ca3f71fcc5a637ccddf5"
VOX_FILES = ["config.json","model-00001.safetensors","model-00002.safetensors",
             "model.safetensors.index.json","tokenizer.json","tokenizer_config.json","special_tokens_map.json"]

def snapshot(*, download=False, backend="qwen"):
    from huggingface_hub import snapshot_download
    repo, rev, files, need = ((VOX_REPO, VOX_REV, VOX_FILES, VOX_FILES) if backend == "vox"
                              else (REPO, REVISION, PATTERNS, REQUIRED))
    p = Path(snapshot_download(repo_id=repo, revision=rev, local_files_only=not download,
                               allow_patterns=files, token=False))
    if any(not (p / item).is_file() or (p / item).stat().st_size == 0 for item in need):
        raise RuntimeError("The pinned model is not fully downloaded.")
    return p

def atomic_json(path, value):
    target = Path(path)
    tmp = target.with_suffix(".partial")
    tmp.write_text(json.dumps(value), encoding="utf-8")
    tmp.replace(target)


def vox_controls(request):
    controls = request.get("vox")
    if controls is None:
        return "", 16, 2.0
    if not isinstance(controls, dict):
        raise ValueError("Invalid Vox controls.")
    prompt = controls.get("prompt", "")
    steps = controls.get("steps", 16)
    guidance = controls.get("guidance", 2.0)
    if type(prompt) is not str or type(steps) is not int or type(guidance) not in (int, float):
        raise ValueError("Invalid Vox controls.")
    prompt = " ".join(prompt.translate(str.maketrans("", "", "()（）")).split())
    if len(prompt) > 320 or not 4 <= steps <= 30 or not math.isfinite(guidance) or not 1.0 <= guidance <= 3.0:
        raise ValueError("Vox controls are out of range.")
    return prompt, steps, float(guidance)


def vox_passage_prompts(request, count):
    values = request.get("voxPrompts")
    if values is None:
        return [None] * count
    if not isinstance(values, list) or len(values) != count:
        raise ValueError("Invalid Vox passage prompts.")
    normalized = []
    for value in values:
        if value is None:
            normalized.append(None)
        else:
            clean, _, _ = vox_controls({"vox": {"prompt": value}})
            if not clean:
                raise ValueError("Empty Vox passage prompt.")
            normalized.append(clean)
    return normalized

def _finish_sentence(value):
    return value if value.endswith((".", "!", "?", "。", "！", "？")) else value + "."

def vox_instruction(global_prompt, passage, acting, style):
    if passage:
        combined = f"{_finish_sentence(global_prompt)} For this passage: {passage}" if global_prompt else passage
    else:
        combined = global_prompt
    if not combined:
        return acting
    if style == "conversational":
        return combined
    return f"{_finish_sentence(combined)} Delivery: {acting}."


def render(output, request, backend):
    custom, steps, guidance = vox_controls(request) if backend == "vox" else ("", 16, 2.0)
    os.environ["HF_HUB_OFFLINE"] = "1"
    os.environ["TRANSFORMERS_OFFLINE"] = "1"
    import mlx.core as mx
    import numpy as np
    from mlx_audio.tts.utils import load
    from scipy.io import wavfile

    start = time.monotonic()
    model = load(snapshot(backend=backend))
    load_seconds = time.monotonic() - start
    raw = request["chunks"]
    if not raw or len(raw)>320 or any(not isinstance(x,str) or not x.strip() or len(x) > 4000 for x in raw):
        raise ValueError("Invalid text for synthesis.")
    passage_prompts = vox_passage_prompts(request, len(raw)) if backend == "vox" else []
    lang = request["language"]
    if lang not in {"english", "russian"}:
        raise ValueError("Unsupported language.")
    audio_path = str(request.get("reference") or "")
    ref_text = request.get("transcript") or ""
    if audio_path and (not Path(audio_path).is_file() or not ref_text.strip()):
        raise ValueError("Check the reference and the matching transcript.")
    if backend == "qwen" and not audio_path:
        raise ValueError("Qwen Base requires a voice reference.")
    sample_rate = model.sample_rate
    def collect(text, **params):
        values = [np.asarray(r.audio,dtype=np.float32).reshape(-1) for r in model.generate(text=text,**params)]
        v = np.concatenate(values) if values else np.array([],dtype=np.float32)
        if not v.size or not np.isfinite(v).all():
            raise RuntimeError("The model failed to produce valid audio.")
        return v
    if backend == "vox" and not audio_path:
        # A synthetic seed anchor keeps the designed speaker identity stable across passages.
        voice = request.get("voice","male")
        preset = ("An adult male independent documentary narrator, warm low-mid register, close clean studio mic, conversational and quietly amused. Natural cadence and clear consonants."
                  if voice == "male" else
                  "An adult female independent documentary narrator, clear and warm, close clean studio mic, conversational and naturally expressive. No announcer voice.")
        seed_text = ("Есть одна деталь, которую я не заметил с первого раза. Теперь давайте посмотрим на неё поближе."
                     if lang == "russian" else
                     "There is one detail I missed the first time. Now let's go back and take a closer look.")
        mx.random.seed(108)
        seed = collect(seed_text,instruct=custom or preset,inference_timesteps=steps,cfg_value=guidance,max_tokens=900)
        audio_path = str(output/"designed-voice-seed.wav")
        wavfile.write(audio_path,sample_rate,seed)
    styles = request.get("styles") or ["conversational"] * len(raw)
    if not isinstance(styles, list) or len(styles) != len(raw) or any(type(s) is not str for s in styles):
        raise ValueError("Invalid passage styles.")
    times = []
    for i, text in enumerate(raw):
        start = time.monotonic()
        mx.random.seed(1417 + i)
        if backend == "vox":
            style = styles[i]
            acting = {"calm":"warm and measured, with natural breathing",
                      "energetic":"animated and curious, not shouting",
                      "emphasis":"clear emphasis with a short, dry pause",
                      "conversational":"conversational, with natural pauses and precise consonants"}.get(style,"conversational")
            # Reference-only controllable cloning, not transcript continuation:
            # the MLX model receives the description through its native instruct
            # parameter and never mixes it into the matching reference transcript.
            instruction = vox_instruction(custom, passage_prompts[i], acting, style)
            audio = collect(text,ref_audio=audio_path,instruct=instruction,inference_timesteps=steps,cfg_value=guidance,
                            max_tokens=min(1000,max(320,len(text)*5)))
        else:
            audio = collect(text,ref_audio=audio_path,ref_text=ref_text,lang_code=lang,
                            max_tokens=min(1000,max(320,len(text)*5)),verbose=False)
        wavfile.write(output / f"{i:04d}.wav", sample_rate, audio)
        times.append({"generation_s":time.monotonic()-start,"audio_s":len(audio)/sample_rate})
        atomic_json(output/"progress.json", {"completed":i+1, "total":len(raw)})
    return {"model":VOX_REPO if backend=="vox" else REPO,"revision":VOX_REV if backend=="vox" else REVISION,"sample_rate":sample_rate,"load_s":load_seconds,
            "fragments":times}

if __name__ == "__main__":
    verb, folder = sys.argv[1:3]
    backend = sys.argv[3] if len(sys.argv)>3 else "qwen"
    if backend not in ("qwen","vox"): raise ValueError("Unsupported model.")
    target = Path(folder)
    target.mkdir(parents=True,exist_ok=True)
    data = {}
    if verb == "download":
        p = snapshot(download=True,backend=backend)
        data = {"model":VOX_REPO if backend=="vox" else REPO,"revision":VOX_REV if backend=="vox" else REVISION,"bytes":sum((p/f).stat().st_size for f in (VOX_FILES if backend=="vox" else PATTERNS) if (p/f).is_file())}
    elif verb == "status":
        try:
            snapshot(backend=backend)
            data = {"ready":True}
        except Exception:
            data = {"ready":False}
    elif verb == "render":
        data = render(target, json.load(sys.stdin),backend)
    else:
        raise ValueError("Unsupported worker action.")
    atomic_json(target / "result.json", data)
