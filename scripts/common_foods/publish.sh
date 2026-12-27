#!/bin/bash
# Puts the whole food list on the server, which tells every app. One that misses it checks within about a day.
#   publish.sh <folder of downloads>   builds the list again first (see merge/README.md)
#   publish.sh                         sends CommonFoods.tsv as it is
set -euo pipefail
cd "$(dirname "$0")"
root="$(cd ../.. && pwd)"
list="$root/Calorie Tracker/Canopy/CommonFoods.tsv"

if [ $# -gt 0 ]; then python3 merge/build.py "$1" "$list"; fi
# Gives it a new version, keeps the foods the nightly review added, checks it and saves it in Firebase.
python3 nightly.py publish "$list"
echo "Commit CommonFoods.tsv and version.txt."
