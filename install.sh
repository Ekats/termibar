#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_DIR="$SCRIPT_DIR/plugin"
PACKAGE_DIR="$SCRIPT_DIR/package"
# Distros name and place qtpaths differently (Arch keeps it out of PATH)
QTPATHS=""
for c in qtpaths6 qtpaths-qt6 /usr/lib/qt6/bin/qtpaths6 /usr/lib64/qt6/bin/qtpaths6; do
    if command -v "$c" >/dev/null 2>&1; then QTPATHS="$c"; break; fi
done
if [ -z "$QTPATHS" ]; then
    echo "error: qtpaths6 not found — install the Qt 6 base package (qt6-base / qt6-qtbase-devel)" >&2
    exit 1
fi
QML_DEST="$("$QTPATHS" --query QT_INSTALL_QML)/org/termibar"
PLASMOID_ID="com.github.ekats.termibar"

echo "==> Building plugin..."
cd "$PLUGIN_DIR"
cmake -B build -DCMAKE_BUILD_TYPE=Release -Wno-dev
cmake --build build --parallel

echo "==> Installing QML plugin (needs sudo)..."
sudo mkdir -p "$QML_DEST"
# install unlinks before writing; cp would overwrite the .so in place under a
# running plasmashell that has it mapped, crashing it with SIGBUS
sudo install -m644 build/org/termibar/libtermibarplugin.so "$QML_DEST/"
sudo install -m644 build/org/termibar/qmldir "$QML_DEST/"
sudo install -m644 build/org/termibar/termibarplugin.qmltypes "$QML_DEST/"

echo "==> Installing plasmoid..."
rm -rf "$HOME/.local/share/plasma/plasmoids/$PLASMOID_ID"
kpackagetool6 -t Plasma/Applet -i "$PACKAGE_DIR"

echo "==> Restarting plasmashell..."
PSPID=$(pgrep -x plasmashell || true)
kquitapp6 plasmashell 2>/dev/null || true
sleep 3
if [ -n "$PSPID" ]; then
    # Both exit non-zero once plasmashell is already gone, which is the normal
    # case after kquitapp6 — without `|| true` set -e would abort the script
    # before the restart below.
    pkill -KILL -P "$PSPID" 2>/dev/null || true
    kill -9 "$PSPID" 2>/dev/null || true
fi
sleep 0.5
systemctl --user start plasma-plasmashell.service

echo "==> Done. Add 'Termibar' from the widget picker."
