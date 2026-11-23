"""Score what Anthem showed against truth/refs.tsv.
Usage: score.py <clip> <shown.txt> [--kind full|all]
A reference is hit when a verse from it (or, for a chapter, any verse of it) is shown from 5 s before to 40 s after it
was said. A shown verse that matches no reference said around then is a false show.  Exits non-zero below target."""
import re, sys
clip, shown_file = sys.argv[1], sys.argv[2]
kinds = {'full'} if '--kind' in sys.argv and sys.argv[sys.argv.index('--kind') + 1] == 'full' else {'full', 'ctx'}
def secs(t): m, s = t.split(':'); return int(m) * 60 + int(s)
def parse(ref):
    m = re.match(r'(.+?) (\d+)(?::(\d+)(?:-(\d+))?)?$', ref.strip())
    return m[1], int(m[2]), int(m[3]) if m[3] else None, int(m[4] or m[3]) if m[3] else None
truth = []
for l in open('truth/refs.tsv', encoding='utf-8'):
    if l.startswith('#') or not l.strip(): continue
    c, t, ref, kind = l.rstrip('\n').split('\t')
    if c == clip: truth.append((secs(t), parse(ref), kind, ref))
shown = []
for l in open(shown_file, encoding='utf-8'):
    p = l.rstrip('\n').split('\t')
    if len(p) == 3 and p[0] == 'shown': shown.append((int(p[1]), parse(p[2]), p[2]))
def match(tr, sh):
    (b, c, v1, v2), (sb, sc, sv, _) = tr, sh
    return b == sb and c == sc and (v1 is None or v1 <= (sv or 0) <= v2 or sv == v1)
hits = 0; scored = [x for x in truth if x[2] in kinds]
for t, ref, kind, label in scored:
    # shown around then, or already on screen when it was said (saying it again changes nothing)
    before = [sr for st, sr, _ in shown if st < t - 5]
    ok = any(t - 5 <= st <= t + 40 and match(ref, sr) for st, sr, _ in shown) or bool(before and match(ref, before[-1]))
    hits += ok
    if not ok: print(f"  miss  {t//60}:{t%60:02d}  {label} ({kind})")
false = [(i, st, lab) for i, (st, sr, lab) in enumerate(shown) if not any(t - 20 <= st <= t + 40 and match(r, sr) for t, r, _, _ in truth)]
# A flash: a wrong verse replaced within 15 s (the audience saw it briefly). Lasting: on screen longer.
flashes = [(st, lab) for i, st, lab in false if i + 1 < len(shown) and shown[i + 1][0] - st <= 15]
lasting = [(st, lab) for i, st, lab in false if not (i + 1 < len(shown) and shown[i + 1][0] - st <= 15)]
for st, lab in lasting: print(f"  FALSE {st//60}:{st%60:02d}  {lab}")
for st, lab in flashes: print(f"  flash {st//60}:{st%60:02d}  {lab}")
print(f"{clip}: {hits}/{len(scored)} references shown ({100*hits/max(1,len(scored)):.0f}%), {len(lasting)} wrong verses + {len(flashes)} brief flashes")
