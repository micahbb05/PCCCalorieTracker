#!/bin/bash
# Puts the food list on the server, where every app picks it up within about a day.
#   publish.sh <folder of downloads>   builds the list again first (see merge/README.md)
#   publish.sh                         sends CommonFoods.tsv as it is
set -euo pipefail
cd "$(dirname "$0")"
root="$(cd ../.. && pwd)"
list="$root/Calorie Tracker/Canopy/CommonFoods.tsv"
project=calorie-tracker-364e3
url="https://us-central1-$project.cloudfunctions.net/foodList"

# Higher than the server's and the last one built, or apps would ignore it.
live=$(curl -fsS -D - -o /dev/null "$url?version=0&format=2" 2>/dev/null | tr -d '\r' | awk 'tolower($1)=="x-food-list-version:"{print $2}' || true)
version=$(printf '%s\n' "$(date +%Y%m%d)01" "$(($(cat version.txt) + 1))" "$((${live:-0} + 1))" | sort -n | tail -1)
echo "$version" > version.txt
if [ $# -gt 0 ]; then
  python3 merge/build.py "$1" "$list"
else
  { echo "#v $version"; grep -v '^#v ' "$list"; } > "$list.new" && mv "$list.new" "$list"
fi
python3 check.py "$list"

mkdir -p "$root/functions/food-list"
gzip -9 -n -c "$list" > "$root/functions/food-list/foods.tsv.gz"
cd "$root/functions"
[ -d node_modules ] || npm ci
npm run build
# Only this function, so nothing else on the server changes.
firebase deploy --only functions:foodList --project "$project"

sent=$(curl -fsS --compressed "$url?version=0&format=2" | shasum -a 256 | cut -d' ' -f1)
[ "$sent" = "$(shasum -a 256 < "$list" | cut -d' ' -f1)" ] || { echo "The server isn't sending the new list." >&2; exit 1; }
echo "Version $version is live. Commit CommonFoods.tsv and version.txt."
