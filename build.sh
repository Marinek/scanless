#!/bin/bash
# Baut Scanless.app in diesem Ordner. Braucht Xcode: Den Command Line Tools fehlt
# das Makro-Plugin für SwiftUIs @State ("SwiftUIMacros not found").
set -euo pipefail
cd "$(dirname "$0")"

# Xcode verwenden, auch wenn xcode-select auf die Command Line Tools zeigt.
# Ein selbst gesetztes DEVELOPER_DIR hat Vorrang.
if [ -z "${DEVELOPER_DIR:-}" ]; then
    for DIR in "$(xcode-select -p 2>/dev/null || true)" \
               /Applications/Xcode.app/Contents/Developer \
               "$HOME/Applications/Xcode.app/Contents/Developer" \
               /Applications/Xcode-beta.app/Contents/Developer; do
        if [ -d "$DIR/Platforms/MacOSX.platform" ]; then
            export DEVELOPER_DIR="$DIR"
            break
        fi
    done
fi
if [ ! -d "${DEVELOPER_DIR:-}/Platforms/MacOSX.platform" ]; then
    echo "Xcode nicht gefunden. Bitte aus dem App Store installieren und einmal öffnen." >&2
    echo "Liegt es woanders: DEVELOPER_DIR=/Pfad/zu/Xcode.app/Contents/Developer ./build.sh" >&2
    exit 1
fi
echo "Baue mit $DEVELOPER_DIR"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/ScanStapel"
APP="Scanless.app"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Scanless"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Version aus dem Git-Tag: genau auf v0.2 gebaut „0.2“, drei Commits später „0.2-3-gabc1234“,
# mit nicht committeten Änderungen dazu „-dirty“. Der Release-Workflow gibt VERSION selbst vor.
# Ohne Tag oder Git gilt der Wert aus Resources/Info.plist.
if [ -z "${VERSION:-}" ]; then
    VERSION="$(git describe --tags --match 'v[0-9]*' --dirty 2>/dev/null || true)"
    VERSION="${VERSION#v}"
fi
if [ -n "${VERSION:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi
if [ -n "${BUILD_NUMBER:-}" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
fi
codesign --force --sign - "$APP"

echo "Fertig: $PWD/$APP"
echo "Starten mit: open $APP"
