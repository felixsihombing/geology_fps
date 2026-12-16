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
git rev-parse --abbrev-ref "@{u}" >/dev/null 2>&1 && git pull --rebase --quiet   # branches without upstream skip this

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

# Web (Felix 12-16, batch 2): map data as resource packs beside index.html. index.pck holds
# only the menu, Tutorial, tools, Observe and Stereonet; Game.change_scene downloads
# data/packs/<map>.pck (or <map>_lossy.pck with WebP textures, Options > Graphics
# "Web textures: Fast download") and mounts it (scripts/web_data.gd).
echo "Exporting map packs ..."
mkdir -p data/packs
"$GODOT_BIN" --headless --path "$GODOT_PROJECT" --export-pack "Web Pack Karang Sambung" "$REPO/data/packs/karang_sambung.pck" >>"$LOG" 2>&1 \
  || { tail -20 "$LOG"; echo "Pack export failed (log: $LOG)"; exit 1; }
# The lossy variant is exported from a temporary copy of the project whose tree / grass
# textures are set to Lossy (WebP, quality 0.75, mipmaps), so the real project is not touched.
LOSSY="$(mktemp -d -t gfps_lossy)"
rsync -a --exclude ".godot" --exclude "*.kmz" --exclude "maps/karang_sambung/outcrops" --exclude "Scaniverse" \
  --exclude "GeoVis3D_Examples" --exclude "Original Asset (compressed)" --exclude "*.tgz" "$GODOT_PROJECT/" "$LOSSY/"
for f in "$LOSSY"/assets/cobden/**/*.png.import(N); do
  perl -pi -e 's/^compress\/mode=\d+/compress\/mode=1/; s/^compress\/lossy_quality=.*/compress\/lossy_quality=0.75/; s/^mipmaps\/generate=false/mipmaps\/generate=true/' "$f"
done
"$GODOT_BIN" --headless --path "$LOSSY" --import >>"$LOG" 2>&1 || true
"$GODOT_BIN" --headless --path "$LOSSY" --export-pack "Web Pack Karang Sambung" "$REPO/data/packs/karang_sambung_lossy.pck" >>"$LOG" 2>&1 \
  || { tail -20 "$LOG"; echo "Lossy pack export failed (log: $LOG)"; exit 1; }
rm -rf "$LOSSY"

# Web (Felix 12-16): the photogrammetry KMZs are not in index.pck (the Web preset excludes
# them). They go next to index.html under data/, same paths as in res://, and the game
# downloads each one when needed (scripts/web_data.gd). data/manifest.json lists sizes.
echo "Copying photogrammetry to data/ ..."
mkdir -p "data/Karang Sambung" "data/maps/karang_sambung/outcrops"
rsync -a --delete "$GODOT_PROJECT/maps/karang_sambung/outcrops/" "data/maps/karang_sambung/outcrops/" --include="*.kmz" --exclude="*"
rsync -a "$GODOT_PROJECT/Karang Sambung/T 3.2.kmz" "data/Karang Sambung/T 3.2.kmz"
# Low-res first (Options > Graphics): copies of the outcrops with textures <= 256 px.
"$GODOT_BIN" --headless -s "$REPO/tools/make_low_kmz.gd" -- "$GODOT_PROJECT/maps/karang_sambung/outcrops" \
  "$REPO/data/maps/karang_sambung/outcrops_low" >>"$LOG" 2>&1 || { tail -20 "$LOG"; echo "Low-res outcrops failed"; exit 1; }
{
  echo "{\"files\": {"
  first=1
  for f in data/**/*(.N); do
    [[ "$f" == data/manifest.json ]] && continue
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
  git push origin "$(git branch --show-current)"
  echo "Pushed. GitHub Pages updates in a minute or two."
else
  echo "Not pushed. Push from VS Code, or rerun with --push."
fi
