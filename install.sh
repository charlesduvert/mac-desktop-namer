#!/bin/bash
# Bureaux : nommer ses bureaux macOS et passer de l'un à l'autre.
# Compile Sources/Bureaux.swift avec les outils Apple. Aucun téléchargement, aucun accès réseau.
#   Installer    : ./install.sh
#   Désinstaller : ./install.sh --uninstall   (ou --desinstaller)
set -euo pipefail

# Messages en français si le système est en français, anglais sinon.
case "$(defaults read -g AppleLanguages 2>/dev/null | sed -n 2p)" in *fr*) FR=1 ;; *) FR=0 ;; esac
say() { if [ "$FR" = 1 ]; then echo "$1"; else echo "$2"; fi; }

cd "$(dirname "$0")"
APP="$HOME/Applications/Bureaux.app"
ID="io.github.charlesduvert.bureaux"
OLD_ID="local.bureaux" # identifiant des premières versions

if [ "${1:-}" = "--uninstall" ] || [ "${1:-}" = "--desinstaller" ]; then
  pkill -x Bureaux || true
  rm -rf "$APP"
  for id in "$ID" "$OLD_ID"; do
    defaults delete "$id" 2>/dev/null || true
    tccutil reset Accessibility "$id" >/dev/null 2>&1 || true
  done
  say "Bureaux est désinstallé." "Bureaux has been uninstalled."
  exit 0
fi

if ! xcode-select -p >/dev/null 2>&1; then
  say "Il manque les outils de développement Apple. Accepte la fenêtre qui s'ouvre,
attends la fin de l'installation, puis relance ce script." \
      "Apple's Command Line Tools are missing. Accept the window that opens,
wait for the installation to finish, then run this script again."
  xcode-select --install || true
  exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Compilation..." "Building..."
xcrun swiftc -O -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos13.0" Sources/Bureaux.swift -o "$TMP/Bureaux"

pkill -x Bureaux || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$TMP/Bureaux" "$APP/Contents/MacOS/Bureaux"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>Bureaux</string>
<key>CFBundleExecutable</key><string>Bureaux</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"

# Reprend les noms enregistrés sous l'ancien identifiant.
if defaults read "$OLD_ID" noms >/dev/null 2>&1 && ! defaults read "$ID" noms >/dev/null 2>&1; then
  defaults export "$OLD_ID" - | defaults import "$ID" -
  defaults delete "$OLD_ID" 2>/dev/null || true
  tccutil reset Accessibility "$OLD_ID" >/dev/null 2>&1 || true
fi

# Une recompilation change la signature : on remet l'autorisation à zéro pour que macOS la redemande.
tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true
open "$APP"
say "C'est prêt : le nom du bureau actuel apparaît dans la barre des menus." \
    "Done: the current desktop name now appears in the menu bar."
