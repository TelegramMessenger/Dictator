#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
# Prefer a full Xcode over CommandLineTools when one is installed: actool and
# the Icon Composer icon need it, and a CLT-only selection breaks actool.
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ] && [ "$(xcode-select -p 2>/dev/null || true)" != "/Applications/Xcode.app/Contents/Developer" ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
IDENTITY="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | grep -v CSSMERR | sed -n 's/.*"\(Apple Development: .*\)"/\1/p' | head -n 1)}"
IDENTITY="${IDENTITY:--}"
CONFIG="${HARNESS_BUILD:-release}"
# DICTATOR_ARCHS="arm64 x86_64" builds a universal binary (one slice per arch,
# merged with lipo). Unset builds the native arch only, as before.
NATIVE_ARCH="$(uname -m)"
ARCHS="${DICTATOR_ARCHS:-$NATIVE_ARCH}"
if [ "$ARCHS" = "$NATIVE_ARCH" ] && [ "$(echo $ARCHS | wc -w | tr -d ' ')" = "1" ]; then
  swift build -c "$CONFIG"
  BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
else
  BIN_DIR="$(pwd)/.build/universal-$CONFIG"
  rm -rf "$BIN_DIR"
  mkdir -p "$BIN_DIR"
  FIRST_BIN=""
  for arch in $ARCHS; do
    swift build -c "$CONFIG" --arch "$arch" --scratch-path ".build/$arch"
    arch_bin="$(swift build -c "$CONFIG" --arch "$arch" --scratch-path ".build/$arch" --show-bin-path)"
    if [ -z "$FIRST_BIN" ]; then FIRST_BIN="$arch_bin"; fi
    for exe in AgentHarnessApp agent-harness dictator LoomCompileService; do
      if [ -f "$BIN_DIR/$exe" ]; then
        lipo -create "$BIN_DIR/$exe" "$arch_bin/$exe" -output "$BIN_DIR/$exe.merged"
        mv "$BIN_DIR/$exe.merged" "$BIN_DIR/$exe"
      else
        cp "$arch_bin/$exe" "$BIN_DIR/$exe"
      fi
    done
  done
  for bundle in "$FIRST_BIN"/*.bundle; do
    [ -e "$bundle" ] || continue
    cp -R "$bundle" "$BIN_DIR/$(basename "$bundle")"
  done
fi
mkdir -p bin
for bundle in "$BIN_DIR"/*.bundle; do
  rm -rf "bin/$(basename "$bundle")"
  cp -R "$bundle" "bin/$(basename "$bundle")"
done
COMPILER_DIR="${DICTATOR_COMPILER_DIR:-../../Telegram-Mac/LoomCompileService}"
embed_compiler() {
  local service="$1/Contents/XPCServices/LoomCompileService.xpc"
  mkdir -p "$service/Contents/MacOS"
  cp "$BIN_DIR/LoomCompileService" "$service/Contents/MacOS/"
  mkdir -p "$service/Contents/Resources"
  for resources in LoomTelegram_LoomTelegram Loom_LoomCompiler; do
    [ -d "$BIN_DIR/$resources.bundle" ] || { echo "Missing $resources.bundle for LoomCompileService" >&2; exit 1; }
    rm -rf "$service/Contents/Resources/$resources.bundle"
    cp -R "$BIN_DIR/$resources.bundle" "$service/Contents/Resources/"
  done
  sed -e 's/$(EXECUTABLE_NAME)/LoomCompileService/g' -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/org.telegram.Dictator.LoomCompile/g' \
      -e 's/$(PRODUCT_NAME)/LoomCompileService/g' -e 's/$(MACOSX_DEPLOYMENT_TARGET)/14.0/g' \
      "$COMPILER_DIR/Info.plist" > "$service/Contents/Info.plist"
  codesign --force --sign "$IDENTITY" --options runtime --entitlements "$COMPILER_DIR/LoomCompileService.entitlements" "$service"
}
scripts/golden-decoder.sh
GOLDEN_DECODER="${GOLDEN_DECODER_CACHE:-.build/golden-zstd-1.5.7}"
GOLDEN_BUILD="${CI_PIPELINE_IID:-1}"
if [ -n "${DICTATOR_GOLDEN_CATALOG:-}" ]; then
  GOLDEN_BUILD=$(plutil -extract build raw -expect string "$DICTATOR_GOLDEN_CATALOG")
  [[ "$GOLDEN_BUILD" =~ ^[0-9]{1,20}$ ]] || { echo "Invalid Dictator build in $DICTATOR_GOLDEN_CATALOG" >&2; exit 1; }
fi
embed_golden_decoder() {
  local bundle="$1"
  mkdir -p "$bundle/Contents/Helpers" "$bundle/Contents/Resources"
  cp "$GOLDEN_DECODER/dictator-unzstd" "$bundle/Contents/Helpers/"
  local catalog="$bundle/Contents/Resources/golden-layers.json"
  if [ -n "${DICTATOR_GOLDEN_CATALOG:-}" ]; then
    cp "$DICTATOR_GOLDEN_CATALOG" "$catalog"
  else
    rm -f "$catalog"
  fi
  cp "$GOLDEN_DECODER/LICENSE" "$bundle/Contents/Resources/zstd-LICENSE"
  codesign --force --sign "$IDENTITY" --options runtime "$bundle/Contents/Helpers/dictator-unzstd"
}
embed_google_client() {
  local destination="$1/Contents/Resources/google-oauth.json"
  if [ -n "${DICTATOR_GOOGLE_OAUTH_CLIENT_FILE:-}" ]; then
    python3 - "$DICTATOR_GOOGLE_OAUTH_CLIENT_FILE" "$destination" <<'PYTHON'
import json
import sys

with open(sys.argv[1]) as source:
    client = json.load(source).get("installed", {})
if not isinstance(client.get("client_id"), str) or not client["client_id"].endswith(".apps.googleusercontent.com"):
    sys.exit("Expected a Google desktop OAuth client in DICTATOR_GOOGLE_OAUTH_CLIENT_FILE.")
if not isinstance(client.get("client_secret"), str) or not client["client_secret"].strip():
    sys.exit("The Google desktop OAuth client is missing its client_secret.")
with open(sys.argv[2], "w") as destination:
    json.dump({key: client[key] for key in ("client_id", "client_secret")}, destination)
PYTHON
  else
    rm -f "$destination"
  fi
}
copy_usage_strings() {
  local destination="$1" localization language
  for localization in Sources/AgentHarnessApp/Resources/*.lproj; do
    language="$(basename "$localization")"
    if [ -f "$localization/InfoPlist.strings" ]; then
      mkdir -p "$destination/Contents/Resources/$language"
      cp "$localization/InfoPlist.strings" "$destination/Contents/Resources/$language/InfoPlist.strings"
    fi
  done
}
CLI_WORK="$(mktemp -d "$PWD/bin/.cli-build.XXXXXX")"
trap 'rm -rf "$CLI_WORK"' EXIT
CLI="$CLI_WORK/AgentHarnessCLI.app"
DOCS="$CLI_WORK/docs"
mkdir "$DOCS"
mkdir -p "$CLI/Contents/MacOS"
cp "$BIN_DIR/agent-harness" "$CLI/Contents/MacOS/agent-harness"
plutil -create xml1 "$CLI/Contents/Info.plist"
plutil -insert CFBundleExecutable -string agent-harness "$CLI/Contents/Info.plist"
plutil -insert CFBundleIdentifier -string org.telegram.agent-harness "$CLI/Contents/Info.plist"
plutil -insert CFBundlePackageType -string APPL "$CLI/Contents/Info.plist"
plutil -insert CFBundleVersion -string "$GOLDEN_BUILD" "$CLI/Contents/Info.plist"
plutil -insert DictatorGoldenChannel -string "${HARNESS_FEED:-beta}" "$CLI/Contents/Info.plist"
for key in NSCalendarsFullAccessUsageDescription NSRemindersFullAccessUsageDescription NSContactsUsageDescription NSAppleEventsUsageDescription; do
  plutil -insert "$key" -string "$(plutil -extract "$key" raw App/Info.plist)" "$CLI/Contents/Info.plist"
done
embed_compiler "$CLI"
embed_golden_decoder "$CLI"
CATALOG="Packages/LocalAgent/Sources/LocalAgent/Resources/telegram-tools.json"
[ -f "$CATALOG" ] || CATALOG="Resources/telegram-tools.json"
cp "$CATALOG" bin/telegram-tools.json
rm -rf bin/plugins
cp -R plugins bin/plugins
AGENT_DESKTOP="third-party/agent-desktop"
rust_target() {
  case "$1" in
    arm64) echo aarch64-apple-darwin ;;
    x86_64) echo x86_64-apple-darwin ;;
    *) echo "unsupported DICTATOR_ARCHS entry: $1" >&2; exit 1 ;;
  esac
}
if [ -f "$AGENT_DESKTOP/Cargo.toml" ]; then
  export PATH="$HOME/.cargo/bin:$PATH"
  export CARGO_TARGET_DIR="$(pwd)/.build/agent-desktop"
  TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$AGENT_DESKTOP/rust-toolchain.toml")"
  rustup toolchain install "$TOOLCHAIN" --profile minimal --no-self-update >/dev/null
  if [ "$ARCHS" = "$NATIVE_ARCH" ]; then
    (cd "$AGENT_DESKTOP" && cargo "+$TOOLCHAIN" build --locked --release -p agent-desktop && cargo "+$TOOLCHAIN" build --locked --release -p agent-desktop-macos --bin agent-desktop-macos-helper)
    AGENT_DESKTOP_BIN="$CARGO_TARGET_DIR/release"
  else
    AGENT_DESKTOP_BIN="$CARGO_TARGET_DIR/universal"
    mkdir -p "$AGENT_DESKTOP_BIN"
    for arch in $ARCHS; do
      target="$(rust_target "$arch")"
      rustup "+$TOOLCHAIN" target add "$target" >/dev/null
      (cd "$AGENT_DESKTOP" && cargo "+$TOOLCHAIN" build --locked --release --target "$target" -p agent-desktop && cargo "+$TOOLCHAIN" build --locked --release --target "$target" -p agent-desktop-macos --bin agent-desktop-macos-helper)
      for name in agent-desktop agent-desktop-macos-helper; do
        slice="$CARGO_TARGET_DIR/$target/release/$name"
        if [ -f "$AGENT_DESKTOP_BIN/$name" ]; then
          lipo -create "$AGENT_DESKTOP_BIN/$name" "$slice" -output "$AGENT_DESKTOP_BIN/$name.merged"
          mv "$AGENT_DESKTOP_BIN/$name.merged" "$AGENT_DESKTOP_BIN/$name"
        else
          cp "$slice" "$AGENT_DESKTOP_BIN/$name"
        fi
      done
    done
  fi
  AGENT_DESKTOP_LICENSE="$AGENT_DESKTOP/LICENSE"
elif [ -f Resources/agent-desktop/agent-desktop ]; then
  AGENT_DESKTOP_BIN="Resources/agent-desktop"
  AGENT_DESKTOP_LICENSE="Resources/agent-desktop/LICENSE"
  if [ "$ARCHS" != "$NATIVE_ARCH" ]; then
    for name in agent-desktop agent-desktop-macos-helper; do
      info="$(lipo -info "$AGENT_DESKTOP_BIN/$name" 2>/dev/null || true)"
      for arch in $ARCHS; do
        case "$info" in *"$arch"*) ;; *) echo "prebuilt $name is not universal ($info); build agent-desktop from source for DICTATOR_ARCHS='$ARCHS'" >&2; exit 1 ;; esac
      done
    done
  fi
else
  echo "agent-desktop is missing: run git submodule update --init -- third-party/agent-desktop in $(pwd), or git submodule update --init --recursive -- tools/agent-harness in Telegram" >&2
  exit 1
fi
for name in agent-desktop agent-desktop-macos-helper; do
  cp "$AGENT_DESKTOP_BIN/$name" "bin/$name.new"
  codesign --force --sign "$IDENTITY" --options runtime "bin/$name.new"
  mv -f "bin/$name.new" "bin/$name"
done
cp "$AGENT_DESKTOP_LICENSE" bin/agent-desktop-LICENSE
mkdir -p "$CLI/Contents/Resources"
embed_google_client "$CLI"
copy_usage_strings "$CLI"
for bundle in "$BIN_DIR"/*.bundle; do
  cp -R "$bundle" "$CLI/Contents/Resources/"
done
cp bin/telegram-tools.json "$CLI/Contents/Resources/"
cp -R plugins "$CLI/Contents/Resources/plugins"
cp bin/agent-desktop bin/agent-desktop-macos-helper "$CLI/Contents/MacOS/"
codesign --force --sign "$IDENTITY" --identifier org.telegram.agent-harness --options runtime --entitlements AgentHarness.entitlements "$CLI"
swift scripts/publish-cli-bundle.swift "$CLI" bin/AgentHarnessCLI.app
ln -sfn AgentHarnessCLI.app/Contents/MacOS/agent-harness bin/agent-harness
APP="bin/Dictator.app"
STAGED="bin/.Dictator.app"
rm -rf "$STAGED"
mkdir -p "$STAGED/Contents/MacOS" "$STAGED/Contents/Resources"
embed_google_client "$STAGED"
cp App/Info.plist "$STAGED/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$GOLDEN_BUILD" "$STAGED/Contents/Info.plist"
embed_compiler "$STAGED"
embed_golden_decoder "$STAGED"
plutil -insert DictatorGoldenChannel -string "${HARNESS_FEED:-beta}" "$STAGED/Contents/Info.plist"
COMMIT="$(git rev-parse --short=9 HEAD 2>/dev/null || true)"
if [ -n "$COMMIT" ] && [ -n "$(git status --porcelain --untracked-files=no 2>/dev/null)$(git -C ../.. status --porcelain --untracked-files=no -- packages 2>/dev/null)" ]; then
  COMMIT="$COMMIT+"
fi
/usr/libexec/PlistBuddy -c "Add :DictatorCommit string ${COMMIT:-unknown}" -c "Add :DictatorBuilt string $(date -u +%Y-%m-%dT%H:%M:%SZ)" -c "Add :DictatorConfiguration string $CONFIG" "$STAGED/Contents/Info.plist"
xcrun actool "$PWD/App/Teleharness.icon" \
  --compile "$PWD/$STAGED/Contents/Resources" \
  --platform macosx \
  --target-device mac \
  --minimum-deployment-target 14.0 \
  --app-icon Teleharness \
  --output-partial-info-plist "$DOCS/AppIcon-Info.plist" \
  --standalone-icon-behavior all \
  --output-format human-readable-text \
  --warnings --errors
ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ -x "$ICTOOL" ]; then
  for style in Light Dark; do
    MONO="$PWD/$STAGED/Contents/Resources/AppIconMono$style.png"
    "$ICTOOL" "$PWD/App/Teleharness.icon" --export-image --output-file "$MONO" --platform macOS --rendition "Clear$style" --width 256 --height 256 --scale 2 >/dev/null 2>&1 || rm -f "$MONO"
  done
fi
cp "$BIN_DIR/AgentHarnessApp" "$STAGED/Contents/MacOS/Dictator"
mkdir -p "$STAGED/Contents/Helpers"
cp "$BIN_DIR/dictator" "$STAGED/Contents/Helpers/dictator"
codesign --force --sign "$IDENTITY" --identifier org.telegram.agent-harness.setup --options runtime "$STAGED/Contents/Helpers/dictator"
for bundle in "$BIN_DIR"/*.bundle; do
  cp -R "$bundle" "$STAGED/Contents/Resources/$(basename "$bundle")"
done
copy_usage_strings "$STAGED"
cp bin/telegram-tools.json "$STAGED/Contents/Resources/telegram-tools.json"
cp -R plugins "$STAGED/Contents/Resources/plugins"
cp bin/agent-desktop bin/agent-desktop-macos-helper "$STAGED/Contents/MacOS/"
mkdir -p "$STAGED/Contents/Resources/agent-desktop"
cp bin/agent-desktop-LICENSE "$STAGED/Contents/Resources/agent-desktop/LICENSE"
mkdir -p "$STAGED/Contents/Resources/hex"
cp App/Licenses/hex-LICENSE "$STAGED/Contents/Resources/hex/LICENSE"
mkdir -p "$STAGED/Contents/Resources/Duck"
cp App/Duck/duck.rig.xz "$STAGED/Contents/Resources/Duck/duck.rig.xz"
UPDATE_KEY="${TELEHARNESS_UPDATE_KEY:-../../Resources/keys/dsa_pub.pem}"
if [ -f "$UPDATE_KEY" ]; then
  cp "$UPDATE_KEY" "$STAGED/Contents/Resources/dsa_pub.pem"
fi
UPDATE_ED_KEY="${TELEHARNESS_UPDATE_ED_KEY:-../../Resources/keys/ed25519_pub.txt}"
if [ -f "$UPDATE_ED_KEY" ]; then
  cp "$UPDATE_ED_KEY" "$STAGED/Contents/Resources/ed25519_pub.txt"
fi
codesign --force --sign "$IDENTITY" --options runtime --entitlements App/AgentHarnessApp.entitlements "$STAGED"
rm -rf "$APP"
mv "$STAGED" "$APP"
echo "built $(pwd)/bin/agent-harness and $(pwd)/$APP (signed with ${IDENTITY})"
