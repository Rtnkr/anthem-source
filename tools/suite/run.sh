#!/bin/zsh
# Recognition suite: speaks every line of phrases.txt with a macOS voice, plays it through the live audio path
# and reports hit rate, wrong-first shows and time-to-screen.   Usage: tools/suite/run.sh [voice] [apple|parakeet|both]
# Real recordings: drop WAVs into a folder with a suite.txt (file|expected|speech seconds|phrase) and run the app
# directly:  VC_SNAP=/tmp/none.png VC_SUITE=<folder>/suite.txt VC_SUITE_MODE=apple .build/out/Products/Debug/VerseCast
set -e
cd "$(dirname "$0")/../.."
VOICE=${1:-Aman}; MODE=${2:-apple}
OUT=.build/suite-$VOICE; mkdir -p "$OUT"; : > "$OUT/suite.txt"
n=0
while IFS='|' read -r exp phrase; do
  n=$((n+1)); f=$(printf "%02d.wav" $n)
  if [ ! -f "$OUT/$f" ]; then
    say -v "$VOICE" -o "$OUT/raw.wav" --data-format=LEI16@16000 "$phrase"
    ffmpeg -loglevel error -y -i "$OUT/raw.wav" -af "apad=pad_dur=1.8" "$OUT/$f"
    afinfo "$OUT/raw.wav" | grep "estimated duration" | awk '{print $3}' > "$OUT/$f.dur"
  fi
  echo "$f|$exp|$(cat "$OUT/$f.dur")|$phrase" >> "$OUT/suite.txt"
done < tools/suite/phrases.txt
rm -f "$OUT/raw.wav"
swift build 2>&1 | grep -E "error|Build complete"
VC_SNAP=/tmp/none.png VC_SUITE="$OUT/suite.txt" VC_SUITE_MODE=$MODE .build/out/Products/Debug/VerseCast 2>/dev/null | grep -E "^suite|^[✓✗]|heard:|SUMMARY|ERROR"
