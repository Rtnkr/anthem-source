#!/bin/zsh
# Packs models/anthem-te into anthem-te-1.zip for the "Download Telugu model" button (TeluguASR.downloadURL).
# Upload:  gh release create telugu-model-1 models/anthem-te-1.zip -R Rtnkr/anthem -t "Telugu speech model 1" -n "On-device Telugu model for Anthem (IndicConformer, MIT)."
set -e
cd "$(dirname "$0")/models"
rm -f anthem-te-1.zip
ditto -c -k --keepParent anthem-te anthem-te-1.zip
ls -la anthem-te-1.zip
