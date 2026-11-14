#!/bin/zsh
# Packs models/euthus-te into euthus-te-1.zip for the "Download Telugu model" button (TeluguASR.downloadURL).
# Upload:  gh release create telugu-model-1 models/euthus-te-1.zip -R Rtnkr/euthus -t "Telugu speech model 1" -n "On-device Telugu model for Euthus (IndicConformer, MIT)."
set -e
cd "$(dirname "$0")/models"
rm -f euthus-te-1.zip
ditto -c -k --keepParent euthus-te euthus-te-1.zip
ls -la euthus-te-1.zip
