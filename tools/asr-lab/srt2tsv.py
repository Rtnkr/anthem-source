"""Turn an .srt into the "<seconds>\t<text>" transcript VC_TRANSCRIPT replays.  Usage: srt2tsv.py in.srt > out.tsv"""
import re, sys
for b in open(sys.argv[1], encoding='utf-8').read().strip().split('\n\n'):
    l = b.split('\n')
    if len(l) < 3: continue
    m = re.match(r'(\d+):(\d+):(\d+),(\d+)', l[1])
    print(f"{int(m[1])*3600+int(m[2])*60+int(m[3])+int(m[4])/1000:.2f}\t{' '.join(l[2:])}")
