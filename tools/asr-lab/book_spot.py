"""Book names from the sound, not the spelling: where the greedy transcript has a number or chapter/verse word, the
stretch before it is scored against every Telugu book name with CTC (the model's own per-frame probabilities), and
the best-fitting name replaces what was written. Usage: book_spot.py <clip> <tag>  ->  runs/<clip>.<tag>bk.tsv"""
import sys, json, re, numpy as np
clip, tag = sys.argv[1], sys.argv[2]
cfg = json.load(open("models/anthem-te/config.json")); vocab = cfg["vocab"]; BLANK = 256
NAMES = {  # canonical spoken forms (what IndicSpeech reads) -> also the spellings scored
 "ఆదికాండము":["ఆదికాండము","ఆదికాండం"], "నిర్గమకాండము":["నిర్గమకాండము"], "లేవీయకాండము":["లేవీయకాండము"], "సంఖ్యాకాండము":["సంఖ్యాకాండము","సంఖ్యాకాండం"],
 "ద్వితీయోపదేశకాండము":["ద్వితీయోపదేశకాండము","ద్వితీయోపదేశకాండం"], "యెహోషువ":["యెహోషువ","యెహోషువా"], "న్యాయాధిపతులు":["న్యాయాధిపతులు"], "రూతు":["రూతు"],
 "సమూయేలు":["సమూయేలు","సమూయేలు"], "రాజులు":["రాజులు","రాజుల"], "దినవృత్తాంతములు":["దినవృత్తాంతములు"], "ఎజ్రా":["ఎజ్రా"], "నెహెమ్యా":["నెహెమ్యా"],
 "ఎస్తేరు":["ఎస్తేరు"], "యోబు":["యోబు"], "కీర్తనలు":["కీర్తనలు","కీర్తన"], "సామెతలు":["సామెతలు","సామెతల"], "ప్రసంగి":["ప్రసంగి"], "పరమగీతము":["పరమగీతము"],
 "యెషయా":["యెషయా","యషయా"], "యిర్మీయా":["యిర్మీయా"], "విలాపవాక్యములు":["విలాపవాక్యములు","విలాపవాక్యాలు"], "యెహెజ్కేలు":["యెహెజ్కేలు"], "దానియేలు":["దానియేలు"],
 "హోషేయ":["హోషేయ","హోషియా"], "యోవేలు":["యోవేలు"], "ఆమోసు":["ఆమోసు"], "ఓబద్యా":["ఓబద్యా"], "యోనా":["యోనా"], "మీకా":["మీకా"], "నహూము":["నహూము"],
 "హబక్కూకు":["హబక్కూకు"], "జెఫన్యా":["జెఫన్యా"], "హగ్గయి":["హగ్గయి"], "జెకర్యా":["జెకర్యా"], "మలాకీ":["మలాకీ"], "మత్తయి":["మత్తయి"], "మార్కు":["మార్కు"],
 "లూకా":["లూకా"], "యోహాను":["యోహాను"], "అపొస్తలుల":["అపొస్తలుల","అపోస్తలుల"], "రోమా":["రోమా","రోమీయులకు"], "కొరింథీయులకు":["కొరింథీయులకు","కొరింతీయులకు"],
 "గలతీయులకు":["గలతీయులకు"], "ఎఫెసీయులకు":["ఎఫెసీయులకు"], "ఫిలిప్పీయులకు":["ఫిలిప్పీయులకు"], "కొలొస్సయులకు":["కొలొస్సయులకు"],
 "థెస్సలొనీకయులకు":["థెస్సలొనీకయులకు"], "తిమోతికి":["తిమోతికి","తిమోతి"], "తీతుకు":["తీతుకు"], "ఫిలేమోనుకు":["ఫిలేమోనుకు"], "హెబ్రీయులకు":["హెబ్రీయులకు"],
 "యాకోబు":["యాకోబు"], "పేతురు":["పేతురు"], "యూదా":["యూదా"], "ప్రకటన":["ప్రకటన"],
}
pieces = sorted(((p, i) for i, p in enumerate(vocab) if i != BLANK and p not in ("<unk>",)), key=lambda x: -len(x[0]))
def tokenize(word):
    s, out = "▁" + word, []
    while s:
        for p, i in pieces:
            if s.startswith(p): out.append(i); s = s[len(p):]; break
        else: return None
    return out
KW = [(canon, tokenize(sp)) for canon, sps in NAMES.items() for sp in sps]
KW = [(c, t) for c, t in KW if t]

def spot(lp, a, b):
    """Best CTC score of each name over frames a..b (free start/end), minus the greedy path's score there, per frame.
    Only names about as long (in tokens) as what was heard there compete: a short name fits a piece of anything."""
    seg = lp[a:b].astype(np.float32); T = len(seg)
    greedy = seg.max(1).sum()
    ids = seg.argmax(1); heard = sum(1 for t in range(T) if ids[t] != BLANK and (t == 0 or ids[t] != ids[t - 1]))
    best = []
    for canon, toks in KW:
        if not (0.6 * heard <= len(toks) <= 1.5 * heard + 1): continue
        L = 2 * len(toks) + 1
        lab = [BLANK if s % 2 == 0 else toks[s // 2] for s in range(L)]
        em = seg[:, lab]                                  # (T, L)
        NEG = -1e9; alpha = np.full(L, NEG); alpha[0] = em[0, 0]; alpha[1] = em[0, 1]
        for t in range(1, T):
            prev = alpha.copy()
            stay = prev
            step = np.concatenate(([NEG], prev[:-1]))
            skip = np.concatenate(([NEG, NEG], prev[:-2]))
            ok = np.array([s % 2 == 1 and s >= 2 and lab[s] != lab[s - 2] for s in range(L)])
            skip = np.where(ok, skip, NEG)
            alpha = np.maximum(np.maximum(stay, step), skip) + em[t]
            alpha[0] = max(alpha[0], em[t, 0]); alpha[1] = max(alpha[1], em[t, 1])   # may start late (blank frames are cheap)
        best.append(((max(alpha[-1], alpha[-2]) - greedy) / T, canon))
    best.sort(reverse=True)
    return best

num_re = re.compile(r"అధ్యా|వచన|వచ్చిన|^(ఒక|రెండు|మూడు|నాలుగు|ఐదు|ఆరు|ఏడు|ఎనిమిది|తొమ్మిది|పది|పద|పన్నెండు|ఇరవై|ముప్పై|నలభై|యాభై|అరవై|డెబ్బై|ఎనభై|తొంభై|వంద|నూట|మొదటి|రెండవ|మూడవ|నాలుగవ|ఐదవ|ఆరవ|పంతొమ్మి|పదిహే|పదహా|పదమూ|పద్నా|పదకొ)")
def greedy_words(lp):
    ids = lp.argmax(-1); words = []; prev = -1
    for t, i in enumerate(ids):
        if i != prev and i != BLANK:
            p = vocab[i]
            if p.startswith("▁") or not words: words.append([p.replace("▁", ""), t, t + 1])
            else: words[-1][0] += p; words[-1][2] = t + 1
        prev = i
    return words

z = np.load(f"runs/{clip}.{tag}.npz")
out = open(f"runs/{clip}.{tag}bk.tsv", "w"); changes = 0
for key in sorted(z.keys(), key=float):
    lp = z[key]; words = greedy_words(lp)
    for j in range(1, len(words)):
        if not num_re.search(words[j][0]): continue
        # the 1-2 words just before the number: one name heard as one or two words
        for span in (2, 1):
            i0 = j - span
            if i0 < 0 or num_re.search(words[i0][0]): continue
            a, b = max(words[i0][1] - 2, 0), words[j - 1][2] + 2
            ranked = spot(lp, a, b)
            if not ranked: continue
            (s1, c1), (s2, c2) = ranked[0], next((r for r in ranked if r[1] != ranked[0][1]), (-9, "-"))
            if s1 > -0.15 and s1 - s2 > 0.3:
                heard = " ".join(w[0] for w in words[i0:j])
                if heard != c1:
                    changes += 1
                    if changes <= 40: print(f"{key}: {heard!r} -> {c1} ({s1:.2f}, next {c2} {s2:.2f})")
                    words[i0:j] = [[c1, words[i0][1], words[j - 1][2]]] + [["", 0, 0]] * (span - 1)
                break
    out.write(f"{key}\t{' '.join(w[0] for w in words if w[0])}\n")
print("changes", changes)
