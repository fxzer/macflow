#!/bin/bash
# Build a locally signed MacFlow.app (Release by default; --fast uses Debug incremental build).
set -euo pipefail

cd "$(dirname "$0")"
project_root="$PWD"
app_output="$project_root/.build/local/MacFlow.app"
signing_identity="${MACFLOW_SIGNING_IDENTITY:-}"
build_config="${MACFLOW_BUILD_CONFIGURATION:-release}"
fast_mode="${MACFLOW_FAST_DEV:-0}"
install_target="${MACFLOW_INSTALL_APP:-}"
quit_running="${MACFLOW_QUIT_RUNNING:-0}"
open_after="${MACFLOW_OPEN_AFTER_INSTALL:-auto}"

usage() {
  cat <<'EOF'
Usage: bash ./build-app.sh [options]

Options:
  --fast             增量 Debug 构建，跳过重复校验并复用已签名 Sparkle（适合日常快速验证）
  --config <mode>    指定编译模式: debug | release（默认 release）
  --install [path]   打包后覆盖安装到指定位置（默认 /Applications/MacFlow.app）
  --quit             打包与替换前自动平滑退出正在运行的 MacFlow 进程
  --open             打包/安装完成后打开应用（与 --fast --install 同用时默认开启）
  --no-open          禁止完成后自动打开应用
  -h, --help         显示此帮助信息
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fast)
      fast_mode=1
      build_config="debug"
      shift
      ;;
    --config)
      [[ $# -ge 2 ]] || { echo "--config requires debug or release." >&2; exit 1; }
      build_config="$2"
      shift 2
      ;;
    --install)
      if [[ $# -ge 2 && "$2" != -* ]]; then
        install_target="$2"
        shift 2
      else
        install_target="/Applications/MacFlow.app"
        shift
      fi
      ;;
    --install=*)
      install_target="${1#--install=}"
      shift
      ;;
    --quit)
      quit_running=1
      shift
      ;;
    --open)
      open_after=1
      shift
      ;;
    --no-open)
      open_after=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

case "$build_config" in
  debug|release) ;;
  *)
    echo "Unsupported build configuration: $build_config (expected debug or release)." >&2
    exit 1
    ;;
esac

if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "MacFlow currently requires an Apple Silicon Mac." >&2
  exit 1
fi

identities_output="$(security find-identity -v -p codesigning)"
if [[ -z "$signing_identity" ]]; then
  dev_hashes="$(printf '%s\n' "$identities_output" | awk '/Apple Development:/ {print $2}')"
  dev_count="$(printf '%s\n' "$dev_hashes" | sed '/^$/d' | wc -l | tr -d ' ')"
  if [[ "$dev_count" -eq 1 ]]; then
    signing_identity="$(printf '%s\n' "$dev_hashes" | sed '/^$/d')"
  else
    echo "Set MACFLOW_SIGNING_IDENTITY to your Apple Development certificate's SHA-1 fingerprint." >&2
    echo "List available identities with: security find-identity -v -p codesigning" >&2
    exit 1
  fi
fi

if [[ ! "$signing_identity" =~ ^[[:xdigit:]]{40}$ ]]; then
  echo "Invalid MACFLOW_SIGNING_IDENTITY: expected 40-char SHA-1 fingerprint." >&2
  exit 1
fi
if ! grep -F "$signing_identity" <<< "$identities_output" >/dev/null; then
  echo "The specified signing identity is not available in your keychain." >&2
  exit 1
fi

matching_macflow_pids() {
  local target_pids=()
  local target
  for target in "$app_output" "$install_target"; do
    [[ -n "$target" ]] || continue
    while IFS= read -r pid; do
      [[ -n "$pid" ]] && target_pids+=("$pid")
    done < <(pgrep -f "$target/Contents/MacOS/MacFlow" || true)
  done
  if (( ${#target_pids[@]} > 0 )); then
    printf '%s\n' "${target_pids[@]}" | sort -u
  fi
}

quit_macflow_if_needed() {
  local pids
  pids="$(matching_macflow_pids)"
  [[ -n "$pids" ]] || return 0
  if [[ "$quit_running" != "1" ]]; then
    echo "Save your work and quit MacFlow before replacing an existing app bundle (or pass --quit)." >&2
    exit 1
  fi
  osascript -e 'tell application id "cn.laogou.macflow" to quit' 2>/dev/null \
    || osascript -e 'tell application "MacFlow" to quit' 2>/dev/null \
    || true
  for _ in {1..30}; do
    pids="$(matching_macflow_pids)"
    [[ -n "$pids" ]] || return 0
    sleep 0.1
  done
  while IFS= read -r pid; do
    [[ -n "$pid" ]] && kill -TERM "$pid" 2>/dev/null || true
  done <<< "$pids"
  for _ in {1..20}; do
    pids="$(matching_macflow_pids)"
    [[ -n "$pids" ]] || return 0
    sleep 0.1
  done
  echo "MacFlow is still running; quit it manually and try again." >&2
  exit 1
}

if [[ -e "$app_output" || -n "$install_target" ]]; then
  quit_macflow_if_needed
fi

t_start="$(date +%s)"
sdk_version="$(xcrun --show-sdk-version)"
swift build -c "$build_config" --product MacFlow \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"
t_compiled="$(date +%s)"

if [[ -f "$project_root/.build/$build_config/MacFlow" ]]; then
  binary_dir="$project_root/.build/$build_config"
else
  binary_dir="$(swift build -c "$build_config" --show-bin-path)"
fi
sparkle_source="$project_root/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
[[ -f "$binary_dir/MacFlow" && -d "$sparkle_source" ]]

staging_dir="$(mktemp -d "${TMPDIR:-/tmp/}macflow-build.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT
app="$staging_dir/MacFlow.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$binary_dir/MacFlow" "$app/Contents/MacOS/MacFlow"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
for resource in en.lproj zh-Hans.lproj Fonts Onboarding; do
  ditto "Resources/$resource" "$app/Contents/Resources/$resource"
  if [[ "$fast_mode" != "1" ]]; then
    diff -qr "Resources/$resource" "$app/Contents/Resources/$resource"
  fi
done
# InfoPlist.strings takes precedence over Info.plist, including in permission prompts.
for localized_info in "$app/Contents/Resources/"*.lproj/InfoPlist.strings; do
  [[ -f "$localized_info" ]] || continue
  plutil -lint "$localized_info" >/dev/null
  for identity_key in CFBundleName CFBundleDisplayName CFBundleIdentifier; do
    expected_identity="$(/usr/libexec/PlistBuddy -c "Print :$identity_key" "$app/Contents/Info.plist")"
    if localized_identity="$(plutil -extract "$identity_key" raw -o - "$localized_info" 2>/dev/null)"; then
      if [[ "$localized_identity" != "$expected_identity" ]]; then
        echo "Localized $identity_key overrides the app identity in $localized_info." >&2
        exit 1
      fi
    fi
  done
done
(cd "$app/Contents/Resources/Fonts" && shasum -a 256 -c SHA256SUMS >/dev/null)

# Cache a codesigned Sparkle.framework per signing identity + source binary hash so rebuilds skip 5 nested codesigns.
sparkle_sig_hash="$(shasum -a 256 "$sparkle_source/Versions/B/Sparkle" | awk '{print $1}')"
sparkle_cache_dir="$project_root/.build/cache/sparkle-signed/$signing_identity"
sparkle_cached="$sparkle_cache_dir/Sparkle.framework"
sparkle_stamp="$sparkle_cache_dir/sparkle.sha256"

prepare_cached_sparkle() {
  rm -rf "$sparkle_cache_dir"
  mkdir -p "$sparkle_cache_dir"
  ditto "$sparkle_source" "$sparkle_cached"
  local fw_ver="$sparkle_cached/Versions/B"
  codesign --force --options runtime --sign "$signing_identity" "$fw_ver/XPCServices/Installer.xpc"
  codesign --force --options runtime --preserve-metadata=entitlements --sign "$signing_identity" "$fw_ver/XPCServices/Downloader.xpc"
  for component in "$fw_ver/Autoupdate" "$fw_ver/Updater.app" "$sparkle_cached"; do
    codesign --force --options runtime --sign "$signing_identity" "$component"
  done
  printf '%s\n' "$sparkle_sig_hash" > "$sparkle_stamp"
}

if [[ ! -d "$sparkle_cached" || ! -f "$sparkle_stamp" ]] \
  || [[ "$(cat "$sparkle_stamp")" != "$sparkle_sig_hash" ]] \
  || ! codesign --verify --deep --strict "$sparkle_cached" >/dev/null 2>&1; then
  prepare_cached_sparkle
fi
ditto "$sparkle_cached" "$app/Contents/Frameworks/Sparkle.framework"

codesign --force --options runtime --entitlements Resources/MacFlow.entitlements \
  --sign "$signing_identity" "$app"
codesign --verify --deep --strict "$app"

if [[ "$fast_mode" != "1" ]]; then
  signature_details="$(codesign -dvvv "$app" 2>&1)"
  grep -F 'Authority=Apple Development:' <<< "$signature_details" >/dev/null
  grep -F 'flags=0x10000(runtime)' <<< "$signature_details" >/dev/null
  [[ "$(lipo -archs "$app/Contents/MacOS/MacFlow")" = arm64 ]]
  otool -l "$app/Contents/MacOS/MacFlow" | grep -F '@executable_path/../Frameworks' >/dev/null
fi

if [[ -e "$app_output" ]]; then
  quit_macflow_if_needed
fi
mkdir -p "$(dirname "$app_output")"
if [[ -e "$app_output" ]]; then
  mv "$app_output" "$staging_dir/previous.app"
fi
if ! mv "$app" "$app_output"; then
  if [[ -d "$staging_dir/previous.app" ]]; then
    mv "$staging_dir/previous.app" "$app_output"
  fi
  exit 1
fi
t_bundled="$(date +%s)"

if [[ -n "$install_target" ]]; then
  quit_macflow_if_needed
  mkdir -p "$(dirname "$install_target")"
  if [[ -e "$install_target" ]]; then
    mv "$install_target" "$staging_dir/installed-previous.app"
  fi
  if ! ditto "$app_output" "$install_target" || ! codesign --verify --deep --strict "$install_target"; then
    rm -rf "$install_target"
    if [[ -d "$staging_dir/installed-previous.app" ]]; then
      mv "$staging_dir/installed-previous.app" "$install_target"
    fi
    exit 1
  fi
fi
t_end="$(date +%s)"

should_open=0
if [[ "$open_after" == "1" ]] || [[ "$open_after" == "auto" && "$fast_mode" == "1" && -n "$install_target" ]]; then
  should_open=1
fi
launch_target="${install_target:-$app_output}"
if [[ "$should_open" == "1" ]]; then
  open "$launch_target"
fi

short_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app_output/Contents/Info.plist")"
build_ver="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app_output/Contents/Info.plist")"
printf 'Built [%s v%s (%s)]: %s\n' "$build_config" "$short_ver" "$build_ver" "$app_output"
if [[ -n "$install_target" ]]; then
  printf 'Installed: %s\n' "$install_target"
fi
if [[ "$should_open" == "1" ]]; then
  printf 'Opened: %s\n' "$launch_target"
fi
printf 'Timing: compile=%ds bundle_sign=%ds install=%ds total=%ds\n' \
  "$((t_compiled - t_start))" "$((t_bundled - t_compiled))" "$((t_end - t_bundled))" "$((t_end - t_start))"
