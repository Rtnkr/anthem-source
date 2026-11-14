"""IndicConformer (ai4bharat/indic-conformer-600m-multilingual, MIT) on a sermon: 20 s windows every 10 s, greedy CTC
text per window into "<seconds the window ends>\t<text>" (replay with VC_TRANSCRIPT_WINDOWS=1), and the Telugu CTC
log-probabilities per window into <out>.npz for constrained (reference-only) decoding.
Usage: indic_tsv.py in.wav out.tsv [model_dir]"""
import sys, json, time
import numpy as np, torch, librosa, onnxruntime as ort

wav, out = sys.argv[1], sys.argv[2]
d = sys.argv[3] if len(sys.argv) > 3 else "models/indicconformer"
pre = torch.jit.load(f"{d}/assets/preprocessor.ts", map_location="cpu")
opts = ort.SessionOptions(); opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
prov = ["CoreMLExecutionProvider", "CPUExecutionProvider"] if "--coreml" in sys.argv else ["CPUExecutionProvider"]
enc = ort.InferenceSession(f"{d}/assets/encoder.onnx", opts, providers=prov)
ctc = ort.InferenceSession(f"{d}/assets/ctc_decoder.onnx", opts, providers=["CPUExecutionProvider"])
vocab = json.load(open(f"{d}/assets/vocab.json"))["te"]
mask = json.load(open(f"{d}/assets/language_masks.json"))["te"]
BLANK = 256

def logprobs(chunk):
    x = torch.from_numpy(chunk).float().unsqueeze(0)
    sig, ln = pre(input_signal=x, length=torch.tensor([x.shape[-1]]))
    e, el = enc.run(["outputs", "encoded_lengths"], {"audio_signal": sig.numpy(), "length": ln.numpy()})
    lp = ctc.run(["logprobs"], {"encoder_output": e})[0][0][:, mask]   # (frames, 257)
    lp = lp - np.logaddexp.reduce(lp, axis=-1, keepdims=True)
    return lp[: int(el[0])]

def greedy(lp):
    ids = lp.argmax(-1); out, prev = [], -1
    for i in ids:
        if i != prev and i != BLANK: out.append(vocab[i])
        prev = i
    return "".join(out).replace("▁", " ").strip()

audio, sr = librosa.load(wav, sr=16000)
step, win = 10 * sr, 20 * sr
t0 = time.time(); arrays = {}
with open(out, "w") as f:
    for i in range(0, max(len(audio) - step, 1), step):
        lp = logprobs(audio[i:i + win])
        end = min(i + win, len(audio)) / sr
        arrays[f"{end:.2f}"] = lp.astype(np.float16)
        f.write(f"{end:.2f}\t{greedy(lp)}\n"); f.flush()
np.savez_compressed(out.replace(".tsv", ".npz"), **arrays)
print(f"{len(audio)/sr:.0f}s audio in {time.time()-t0:.0f}s ({prov[0]})")
