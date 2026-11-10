"""Transcribe a wav with a Telugu Whisper fine-tune, 30 s chunks. Usage: run_whisper_te.py in.wav out.txt [model]"""
import sys, time, torch, librosa
from transformers import WhisperForConditionalGeneration, WhisperProcessor

wav, out = sys.argv[1], sys.argv[2]
model_id = sys.argv[3] if len(sys.argv) > 3 else "vasista22/whisper-telugu-large-v2"
dev = "mps" if torch.backends.mps.is_available() else "cpu"
proc = WhisperProcessor.from_pretrained(model_id)
model = WhisperForConditionalGeneration.from_pretrained(model_id, torch_dtype=torch.float16 if dev == "mps" else torch.float32).to(dev).eval()
from transformers import GenerationConfig
model.generation_config = GenerationConfig.from_pretrained("openai/whisper-large-v2")  # repo's own config is outdated
audio, sr = librosa.load(wav, sr=16000)
step = 30 * sr
t0 = time.time()
with open(out, "w") as f:
    for i in range(0, len(audio), step):
        feats = proc(audio[i:i + step], sampling_rate=sr, return_tensors="pt").input_features.to(dev, model.dtype)
        with torch.no_grad():
            ids = model.generate(feats, language="te", task="transcribe", max_new_tokens=220)
        line = f"[{i // sr // 60}:{i // sr % 60:02d}] " + proc.batch_decode(ids, skip_special_tokens=True)[0].strip()
        print(line, flush=True); f.write(line + "\n")
print(f"{len(audio)/sr:.0f}s audio in {time.time()-t0:.0f}s on {dev}")
