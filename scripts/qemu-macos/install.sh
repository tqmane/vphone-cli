#!/usr/bin/env bash
set -euo pipefail

# One-command installer for running vphone (iOS virtual machine) on Intel (x86_64) macOS
# via QEMU + reims-vgpu (Metal) + VPhoneLaunchpad / vphone-launchpad-cli.
#
# Usage:
#   ./scripts/qemu-macos/install.sh           # full install / update
#   ./scripts/qemu-macos/install.sh --check   # verify installation without modifying anything

MODE="install"
for arg in "$@"; do
  case "$arg" in
    --check) MODE="check" ;;
    -h|--help)
      cat <<'EOF'
Usage: install.sh [--check]
  --check   Verify prerequisites, binaries, Launchpad bundle wiring, and tmpfs shm.
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

DEV_ROOT="${VPHONE_DEV_ROOT:-$HOME/vphone-dev}"
export PATH="$DEV_ROOT/deps/bin:$HOME/.cargo/bin:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
RUNTIME_BIN="${VPHONE_RUNTIME_BIN:-$HOME/vphone-runtime/bin}"
SHM_DIR="/private/tmp/vphone-shm"
SHM_BYTES="${VPHONE_SHM_BYTES:-7516192768}" # 7 GiB (6 GiB guest RAM + headroom)

REIMS_REPO="${VPHONE_REIMS_REPO:-https://github.com/tqmane/reims-vgpu.git}"
REIMS_BRANCH="${VPHONE_REIMS_BRANCH:-vphone-macos-x86_64}"
QEMU_REPO="${VPHONE_QEMU_REPO:-https://github.com/tqmane/qemu-vphone.git}"
QEMU_BRANCH="${VPHONE_QEMU_BRANCH:-macos-x86_64-vphone}"
CLI_REPO="${VPHONE_CLI_REPO:-https://github.com/tqmane/vphone-cli.git}"
CLI_BRANCH="${VPHONE_CLI_BRANCH:-qemu-macos-x86_64}"

log()  { printf '[vphone-macos] %s\n' "$*"; }
warn() { printf '[vphone-macos] WARNING: %s\n' "$*" >&2; }
err()  { printf '[vphone-macos] ERROR: %s\n' "$*" >&2; }

check_env() {
  local ok=0
  local arch
  arch="$(uname -m)"
  if [[ "$(uname -s)" != "Darwin" ]]; then
    err "This installer targets macOS (Darwin)."
    ok=1
  else
    log "OS: macOS $(sw_vers -productVersion) ($arch)"
  fi

  for cmd in git python3 clang cargo rustc meson ninja pkg-config; do
    if command -v "$cmd" >/dev/null 2>&1; then
      log "tool OK: $cmd ($(command -v "$cmd"))"
    else
      warn "missing tool: $cmd"
      ok=1
    fi
  done

  for bin in qemu-system-aarch64 vphone-vm vphone-window.py vusb-muxd; do
    if [[ -x "$RUNTIME_BIN/$bin" ]]; then
      log "runtime OK: $RUNTIME_BIN/$bin"
    else
      warn "missing runtime binary: $RUNTIME_BIN/$bin"
      ok=1
    fi
  done

  if [[ -d "/Applications/VPhoneLaunchpad.app" ]]; then
    log "Launchpad OK: /Applications/VPhoneLaunchpad.app"
  else
    warn "missing /Applications/VPhoneLaunchpad.app"
    ok=1
  fi

  if command -v vphone-launchpad-cli >/dev/null 2>&1; then
    log "CLI OK: $(command -v vphone-launchpad-cli)"
  else
    warn "missing vphone-launchpad-cli on PATH"
    ok=1
  fi

  local bundle_wired=0
  for b in "/Library/Application Support/vphone-launchpad/Bundles"/*/VPhone.bundle/Contents/MacOS; do
    if [[ -x "$b/vphone-vm" && -f "$b/vphone-vm.qemu" ]]; then
      log "VPhone.bundle QEMU wrapper OK: $b/vphone-vm"
      bundle_wired=1
    fi
  done
  if [[ "$bundle_wired" -eq 0 ]]; then
    warn "no VPhone.bundle wired with vphone-vm.qemu marker yet"
    ok=1
  fi

  if [[ -d "$SHM_DIR" ]]; then
    local free_kb
    free_kb="$(df -k "$SHM_DIR" 2>/dev/null | awk 'NR==2{print $4}')"
    log "shm dir: $SHM_DIR (avail=${free_kb:-0} KiB)"
  else
    warn "shm dir not mounted: $SHM_DIR (optional, recommended for fast guest RAM)"
  fi

  return "$ok"
}

if [[ "$MODE" == "check" ]]; then
  check_env
  exit $?
fi

# 1. Prerequisites
if [[ "$(uname -s)" != "Darwin" ]]; then
  err "This installer only supports macOS."
  exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
  err "Xcode Command Line Tools required. Run: xcode-select --install"
  exit 1
fi
if command -v brew >/dev/null 2>&1; then
  log "Ensuring Homebrew build dependencies..."
  brew install meson ninja pkg-config glib pixman cmake python@3.12 || true
else
  warn "Homebrew not found; assuming meson/ninja/pkg-config/glib/pixman/cmake/python3 are installed."
fi
if ! command -v cargo >/dev/null 2>&1; then
  log "Installing Rust toolchain via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
  # shellcheck disable=SC1091
  source "$HOME/.cargo/env"
fi

mkdir -p "$DEV_ROOT" "$RUNTIME_BIN"

clone_or_update() {
  local dir="$1" repo="$2" branch="$3"
  if [[ -d "$dir/.git" ]]; then
    log "Updating $dir ($branch)..."
    git -C "$dir" fetch --depth 1 "$repo" "$branch"
    git -C "$dir" checkout -B "$branch" FETCH_HEAD
  else
    log "Cloning $repo ($branch) -> $dir..."
    git clone --depth 1 -b "$branch" "$repo" "$dir"
  fi
}

# 2. Clone / update repositories
clone_or_update "$DEV_ROOT/reims-vgpu" "$REIMS_REPO" "$REIMS_BRANCH"
clone_or_update "$DEV_ROOT/qemu" "$QEMU_REPO" "$QEMU_BRANCH"
clone_or_update "$DEV_ROOT/vphone-cli" "$CLI_REPO" "$CLI_BRANCH"

# 3. Build reims-vgpu static library & pkg-config dist tree
log "Building reims-vgpu-c (release)..."
(
  cd "$DEV_ROOT/reims-vgpu"
  cargo build -p reims-vgpu-c --release --no-default-features
  mkdir -p target/dist/lib target/dist/include target/dist/lib/pkgconfig
  cp -f target/release/libreims_vgpu_c.a target/dist/lib/libreims_vgpu.a
  cp -f crates/reims-vgpu-c/include/reims_vgpu.h target/dist/include/reims_vgpu.h
  cat > target/dist/lib/pkgconfig/reims-vgpu.pc <<EOF
prefix=$DEV_ROOT/reims-vgpu/target/dist
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: reims-vgpu
Description: Reims virtual GPU host library (Metal)
Version: 0.1.0
Libs: -L\${libdir} -lreims_vgpu -framework Metal -framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreVideo -framework IOSurface -framework AppKit -framework QuartzCore -framework VideoToolbox -framework CoreMedia -framework Carbon -framework ApplicationServices -framework IOKit -lobjc -lc++
Cflags: -I\${includedir}
EOF
)

# 4. Build QEMU (aarch64-softmmu with reims-vgpu + virtio-vsock-uds + vresearch101)
log "Configuring and building qemu-system-aarch64..."
(
  cd "$DEV_ROOT/qemu"
  export PKG_CONFIG_PATH="$DEV_ROOT/reims-vgpu/target/dist/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
  if [[ ! -f build/build.ninja ]]; then
    local deps_cflags="" deps_ldflags=""
    [[ -d "$DEV_ROOT/deps/include" ]] && deps_cflags=" -I$DEV_ROOT/deps/include"
    [[ -d "$DEV_ROOT/deps/lib" ]] && deps_ldflags=" -L$DEV_ROOT/deps/lib"
    ./configure --target-list=aarch64-softmmu --disable-werror --extra-cflags="-arch x86_64 ${VPHONE_QEMU_CFLAGS:--O3 -march=haswell}${deps_cflags}" --extra-cxxflags="-arch x86_64 ${VPHONE_QEMU_CFLAGS:--O3 -march=haswell}${deps_cflags}" --extra-objcflags="-arch x86_64 ${VPHONE_QEMU_CFLAGS:--O3 -march=haswell}${deps_cflags}" --extra-ldflags="-arch x86_64${deps_ldflags}"
  fi
  ninja -C build qemu-system-aarch64
  cp -f build/qemu-system-aarch64 "$RUNTIME_BIN/qemu-system-aarch64.new"
  mv -f "$RUNTIME_BIN/qemu-system-aarch64.new" "$RUNTIME_BIN/qemu-system-aarch64"
)

# 5. Install vphone-vm, vphone-window.py, and build vusb-muxd
log "Installing runtime helpers into $RUNTIME_BIN..."
install -m 0755 "$DEV_ROOT/vphone-cli/scripts/qemu-macos/vphone-vm" "$RUNTIME_BIN/vphone-vm"
if [[ -f "$DEV_ROOT/vphone-cli/scripts/qemu-macos/vphone-window.py" ]]; then
  install -m 0755 "$DEV_ROOT/vphone-cli/scripts/qemu-macos/vphone-window.py" "$RUNTIME_BIN/vphone-window.py"
fi
if [[ -f "$DEV_ROOT/vphone-cli/scripts/qemu-macos/vusb-muxd.c" ]]; then
  clang -O2 -Wall -o "$RUNTIME_BIN/vusb-muxd" "$DEV_ROOT/vphone-cli/scripts/qemu-macos/vusb-muxd.c"
fi

# 6. Build & install VPhoneLaunchpad.app (native x86_64 GUI manager) and wire VPhone.bundle
build_launchpad_and_cli() {
  if ! command -v xcodebuild >/dev/null 2>&1; then
    warn "xcodebuild not found; skipping VPhoneLaunchpad.app & vphone-cli rebuild."
    return 0
  fi
  local swift_flags='$(inherited) -Xfrontend -disable-sandbox'
  if [[ ! -d "/Applications/VPhoneLaunchpad.app" || "${REBUILD_LAUNCHPAD:-0}" == "1" ]]; then
    log "Building VPhoneLaunchpad.app (Release x86_64)..."
    local lp_dd="/tmp/vphone-lp-dd"
    rm -rf "$lp_dd"
    (
      cd "$DEV_ROOT/vphone-cli"
      xcodebuild         -project VPhoneLaunchpad/VPhoneLaunchpad.xcodeproj         -scheme VPhoneLaunchpad         -configuration Release         -destination "generic/platform=macOS"         ARCHS="x86_64" ONLY_ACTIVE_ARCH=NO         CODE_SIGNING_ALLOWED=NO         "OTHER_SWIFT_FLAGS=$swift_flags"         -derivedDataPath "$lp_dd"         -jobs 4 build
    )
    local built_app=""
    for cand in "$lp_dd/Build/Products/Release/vphone-launchpad.app" "$lp_dd/Build/Products/Release/VPhoneLaunchpad.app"; do
      if [[ -d "$cand" ]]; then built_app="$cand"; break; fi
    done
    if [[ -n "$built_app" ]]; then
      codesign --force --deep --sign - "$built_app"
      pkill -x vphone-launchpad 2>/dev/null || true
      sleep 1
      sudo rm -rf /Applications/VPhoneLaunchpad.app.new /Applications/VPhoneLaunchpad.app.old
      sudo ditto "$built_app" /Applications/VPhoneLaunchpad.app.new
      sudo chown -R "$(id -un):staff" /Applications/VPhoneLaunchpad.app.new
      if [[ -d /Applications/VPhoneLaunchpad.app ]]; then
        sudo mv /Applications/VPhoneLaunchpad.app /Applications/VPhoneLaunchpad.app.old
      fi
      sudo mv /Applications/VPhoneLaunchpad.app.new /Applications/VPhoneLaunchpad.app
      sudo rm -rf /Applications/VPhoneLaunchpad.app.old
      sudo mkdir -p /usr/local/bin
      sudo ln -sf /Applications/VPhoneLaunchpad.app/Contents/MacOS/vphone-launchpad-cli /usr/local/bin/vphone-launchpad-cli
      log "Installed /Applications/VPhoneLaunchpad.app"
    fi
    rm -rf "$lp_dd"
  fi

  local bundles_root="/Library/Application Support/vphone-launchpad/Bundles"
  local have_bundle=0
  if [[ -d "$bundles_root" ]]; then
    for b in "$bundles_root"/*/VPhone.bundle/Contents/MacOS; do
      [[ -d "$b" ]] && have_bundle=1
    done
  fi
  if [[ "$have_bundle" -eq 0 || "${REBUILD_CLI:-0}" == "1" ]]; then
    log "Building vphone-cli (Release x86_64)..."
    local cli_dd="/tmp/vphone-cli-dd"
    rm -rf "$cli_dd"
    (
      cd "$DEV_ROOT/vphone-cli"
      xcodebuild         -workspace VPhone.xcworkspace         -scheme vphone-cli         -configuration Release         -destination "generic/platform=macOS"         ARCHS="x86_64" ONLY_ACTIVE_ARCH=NO         CODE_SIGNING_ALLOWED=NO         "OTHER_SWIFT_FLAGS=$swift_flags"         -derivedDataPath "$cli_dd"         -jobs 4 build
    )
    local built_cli="$cli_dd/Build/Products/Release/vphone-cli"
    if [[ -x "$built_cli" ]]; then
      codesign --force --sign - "$built_cli"
      local cdhash
      cdhash="$(codesign -dvvv "$built_cli" 2>&1 | awk -F= '/^CDHash=/{print $2; exit}')"
      local target_ver="2.19.0-local.00000001"
      if [[ -d "$bundles_root" ]]; then
        for d in "$bundles_root"/*; do
          if [[ -d "$d/VPhone.bundle/Contents/MacOS" ]]; then
            target_ver="$(basename "$d")"
            break
          fi
        done
      fi
      local target_dir="$bundles_root/$target_ver"
      local target_macos="$target_dir/VPhone.bundle/Contents/MacOS"
      sudo mkdir -p "$target_macos"
      sudo cp -f "$built_cli" "$target_macos/vphone-cli"
      sudo chown "$(id -un):staff" "$target_macos/vphone-cli"
      sudo chmod 0755 "$target_macos/vphone-cli"
      sudo python3 - "$target_dir/receipt.json" "$target_ver" "$cdhash" <<'PY'
import datetime, json, os, sys
p, ver, ch = sys.argv[1], sys.argv[2], sys.argv[3]
d = json.load(open(p)) if os.path.exists(p) else {
    "version": ver,
    "installedAt": datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ"),
    "sha256": "local-qemu-x86_64",
    "cdhashes": {},
}
d.setdefault("cdhashes", {})["vphone-cli"] = ch
with open(p, "w") as f:
    json.dump(d, f, indent=2, sort_keys=True)
    f.write("\n")
PY
      log "Installed vphone-cli into $target_macos"
    fi
    rm -rf "$cli_dd"
  fi
}

build_launchpad_and_cli

wire_bundle() {
  local bundle_macos="$1"
  if [[ ! -d "$bundle_macos" ]]; then
    return 0
  fi
  log "Wiring VPhone.bundle at $bundle_macos -> $RUNTIME_BIN/vphone-vm"
  if [[ -x "$bundle_macos/vphone-vm" && ! -f "$bundle_macos/vphone-vm.orig" && ! -f "$bundle_macos/vphone-vm.qemu" ]]; then
    sudo cp -p "$bundle_macos/vphone-vm" "$bundle_macos/vphone-vm.orig"
  fi
  sudo tee "$bundle_macos/vphone-vm" >/dev/null <<EOF
#!/bin/sh
exec "$RUNTIME_BIN/vphone-vm" "\$@"
EOF
  sudo chmod 0755 "$bundle_macos/vphone-vm"
  sudo touch "$bundle_macos/vphone-vm.qemu"
}

if [[ -d "/Library/Application Support/vphone-launchpad/Bundles" ]]; then
  for b in "/Library/Application Support/vphone-launchpad/Bundles"/*/VPhone.bundle/Contents/MacOS; do
    [[ -d "$b" ]] && wire_bundle "$b"
  done
fi

# 7. Configure 6 GiB tmpfs for fast guest RAM backing (/private/tmp/vphone-shm)
if [[ ! -d "$SHM_DIR" ]] || ! mount | grep -q "on $SHM_DIR "; then
  log "Mounting 6 GiB tmpfs at $SHM_DIR (requires sudo)..."
  sudo mkdir -p "$SHM_DIR"
  sudo mount_tmpfs -s "$SHM_BYTES" "$SHM_DIR" || warn "mount_tmpfs failed; vphone-vm will fall back to disk-backed RAM."
  sudo touch "$SHM_DIR/.metadata_never_index" 2>/dev/null || true
  sudo chown "$(id -un):staff" "$SHM_DIR" "$SHM_DIR/.metadata_never_index" 2>/dev/null || true
  sudo chmod 0777 "$SHM_DIR" 2>/dev/null || true
fi

log "Installation complete! Running verification..."
check_env

