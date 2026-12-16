#!/bin/zsh
# Rebuild the browser version from the Godot project and commit it here.
#
#   ./sync_from_godot.sh           export + commit (you push from VS Code)
#   ./sync_from_godot.sh --push    export + commit + push to GitHub
#
# Photogrammetry KMZs are copied to data/ (downloaded by the game on demand).
#
# The Godot project's "Web" preset decides what goes into index.pck (map data in its
# include filter; the KMZs are in its exclude filter and go to data/ instead).
set -euo pipefail

GODOT_PROJECT="${GODOT_PROJECT:-$HOME/Godot/GeologyFPS}"
GODOT_BIN="${GODOT_BIN:-/Applications/Godot.app/Contents/MacOS/Godot}"
REPO="$(cd "$(dirname "$0")" && pwd)"
PUSH=0
[[ "${1:-}" == "--push" ]] && PUSH=1

# Use the micromamba git (same as VS Code's git.path); /usr/bin/git needs Xcode tools.
# Pushes go over SSH (remote git@github.com:...), like the Anthracite repo.
export PATH="$HOME/micromamba/bin:$PATH"

cd "$REPO"
BUILD_FILES=(index.html index.js index.wasm index.pck index.png index.icon.png
             index.apple-touch-icon.png index.audio.worklet.js index.audio.position.worklet.js)

if [[ -n "$(git status --porcelain -- . ':!index.*' ':!data' ':!.DS_Store')" ]]; then
  echo "The repo has uncommitted changes besides the build files. Commit or discard them first."
  git status --short
  exit 1
fi
git pull --rebase --quiet

echo "Exporting Web build from $GODOT_PROJECT ..."
LOG="$(mktemp -t godot_web_export)"
if ! "$GODOT_BIN" --headless --path "$GODOT_PROJECT" --export-release "Web" "$REPO/index.html" >"$LOG" 2>&1; then
  tail -30 "$LOG"; echo "Godot export failed (full log: $LOG)"; exit 1
fi
grep -q "ERROR" "$LOG" && { grep "ERROR" "$LOG"; echo "Export reported errors (log: $LOG)"; exit 1; }

for f in "${BUILD_FILES[@]}"; do
  [[ -f "$f" ]] || { echo "Missing $f after export"; exit 1; }
  size=$(stat -f %z "$f")
  (( size < 100*1024*1024 )) || { echo "$f is over GitHub's 100 MB limit ($size bytes)"; exit 1; }
done

# Web (Felix 12-16): the photogrammetry KMZs are not in index.pck (the Web preset excludes
# them). They go next to index.html under data/, same paths as in res://, and the game
# downloads each one when needed (scripts/web_data.gd). data/manifest.json lists sizes.
echo "Copying photogrammetry to data/ ..."
mkdir -p "data/Karang Sambung" "data/maps/karang_sambung/outcrops"
rsync -a --delete "$GODOT_PROJECT/maps/karang_sambung/outcrops/" "data/maps/karang_sambung/outcrops/" --include="*.kmz" --exclude="*"
rsync -a "$GODOT_PROJECT/Karang Sambung/T 3.2.kmz" "data/Karang Sambung/T 3.2.kmz"
{
  echo "{\"files\": {"
  first=1
  for f in "data/Karang Sambung/T 3.2.kmz" data/maps/karang_sambung/outcrops/*.kmz; do
    (( first )) || echo ","
    first=0
    printf "  \"%s\": %s" "${f#data/}" "$(stat -f %z "$f")"
  done
  echo ""
  echo "}}"
} > data/manifest.json

git add -- "${BUILD_FILES[@]}" data
if git diff --cached --quiet; then
  echo "Build is already up to date. Nothing to commit."
else
  git commit --quiet -m "Web build from Godot project, $(date '+%Y-%m-%d %H:%M')"
  echo "Committed: $(git log -1 --oneline)"
fi

if (( PUSH )); then
  git push origin main
  echo "Pushed. GitHub Pages updates in a minute or two."
else
  echo "Not pushed. Push from VS Code, or rerun with --push."
fi
