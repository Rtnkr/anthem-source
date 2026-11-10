"""Local Telugu speech helper for Euthus. POST raw 16 kHz mono float32 bytes to /transcribe -> {"text","words":[{"w","t"}],"ms"}.
Run: .venv/bin/python te_server.py [port]   (loads the model once; ~6 GB RAM)"""
import json, sys, time, threading
import numpy as np, torch
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from transformers import GenerationConfig, WhisperForConditionalGeneration, WhisperProcessor

MODEL = "vasista22/whisper-telugu-large-v2"
# Biases the decoder toward the words a reference is made of (Whisper otherwise wrote Isaiah యెషయా as "తేషా").
# Most-preached books first; the prompt may hold only ~224 tokens (Telugu is token-hungry), so it is cut to fit below.
BOOKS = ["యోహాను", "కీర్తనలు", "యెషయా", "మత్తయి", "రోమీయులకు", "ఆదికాండము", "లూకా", "మార్కు", "అపొస్తలుల కార్యములు", "సామెతలు",
         "కొరింథీయులకు", "హెబ్రీయులకు", "ఎఫెసీయులకు", "ఫిలిప్పీయులకు", "గలతీయులకు", "యిర్మీయా", "దానియేలు", "నిర్గమకాండము",
         "ద్వితీయోపదేశకాండము", "యెహెజ్కేలు", "యాకోబు", "పేతురు", "ప్రకటన గ్రంథము", "రాజులు", "సమూయేలు", "యోబు", "యెహోషువ"]

dev = "mps" if torch.backends.mps.is_available() else "cpu"
proc = WhisperProcessor.from_pretrained(MODEL)
model = WhisperForConditionalGeneration.from_pretrained(MODEL, torch_dtype=torch.float16 if dev == "mps" else torch.float32).to(dev).eval()
model.generation_config = GenerationConfig.from_pretrained("openai/whisper-large-v2")  # the repo's own config is outdated
HINT = "అధ్యాయము వచనము."
for _b in BOOKS:
    if len(proc.get_prompt_ids(HINT + " " + _b + ",")) > 190: break
    HINT += " " + _b + ","
prompt_ids = proc.get_prompt_ids(HINT, return_tensors="pt").to(dev)
print("hint tokens:", len(prompt_ids), flush=True)
lock = threading.Lock()


def transcribe(audio: np.ndarray) -> dict:
    t0 = time.time()
    feats = proc(audio, sampling_rate=16000, return_tensors="pt").input_features.to(dev, model.dtype)
    with lock, torch.no_grad():
        ids = model.generate(feats, language="te", task="transcribe", prompt_ids=prompt_ids, max_new_tokens=120)
    words = proc.batch_decode(ids, skip_special_tokens=True)[0].replace(HINT, "").split()
    # shortcut: word times are spread evenly over the voiced part of the window, not aligned; upgrade to token timestamps if verses land late.
    env = np.abs(audio); voiced = np.where(env > 0.01)[0]
    a, b = (voiced[0] / 16000, voiced[-1] / 16000) if len(voiced) else (0.0, len(audio) / 16000)
    n = max(len(words), 1)
    return {"text": " ".join(words), "words": [{"w": w, "t": a + (b - a) * (i + 1) / n} for i, w in enumerate(words)],
            "ms": int((time.time() - t0) * 1000)}


class H(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        out = json.dumps(transcribe(np.frombuffer(body, dtype=np.float32)), ensure_ascii=False).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(out))); self.end_headers(); self.wfile.write(out)

    def do_GET(self):  # readiness probe
        self.send_response(200); self.end_headers(); self.wfile.write(b"ok")

    def log_message(self, *a): pass


if __name__ == "__main__":
    transcribe(np.zeros(16000, dtype=np.float32) + 0.02)  # warm-up so the first real window isn't slow
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    print(f"ready on 127.0.0.1:{port} ({dev})", flush=True)
    ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
