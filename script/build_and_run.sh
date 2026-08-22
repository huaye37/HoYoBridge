#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="MacGameBridge"
PROCESS_NAME="MacGameBridge"
PRODUCT_NAME="MacGameBridge"
BUNDLE_ID="cn.yeutech.MacGameBridge"
MIN_SYSTEM_VERSION="15.0"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$PROCESS_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"

pkill -x "$PROCESS_NAME" >/dev/null 2>&1 || true

cd "$ROOT_DIR"
env -u PROTOC_PATH swift build --product "$PRODUCT_NAME"
BUILD_BINARY="$ROOT_DIR/.build/debug/$PRODUCT_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES/RuntimeAssets"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$APP_RESOURCES/THIRD_PARTY_NOTICES.md"
cp -R "$ROOT_DIR/LICENSES" "$APP_RESOURCES/LICENSES"

copy_verified_asset() {
  local source="$1"
  local destination_name="$2"
  local expected_size="$3"
  local expected_sha256="$4"

  test -f "$source"
  test "$(stat -f '%z' "$source")" = "$expected_size"
  test "$(shasum -a 256 "$source" | awk '{print $1}')" = "$expected_sha256"
  cp "$source" "$APP_RESOURCES/RuntimeAssets/$destination_name"
  test "$(stat -f '%z' "$APP_RESOURCES/RuntimeAssets/$destination_name")" = "$expected_size"
  test "$(shasum -a 256 "$APP_RESOURCES/RuntimeAssets/$destination_name" | awk '{print $1}')" = "$expected_sha256"
}

copy_verified_asset \
  "$ROOT_DIR/LocalRuntimes/Downloads/wine-crossover-11.0-1-osx64-signed.tar.xz" \
  "wine-crossover-11.0-1-osx64-signed.tar.xz" \
  "456021524" \
  "89fa7e90fb626523a90d5867a03c6be785d017176739c6320a3b86c7838c3a35"
copy_verified_asset \
  "$ROOT_DIR/LocalRuntimes/RuntimeAssets/dxmt-v0.80-builtin.tar.gz" \
  "dxmt-v0.80-builtin.tar.gz" \
  "18681669" \
  "8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d"
copy_verified_asset \
  "$ROOT_DIR/RuntimeAssets/GPTKCompatibility/gptk4-msaa-version.dll" \
  "gptk4-msaa-version.dll" \
  "178176" \
  "52ec7b00ef07d8f7db5cfcf0431fcc702d72af0b210fd312373594e4066530de"

STEAM_ASSET_ROOT="$ROOT_DIR/LocalRuntimes/Tools/YAAGL-ca78abc/sidecar/protonextras"
copy_verified_asset "$STEAM_ASSET_ROOT/steam64.exe" "steam64.exe" "111304" \
  "0424339444c54bf1f9fdbadf12e4e2c90ceef41d987fe573b93f5f2ebfd8a657"
copy_verified_asset "$STEAM_ASSET_ROOT/steam32.exe" "steam32.exe" "97904" \
  "d3b17fda25217165f5f5198ac179bb0645d4fcc61381bfeb0ba3c73ea029a433"
copy_verified_asset "$STEAM_ASSET_ROOT/lsteamclient64.dll" "lsteamclient64.dll" "5560872" \
  "af50ed0d952ef98d99d4d3ff67b4836b545c9403894430fca31969f9f630637b"
copy_verified_asset "$STEAM_ASSET_ROOT/lsteamclient32.dll" "lsteamclient32.dll" "4412824" \
  "608eece6672369db539211fd04eb95b9fb5ddd077e76aa87c28c04c25c1e2fe2"

DOWNLOADER_ROOT="$APP_RESOURCES/GameDownloader"
DOWNLOADER_UPSTREAM_SOURCE="$ROOT_DIR/LocalRuntimes/Tools/YAAGL-ca78abc"
DOWNLOADER_SITE_PACKAGES="$DOWNLOADER_UPSTREAM_SOURCE/.venv/lib/python3.11/site-packages"
VENV_PYTHON_TARGET="$(readlink "$DOWNLOADER_UPSTREAM_SOURCE/.venv/bin/python")"
PYTHON_SOURCE_ROOT="$(cd "$(dirname "$VENV_PYTHON_TARGET")/.." && pwd -P)"

test "$(shasum -a 256 "$PYTHON_SOURCE_ROOT/bin/python3.11" | awk '{print $1}')" = \
  "68100c5188b837802c7ae52398389d121b1c063ed244dec11649775b539c3a30"
mkdir -p \
  "$DOWNLOADER_ROOT/python-packages" \
  "$DOWNLOADER_ROOT/upstream/sophon_server" \
  "$DOWNLOADER_ROOT/upstream/hpatchz"
cp -R "$PYTHON_SOURCE_ROOT" "$DOWNLOADER_ROOT/python"
for package in \
  google \
  protobuf-6.31.1.dist-info \
  psutil \
  psutil-7.0.0.dist-info \
  zstandard \
  zstandard-0.23.0.dist-info \
  pycurl.cpython-311-darwin.so \
  pycurl-7.45.6.dist-info \
  curl
do
  cp -R "$DOWNLOADER_SITE_PACKAGES/$package" "$DOWNLOADER_ROOT/python-packages/"
done
cp "$ROOT_DIR/script/download_genshin_cn_full.py" "$DOWNLOADER_ROOT/"
cp \
  "$DOWNLOADER_UPSTREAM_SOURCE/sophon_server/sophon_api.py" \
  "$DOWNLOADER_UPSTREAM_SOURCE/sophon_server/manifest_pb2.py" \
  "$DOWNLOADER_UPSTREAM_SOURCE/sophon_server/manifest_ldiff_pb2.py" \
  "$DOWNLOADER_ROOT/upstream/sophon_server/"
cp "$DOWNLOADER_UPSTREAM_SOURCE/hpatchz/hpatchz" "$DOWNLOADER_ROOT/upstream/hpatchz/"
chmod +x \
  "$DOWNLOADER_ROOT/python/bin/python3.11" \
  "$DOWNLOADER_ROOT/download_genshin_cn_full.py" \
  "$DOWNLOADER_ROOT/upstream/hpatchz/hpatchz"
printf 'revision=ca78abc29c2fc236261d088c6907d28cab6e9476\n' \
  >"$DOWNLOADER_ROOT/upstream/.mgb-pinned-upstream"

test "$(shasum -a 256 "$DOWNLOADER_ROOT/python/bin/python3.11" | awk '{print $1}')" = \
  "68100c5188b837802c7ae52398389d121b1c063ed244dec11649775b539c3a30"
MGB_YAAGL_ROOT="$DOWNLOADER_ROOT/upstream" \
PYTHONNOUSERSITE=1 \
PYTHONDONTWRITEBYTECODE=1 \
PYTHONPATH="$DOWNLOADER_ROOT/python-packages" \
  "$DOWNLOADER_ROOT/python/bin/python3.11" -c \
  'import google.protobuf, psutil, pycurl, sys, zstandard; sys.path.insert(0, __import__("os").environ["MGB_YAAGL_ROOT"] + "/sophon_server"); import sophon_api; assert google.protobuf.__version__ == "6.31.1"; assert psutil.__version__ == "7.0.0"; assert zstandard.__version__ == "0.23.0"; assert sophon_api.HPATCHZ_APP.is_file()'

find "$DOWNLOADER_ROOT" -type d -name __pycache__ -prune -exec rm -rf {} +

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$PROCESS_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/codesign --force --deep --sign - "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$PROCESS_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    for _ in {1..20}; do
      if pgrep -x "$PROCESS_NAME" >/dev/null; then
        exit 0
      fi
      sleep 0.1
    done
    echo "$APP_NAME did not stay running" >&2
    exit 1
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
