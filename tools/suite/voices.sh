#!/bin/zsh
# Many-voice recognition check: speaks a phrase file in several voices/accents and runs each through the live
# audio path.  Usage: tools/suite/voices.sh [phrases file] [locale]   e.g. tools/suite/voices.sh tools/suite/commands.txt en-US
cd "$(dirname "$0")/../.."
PHRASES=${1:-tools/suite/commands.txt}; LOCALE=${2:-en-US}
VOICES=(${=VOICES:-Aman Rishi Tara Samantha Daniel Tessa Karen Grandpa})
for VOICE in $VOICES; do
  OUT=.build/voices/$(basename $PHRASES .txt)-$VOICE; mkdir -p "$OUT"; : > "$OUT/suite.txt"
  n=0
  while IFS='|' read -r exp phrase; do
    n=$((n+1)); f=$(printf "%02d.wav" $n)
    if [ ! -f "$OUT/$f" ]; then
      say -v "$VOICE" -o "$OUT/raw.wav" --data-format=LEI16@16000 "$phrase"
      ffmpeg -loglevel error -y -i "$OUT/raw.wav" -af "apad=pad_dur=1.8" "$OUT/$f"
      afinfo "$OUT/raw.wav" | grep "estimated duration" | awk '{print $3}' > "$OUT/$f.dur"
    fi
    echo "$f|$exp|$(cat "$OUT/$f.dur")|$phrase" >> "$OUT/suite.txt"
  done < "$PHRASES"
  rm -f "$OUT/raw.wav"
  echo "== $VOICE ($LOCALE)"
  VC_SNAP=/tmp/none.png VC_SUITE="$OUT/suite.txt" VC_SUITE_MODE=${MODE:-apple} VC_SUITE_LOCALE=$LOCALE .build/debug/Anthem 2>/dev/null | grep -E "^[✓✗]|heard:|SUMMARY"
done
