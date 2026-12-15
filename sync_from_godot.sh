#!/bin/zsh
# Rebuild the browser version from the Godot project and commit it here.
#
#   ./sync_from_godot.sh           export + commit (you push in GitHub Desktop)
#   ./sync_from_godot.sh --push    export + commit + push to GitHub
#
# The Godot project's "Web" preset decides what goes into index.pck,
# including the extra data in its include filter ("Karang Sambung/T 3.2.kmz").
set -euo pipefail

GODOT_PROJECT="${GODOT_PROJECT:-$HOME/Godot/GeologyFPS}"
GODOT_BIN="${GODOT_BIN:-/Applications/Godot.app/Contents/MacOS/Godot}"
REPO="$(cd "$(dirname "$0")" && pwd)"
PUSH=0
[[ "${1:-}" == "--push" ]] && PUSH=1

# macOS has no working /usr/bin/git without Xcode tools: use GitHub Desktop's.
if ! git --version >/dev/null 2>&1; then
  GD="/Applications/GitHub Desktop.app/Contents/Resources/app/git"
  export PATH="$GD/bin:$GD/libexec/git-core:$PATH" GIT_EXEC_PATH="$GD/libexec/git-core"
fi

cd "$REPO"
BUILD_FILES=(index.html index.js index.wasm index.pck index.png index.icon.png
             index.apple-touch-icon.png index.audio.worklet.js index.audio.position.worklet.js)

if [[ -n "$(git status --porcelain -- . ':!index.*' ':!.DS_Store')" ]]; then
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

git add -- "${BUILD_FILES[@]}"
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
  echo "Not pushed. Push from GitHub Desktop, or rerun with --push."
fi
