#!/bin/zsh
# Replays every clip's transcript (runs/<clip>.<tag>.tsv) through Anthem and scores it.  Usage: score_all.sh <tag> [--kind full]
cd "$(dirname "$0")/../.."
tag=$1; shift
for tsv in tools/asr-lab/runs/*.$tag.tsv; do
  c=$(basename $tsv .$tag.tsv)
  env VC_SNAP=/tmp/none.png VC_LOCALE=te-IN VC_TRANSCRIPT=$tsv ${WINDOWS:+VC_TRANSCRIPT_WINDOWS=1} .build/debug/Anthem 2>/dev/null | grep -E "^shown" > tools/asr-lab/runs/$c.$tag.shown
  (cd tools/asr-lab && python3 -I score.py $c runs/$c.$tag.shown "$@")
done
