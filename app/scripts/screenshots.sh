#!/bin/bash
# Regenerates the website screenshots from the real app running in --demo mode (sample data only).
#   ./scripts/build.sh && ./scripts/screenshots.sh
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$(pwd)/dist/Git Manager.app"
ROOT_OUT="$(cd ../web/assets && pwd)/screens"
LIST="$(mktemp -d)/windows.swift"
cat > "$LIST" <<'EOF'
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in list where (w[kCGWindowOwnerName as String] as? String) == "Git Manager" && (w[kCGWindowLayer as String] as? Int) == 0 {
  print("\(w[kCGWindowNumber as String]!)\t\(w[kCGWindowName as String] as? String ?? "")")
}
EOF

CROP="$(dirname "$LIST")/crop.swift"
cat > "$CROP" <<'SWIFT'
import AppKit
// crop.swift <file> <topPixels>: removes rows from the top of a PNG.
let path = CommandLine.arguments[1], top = Int(CommandLine.arguments[2])!
let src = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: path)))!.cgImage!
let out = src.cropping(to: CGRect(x: 0, y: top, width: src.width, height: src.height - top))!
try! NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
SWIFT

# screen name → window title to capture
shoot() {
  local screen="$1" title="$2" file="$3"
  pkill -x GitManager 2>/dev/null || true; sleep 1
  open -n "$APP" --args --demo --demo-screen "$screen" --demo-appearance "$LOOK"
  sleep 5
  # Bring the app to the front so windows are captured focused (coloured traffic lights).
  osascript -e 'tell application id "app.gitmanager.mac" to activate' >/dev/null 2>&1 || true
  sleep 1
  local id
  id=$(swift "$LIST" | awk -F'\t' -v t="$title" '$2 == t { print $1; exit }')
  [[ -n "$id" ]] || { echo "No window \"$title\" for $screen" >&2; return 1; }
  screencapture -x -o -l "$id" "$OUT/$file"
  if [[ "${4:-}" == "notitle" ]]; then
    # Trim the title bar (28pt) so the menu looks like the real dropdown.
    swift "$CROP" "$OUT/$file" 56
  fi
  if (( $(sips -g pixelWidth "$OUT/$file" | awk '/pixelWidth/ {print $2}') > 1600 )); then
    sips -Z 1600 "$OUT/$file" >/dev/null
  fi
  echo "Saved $file"
}

# The app has one look (black mono), so there is one set of screenshots.
for LOOK in dark; do
  OUT="$ROOT_OUT"
  mkdir -p "$OUT"
  shoot main    "Git Manager"            main.png
  shoot gitlab  "Git Manager"            gitlab.png
  shoot menu    "Menu"                   menu.png notitle
  shoot confirm "Change Default Account" confirm.png
  shoot clone   "Clone Repository"       clone.png
  shoot fix     "Git Manager"            fix.png
  shoot welcome "Git Manager"            welcome.png
  shoot add     "Git Manager"            add.png
done
pkill -x GitManager 2>/dev/null || true
