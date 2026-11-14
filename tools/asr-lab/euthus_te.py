"""The exact pipeline Euthus runs (models/euthus-te): numpy log-mel (no torch), int8 encoder + CTC head, greedy CTC.
Same output as indic_tsv.py. Usage: euthus_te.py in.wav out.tsv [--check] (--check compares features with NeMo's)"""
import sys, json, time, numpy as np, librosa, onnxruntime as ort
D = "models/euthus-te"
cfg = json.load(open(f"{D}/config.json"))
window = np.fromfile(f"{D}/window.f32", dtype="<f4")
mel = np.fromfile(f"{D}/mel.f32", dtype="<f4").reshape(257, 80)
enc = ort.InferenceSession(f"{D}/encoder.int8.onnx", providers=["CPUExecutionProvider"])
ctc = ort.InferenceSession(f"{D}/ctc.int8.onnx", providers=["CPUExecutionProvider"])
mask, vocab, BLANK = np.array(cfg["mask"]), cfg["vocab"], cfg["blank"]

def features(x):
    n = len(x) // 160 + 1                                  # frames NeMo counts as valid
    x = np.append(x[0], x[1:] - 0.97 * x[:-1]).astype(np.float32)
    x = np.pad(x, 256, mode="reflect")
    frames = 1 + (len(x) - 512) // 160
    win = np.zeros(512, np.float32); win[56:456] = window        # 400-sample window centred in the 512 FFT
    idx = np.arange(512)[None, :] + 160 * np.arange(frames)[:, None]
    spec = np.abs(np.fft.rfft(x[idx] * win, 512)) ** 2            # (frames, 257)
    f = np.log(spec @ mel + cfg["logGuard"]).T                    # (80, frames)
    v = f[:, :n]
    mean = v.mean(1, keepdims=True); std = np.sqrt(np.maximum(((v - mean) ** 2).sum(1, keepdims=True) / (n - 1), 5.96e-8))
    f = (f - mean) / (std + cfg["stdGuard"]); f[:, n:] = 0
    return f[None].astype(np.float32), np.array([n], dtype=np.int64)

def logprobs(chunk):
    sig, ln = features(chunk)
    e, el = enc.run(["outputs", "encoded_lengths"], {"audio_signal": sig, "length": ln})
    lp = ctc.run(["logprobs"], {"encoder_output": e})[0][0][:, mask]
    return lp[: int(el[0])]

def greedy(lp):
    ids = lp.argmax(-1); out, prev = [], -1
    for i in ids:
        if i != prev and i != BLANK: out.append(vocab[i])
        prev = i
    return "".join(out).replace("▁", " ").strip()

audio, sr = librosa.load(sys.argv[1], sr=16000)
if "--check" in sys.argv:
    import torch
    pre = torch.jit.load("models/indicconformer/assets/preprocessor.ts", map_location="cpu")
    x = audio[:16000 * 20]
    ref, rl = pre(input_signal=torch.from_numpy(x).unsqueeze(0), length=torch.tensor([len(x)]))
    mine, ml = features(x)
    print("frames", ref.shape, mine.shape, "lengths", int(rl[0]), int(ml[0]), "max abs diff", float(np.abs(ref.numpy()[..., :mine.shape[-1]] - mine).max()))
    sys.exit()
step, win = 10 * sr, 20 * sr
t0 = time.time()
with open(sys.argv[2], "w") as f:
    for i in range(0, max(len(audio) - step, 1), step):
        f.write(f"{min(i + win, len(audio)) / sr:.2f}\t{greedy(logprobs(audio[i:i + win]))}\n"); f.flush()
print(f"{len(audio)/sr:.0f}s audio in {time.time()-t0:.0f}s (int8, numpy features)")
