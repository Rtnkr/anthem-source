"""Transcribe a sermon wav with a Telugu Whisper into the "<seconds>\t<text>" form VC_TRANSCRIPT replays.
Usage: whisper_tsv.py in.wav out.tsv [model]   (default vasista22/whisper-telugu-small)"""
import sys, time, torch, librosa
from transformers import WhisperForConditionalGeneration, WhisperProcessor, GenerationConfig

wav, out = sys.argv[1], sys.argv[2]
model_id = sys.argv[3] if len(sys.argv) > 3 else "vasista22/whisper-telugu-small"
dev = "mps" if torch.backends.mps.is_available() else "cpu"
proc = WhisperProcessor.from_pretrained(model_id)
model = WhisperForConditionalGeneration.from_pretrained(model_id, torch_dtype=torch.float16 if dev == "mps" else torch.float32).to(dev).eval()
base = {"vasista22/whisper-telugu-small": "openai/whisper-small", "vasista22/whisper-telugu-medium": "openai/whisper-medium",
        "vasista22/whisper-telugu-base": "openai/whisper-base"}.get(model_id, "openai/whisper-large-v2")
if model_id.startswith("vasista22/"):
    model.generation_config = GenerationConfig.from_pretrained(base)   # the fine-tunes ship an outdated config
audio, sr = librosa.load(wav, sr=16000)
# 20 s windows every 10 s: every reference lies whole inside one window, as with a live sliding listener.
# Each line is "<seconds the window ends>\t<text>" and is replayed as one utterance (VC_TRANSCRIPT_WINDOWS=1).
step, win = 10 * sr, 20 * sr
t0 = time.time()
with open(out, "w") as f:
    for i in range(0, len(audio), step):
        feats = proc(audio[i:i + win], sampling_rate=sr, return_tensors="pt").input_features.to(dev, model.dtype)
        with torch.no_grad():
            ids = model.generate(feats, language="te", task="transcribe", max_new_tokens=200)
        text = proc.batch_decode(ids, skip_special_tokens=True)[0].strip()
        f.write(f"{min(i + win, len(audio)) / sr:.2f}\t{text}\n"); f.flush()
print(f"{len(audio)/sr:.0f}s audio in {time.time()-t0:.0f}s on {dev} ({model_id})")
