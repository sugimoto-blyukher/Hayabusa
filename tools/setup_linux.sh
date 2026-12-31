#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

SDL3_VERSION="3.2.10"
SDL3_TARBALL="SDL3-${SDL3_VERSION}.tar.gz"
SDL3_URL="https://github.com/libsdl-org/SDL/releases/download/release-${SDL3_VERSION}/${SDL3_TARBALL}"
SDL3_SHA256="f87be7b4dec66db4098e9c167b2aa34e2ca10aeb5443bdde95ae03185ed513e0"

DRY_RUN=0
HEADLESS=1
RUN_BUNDLE=1
SDL3_PREFIX="/usr/local"
WORK_DIR=""

cleanup() {
  if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
    rm -rf "$WORK_DIR"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

usage() {
  cat <<'EOF'
Usage: tools/setup_linux.sh [OPTIONS]

Check SDL3/Vulkan setup and install Phase 0 Linux x86-64 dependencies.

Options:
  --sdl3-prefix PATH  Absolute install prefix for CMake SDL3 build (default: /usr/local)
  --dry-run           Print environment checks and planned commands without modifying the system
  --no-headless       Skip headless X11/Vulkan verification packages (mesa-vulkan-drivers, xauth, xvfb)
  --no-bundle         Skip running bundle install
  -h, --help          Show this help message and exit
EOF
}

print_dependency_summary() {
  cat <<EOF
Required dependencies for Hayabusa Phase 0 on Linux x86-64:
  - Ruby 3.3+ (with ruby-dev headers)
  - Ruby-FFI 1.17+ (gem 'ffi ~> 1.17.0' or distro ruby-ffi), minitest, rexml
  - SDL ${SDL3_VERSION}+ runtime and headers (CMake source: ${SDL3_URL})
  - Vulkan loader (libvulkan1), Vulkan-Headers (libvulkan-dev), validation layers (vulkan-validationlayers)
  - gcc, libc6-dev, cmake, make, pkg-config, curl, tar (and X11/Wayland/EGL dev headers for SDL3)
  - Optional headless verification: mesa-vulkan-drivers (lavapipe), xauth, xvfb
EOF
}

find_ldconfig() {
  if command -v ldconfig >/dev/null 2>&1; then
    command -v ldconfig
  elif [[ -x /sbin/ldconfig ]]; then
    echo "/sbin/ldconfig"
  elif [[ -x /usr/sbin/ldconfig ]]; then
    echo "/usr/sbin/ldconfig"
  fi
}

find_shared_lib_ldconfig() {
  local soname="$1"
  local ldconfig_bin
  ldconfig_bin="$(find_ldconfig || true)"
  [[ -n "$ldconfig_bin" ]] || return 0

  if [[ "$ARCH" == "x86_64" ]]; then
    "$ldconfig_bin" -p 2>/dev/null | awk -v lib="$soname" '$1 == lib && $0 ~ /x86-64/ {print $NF; exit}' || true
  else
    "$ldconfig_bin" -p 2>/dev/null | awk -v lib="$soname" '$1 == lib {print $NF; exit}' || true
  fi
}

detect_vulkan() {
  VULKAN_LOADER_PATH=""
  VULKAN_HEADERS_PATH=""
  VULKAN_HEADERS_ROOT=""
  VULKAN_VALIDATION_PATH=""

  VULKAN_LOADER_PATH="$(find_shared_lib_ldconfig "libvulkan.so.1")"
  if [[ -z "$VULKAN_LOADER_PATH" ]]; then
    for candidate in \
      /lib/x86_64-linux-gnu/libvulkan.so.1 \
      /usr/lib/x86_64-linux-gnu/libvulkan.so.1 \
      /usr/lib64/libvulkan.so.1 \
      /usr/lib/libvulkan.so.1 \
      /usr/local/lib/libvulkan.so.1; do
      if [[ -f "$candidate" ]]; then
        VULKAN_LOADER_PATH="$candidate"
        break
      fi
    done
  fi

  if [[ -n "${VULKAN_HEADERS:-}" && -f "$VULKAN_HEADERS/include/vulkan/vulkan.h" ]]; then
    VULKAN_HEADERS_ROOT="$VULKAN_HEADERS"
    VULKAN_HEADERS_PATH="$VULKAN_HEADERS/include/vulkan/vulkan.h"
  elif [[ -f /usr/include/vulkan/vulkan.h ]]; then
    VULKAN_HEADERS_ROOT="/usr"
    VULKAN_HEADERS_PATH="/usr/include/vulkan/vulkan.h"
  elif [[ -f /usr/local/include/vulkan/vulkan.h ]]; then
    VULKAN_HEADERS_ROOT="/usr/local"
    VULKAN_HEADERS_PATH="/usr/local/include/vulkan/vulkan.h"
  elif command -v pkg-config >/dev/null 2>&1 && pkg-config --exists vulkan 2>/dev/null; then
    local vk_inc
    vk_inc="$(pkg-config --variable=includedir vulkan 2>/dev/null || true)"
    if [[ -n "$vk_inc" && -f "$vk_inc/vulkan/vulkan.h" ]]; then
      VULKAN_HEADERS_ROOT="$(dirname "$vk_inc")"
      VULKAN_HEADERS_PATH="$vk_inc/vulkan/vulkan.h"
    fi
  fi

  if [[ -n "${VK_LAYER_PATH:-}" ]]; then
    local dir
    local -a vk_layer_dirs=()
    IFS=':' read -r -a vk_layer_dirs <<< "$VK_LAYER_PATH"
    for dir in "${vk_layer_dirs[@]}"; do
      [[ -n "$dir" ]] || continue
      if [[ -f "$dir/VkLayer_khronos_validation.json" ]]; then
        VULKAN_VALIDATION_PATH="$dir/VkLayer_khronos_validation.json"
        break
      fi
    done
  fi
  if [[ -z "$VULKAN_VALIDATION_PATH" ]]; then
    for candidate in \
      /usr/share/vulkan/explicit_layer.d/VkLayer_khronos_validation.json \
      /usr/local/share/vulkan/explicit_layer.d/VkLayer_khronos_validation.json; do
      if [[ -f "$candidate" ]]; then
        VULKAN_VALIDATION_PATH="$candidate"
        break
      fi
    done
  fi
}

detect_sdl3() {
  SDL3_RUNTIME_PATH=""
  SDL3_HEADERS_PATH=""
  SDL3_HEADERS_ROOT=""
  SDL3_BUILD_NEEDED=1

  if [[ -n "${HAYABUSA_SDL3_LIBRARY:-}" && -f "$HAYABUSA_SDL3_LIBRARY" ]]; then
    SDL3_RUNTIME_PATH="$HAYABUSA_SDL3_LIBRARY"
  fi
  if [[ -z "$SDL3_RUNTIME_PATH" ]] && command -v pkg-config >/dev/null 2>&1 && pkg-config --exists sdl3 2>/dev/null; then
    local sdl_libdir
    sdl_libdir="$(pkg-config --variable=libdir sdl3 2>/dev/null || true)"
    if [[ -n "$sdl_libdir" ]]; then
      for candidate in "$sdl_libdir/libSDL3.so.0" "$sdl_libdir/libSDL3.so"; do
        if [[ -f "$candidate" ]]; then
          SDL3_RUNTIME_PATH="$candidate"
          break
        fi
      done
    fi
  fi
  if [[ -z "$SDL3_RUNTIME_PATH" ]]; then
    SDL3_RUNTIME_PATH="$(find_shared_lib_ldconfig "libSDL3.so.0")"
  fi
  if [[ -z "$SDL3_RUNTIME_PATH" ]]; then
    for candidate in \
      "$SDL3_PREFIX/lib/libSDL3.so.0" \
      "$SDL3_PREFIX/lib/libSDL3.so" \
      "$SDL3_PREFIX/lib64/libSDL3.so.0" \
      "$SDL3_PREFIX/lib64/libSDL3.so"; do
      if [[ -f "$candidate" ]]; then
        SDL3_RUNTIME_PATH="$candidate"
        break
      fi
    done
  fi

  if [[ -n "${SDL3_HEADERS:-}" ]]; then
    if [[ -f "$SDL3_HEADERS/include/SDL3/SDL.h" && -f "$SDL3_HEADERS/include/SDL3/SDL_vulkan.h" ]]; then
      SDL3_HEADERS_ROOT="$SDL3_HEADERS"
      SDL3_HEADERS_PATH="$SDL3_HEADERS/include/SDL3/SDL.h"
    elif [[ -f "$SDL3_HEADERS/SDL3/SDL.h" && -f "$SDL3_HEADERS/SDL3/SDL_vulkan.h" ]]; then
      SDL3_HEADERS_ROOT="$SDL3_HEADERS"
      SDL3_HEADERS_PATH="$SDL3_HEADERS/SDL3/SDL.h"
    fi
  fi
  if [[ -z "$SDL3_HEADERS_PATH" ]] && command -v pkg-config >/dev/null 2>&1 && pkg-config --exists sdl3 2>/dev/null; then
    local sdl_inc
    sdl_inc="$(pkg-config --variable=includedir sdl3 2>/dev/null || true)"
    if [[ -n "$sdl_inc" && -f "$sdl_inc/SDL3/SDL.h" && -f "$sdl_inc/SDL3/SDL_vulkan.h" ]]; then
      SDL3_HEADERS_ROOT="$(dirname "$sdl_inc")"
      SDL3_HEADERS_PATH="$sdl_inc/SDL3/SDL.h"
    fi
  fi
  if [[ -z "$SDL3_HEADERS_PATH" ]]; then
    for prefix in "$SDL3_PREFIX" /usr/local /usr; do
      if [[ -f "$prefix/include/SDL3/SDL.h" && -f "$prefix/include/SDL3/SDL_vulkan.h" ]]; then
        SDL3_HEADERS_ROOT="$prefix"
        SDL3_HEADERS_PATH="$prefix/include/SDL3/SDL.h"
        break
      fi
    done
  fi

  if [[ -n "$SDL3_RUNTIME_PATH" && -n "$SDL3_HEADERS_PATH" ]]; then
    SDL3_BUILD_NEEDED=0
  fi
}

print_detection_status() {
  echo "Detected components:"
  if [[ -n "$VULKAN_LOADER_PATH" ]]; then
    echo "  Vulkan loader: installed ($VULKAN_LOADER_PATH)"
  else
    echo "  Vulkan loader: missing"
  fi
  if [[ -n "$VULKAN_HEADERS_PATH" ]]; then
    echo "  Vulkan headers: installed ($VULKAN_HEADERS_PATH)"
  else
    echo "  Vulkan headers: missing"
  fi
  if [[ -n "$VULKAN_VALIDATION_PATH" ]]; then
    echo "  Vulkan validation layer: installed ($VULKAN_VALIDATION_PATH)"
  else
    echo "  Vulkan validation layer: missing"
  fi
  if [[ -n "$SDL3_RUNTIME_PATH" ]]; then
    echo "  SDL3 runtime: installed ($SDL3_RUNTIME_PATH)"
  else
    echo "  SDL3 runtime: missing"
  fi
  if [[ -n "$SDL3_HEADERS_PATH" ]]; then
    echo "  SDL3 headers: installed ($SDL3_HEADERS_PATH)"
  else
    echo "  SDL3 headers: missing"
  fi
}

package_installed() {
  local pkg="$1"
  command -v dpkg-query >/dev/null 2>&1 &&
    dpkg-query -W -f='${Status}\n' "$pkg" 2>/dev/null | grep -qx 'install ok installed'
}

add_package_if_missing() {
  local pkg="$1"
  if package_installed "$pkg"; then
    return
  fi
  local existing
  for existing in "${PACKAGES[@]+"${PACKAGES[@]}"}"; do
    if [[ "$existing" == "$pkg" ]]; then
      return
    fi
  done
  PACKAGES+=("$pkg")
}

print_verification_commands() {
  local sdl_headers_root sdl_lib_env vk_headers_root
  if [[ "$SDL3_BUILD_NEEDED" -eq 0 ]]; then
    sdl_headers_root="$SDL3_HEADERS_ROOT"
    if [[ -n "${HAYABUSA_SDL3_LIBRARY:-}" ]] || [[ "$SDL3_RUNTIME_PATH" != /lib/* && "$SDL3_RUNTIME_PATH" != /usr/lib/* && "$SDL3_RUNTIME_PATH" != /usr/local/lib/* ]]; then
      sdl_lib_env="HAYABUSA_SDL3_LIBRARY=\"$SDL3_RUNTIME_PATH\" "
    else
      sdl_lib_env=""
    fi
  else
    sdl_headers_root="$SDL3_PREFIX"
    if [[ "$SDL3_PREFIX" == "/usr/local" || "$SDL3_PREFIX" == "/usr" ]]; then
      sdl_lib_env=""
    else
      sdl_lib_env="HAYABUSA_SDL3_LIBRARY=\"$SDL3_PREFIX/lib/libSDL3.so.0\" "
    fi
  fi
  vk_headers_root="${VULKAN_HEADERS_ROOT:-/usr}"

  cat <<EOF
Next verification commands:
  ${sdl_lib_env}SDL3_HEADERS="$sdl_headers_root" ruby tools/check_sdl3_abi.rb
  VULKAN_HEADERS="$vk_headers_root" ruby tools/check_vulkan_abi.rb
  VULKAN_HEADERS="$vk_headers_root" ruby tools/run_tests.rb
  ${sdl_lib_env}ruby examples/phase0_probe.rb --validation
EOF
}

is_prefix_writable() {
  local dir="$1"
  while [[ ! -e "$dir" && "$dir" != "/" ]]; do
    dir="$(dirname "$dir")"
  done
  [[ -w "$dir" ]]
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --sdl3-prefix)
      if [[ $# -lt 2 || -z "${2:-}" || "${2:-}" != /* ]]; then
        echo "Option --sdl3-prefix requires an absolute directory path." >&2
        usage >&2
        exit 1
      fi
      SDL3_PREFIX="$2"
      shift 2
      ;;
    --sdl3-prefix=*)
      SDL3_PREFIX="${1#*=}"
      if [[ -z "$SDL3_PREFIX" || "$SDL3_PREFIX" != /* ]]; then
        echo "Option --sdl3-prefix requires an absolute directory path." >&2
        usage >&2
        exit 1
      fi
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --no-headless)
      HEADLESS=0
      shift
      ;;
    --no-bundle)
      RUN_BUNDLE=0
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

OS_NAME="$(uname -s)"
if [[ "$OS_NAME" != "Linux" ]]; then
  echo "Unsupported OS: $OS_NAME. Hayabusa supports Linux and Windows only (macOS is not supported)." >&2
  exit 1
fi

ARCH="$(uname -m)"
if [[ "$ARCH" != "x86_64" ]]; then
  echo "Warning: detected architecture '$ARCH'; MVP target is Linux x86_64." >&2
fi

detect_vulkan
detect_sdl3

echo "Environment: OS=$OS_NAME arch=$ARCH sdl3_prefix=$SDL3_PREFIX headless=$HEADLESS bundle=$RUN_BUNDLE dry_run=$DRY_RUN"
print_detection_status

if ! command -v apt-get >/dev/null 2>&1; then
  echo "apt-get not found. Install the required dependencies with your distribution's package manager:" >&2
  print_dependency_summary >&2
  exit 1
fi

if [[ "$(id -u)" -eq 0 ]]; then
  SUDO=""
elif command -v sudo >/dev/null 2>&1; then
  SUDO="sudo"
elif [[ "$DRY_RUN" -eq 1 ]]; then
  SUDO="sudo"
else
  SUDO=""
fi

run_privileged() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  elif [[ -n "$SUDO" ]]; then
    "$SUDO" "$@"
  else
    echo "Error: root or sudo is required to run: $*" >&2
    exit 1
  fi
}

PACKAGES=()
for pkg in gcc libc6-dev ruby ruby-dev; do
  add_package_if_missing "$pkg"
done
(command -v ruby >/dev/null 2>&1 && ruby -rffi -e '' >/dev/null 2>&1) || add_package_if_missing ruby-ffi
(command -v ruby >/dev/null 2>&1 && ruby -rminitest -e '' >/dev/null 2>&1) || add_package_if_missing ruby-minitest
(command -v ruby >/dev/null 2>&1 && ruby -rrexml/document -e '' >/dev/null 2>&1) || add_package_if_missing ruby-rexml

[[ -z "$VULKAN_LOADER_PATH" ]] && add_package_if_missing libvulkan1
[[ -z "$VULKAN_HEADERS_PATH" ]] && add_package_if_missing libvulkan-dev
[[ -z "$VULKAN_VALIDATION_PATH" ]] && add_package_if_missing vulkan-validationlayers

if [[ "$RUN_BUNDLE" -eq 1 ]]; then
  for pkg in make libffi-dev; do
    add_package_if_missing "$pkg"
  done
fi

if [[ "$HEADLESS" -eq 1 ]]; then
  for pkg in mesa-vulkan-drivers xauth xvfb; do
    add_package_if_missing "$pkg"
  done
fi

if [[ "$SDL3_BUILD_NEEDED" -eq 1 ]]; then
  for pkg in \
    cmake make pkg-config curl ca-certificates tar \
    libx11-dev libxext-dev libxrandr-dev libxcursor-dev libxi-dev libxfixes-dev libxss-dev \
    libwayland-dev libxkbcommon-dev wayland-protocols libdrm-dev libgbm-dev libegl-dev; do
    add_package_if_missing "$pkg"
  done
fi

JOBS="$(nproc 2>/dev/null || echo 2)"

if [[ "$DRY_RUN" -eq 1 ]]; then
  if [[ "${#PACKAGES[@]}" -gt 0 ]]; then
    echo "[dry-run] ${SUDO:+$SUDO }apt-get update"
    echo "[dry-run] ${SUDO:+$SUDO }DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${PACKAGES[*]}"
  else
    echo "[dry-run] All required apt packages are already installed; skipping apt-get install."
  fi

  if [[ "$SDL3_BUILD_NEEDED" -eq 0 ]]; then
    echo "[dry-run] SDL3 is already installed; skipping CMake build and installation."
  else
    echo "[dry-run] curl -fL \"$SDL3_URL\" -o \"\$WORK_DIR/$SDL3_TARBALL\""
    echo "[dry-run] echo \"$SDL3_SHA256  \$WORK_DIR/$SDL3_TARBALL\" | sha256sum -c -"
    echo "[dry-run] tar -xzf \"\$WORK_DIR/$SDL3_TARBALL\" -C \"\$WORK_DIR\""
    echo "[dry-run] cmake -S \"\$WORK_DIR/SDL3-${SDL3_VERSION}\" -B \"\$WORK_DIR/build\" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=\"$SDL3_PREFIX\" -DCMAKE_INSTALL_LIBDIR=lib -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF -DSDL_VULKAN=ON"
    echo "[dry-run] cmake --build \"\$WORK_DIR/build\" -j\"$JOBS\""
    if is_prefix_writable "$SDL3_PREFIX"; then
      echo "[dry-run] cmake --install \"\$WORK_DIR/build\" (into $SDL3_PREFIX)"
    else
      echo "[dry-run] ${SUDO:+$SUDO }cmake --install \"\$WORK_DIR/build\" (into $SDL3_PREFIX)"
    fi
    if [[ "$SDL3_PREFIX" == "/usr/local" || "$SDL3_PREFIX" == "/usr" ]]; then
      echo "[dry-run] ${SUDO:+$SUDO }ldconfig"
    fi
  fi

  if [[ "$RUN_BUNDLE" -eq 1 ]]; then
    if command -v bundle >/dev/null 2>&1; then
      echo "[dry-run] (cd \"$REPO_ROOT\" && (bundle check >/dev/null 2>&1 || bundle install))"
    else
      echo "Notice: 'bundle' command not found; skipping bundle install (system ruby-ffi package will be used)."
    fi
  fi

  print_verification_commands
  exit 0
fi

if [[ "${#PACKAGES[@]}" -gt 0 ]]; then
  run_privileged apt-get update
  run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${PACKAGES[@]}"
fi

if [[ "$SDL3_BUILD_NEEDED" -eq 0 ]]; then
  echo "SDL3 is already installed; skipping CMake build and installation."
else
  WORK_DIR="$(mktemp -d)"
  TARBALL="$WORK_DIR/$SDL3_TARBALL"
  SRC_DIR="$WORK_DIR/SDL3-${SDL3_VERSION}"
  BUILD_DIR="$WORK_DIR/build"

  curl -fL "$SDL3_URL" -o "$TARBALL"
  echo "${SDL3_SHA256}  ${TARBALL}" | sha256sum -c -
  tar -xzf "$TARBALL" -C "$WORK_DIR"

  cmake -S "$SRC_DIR" -B "$BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$SDL3_PREFIX" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DSDL_SHARED=ON \
    -DSDL_STATIC=OFF \
    -DSDL_TESTS=OFF \
    -DSDL_EXAMPLES=OFF \
    -DSDL_VULKAN=ON

  cmake --build "$BUILD_DIR" -j"$JOBS"

  if is_prefix_writable "$SDL3_PREFIX"; then
    cmake --install "$BUILD_DIR"
  else
    run_privileged cmake --install "$BUILD_DIR"
  fi

  if [[ "$SDL3_PREFIX" == "/usr/local" || "$SDL3_PREFIX" == "/usr" ]]; then
    run_privileged ldconfig
  fi
fi

if [[ "$RUN_BUNDLE" -eq 1 ]]; then
  if command -v bundle >/dev/null 2>&1; then
    (cd "$REPO_ROOT" && (bundle check >/dev/null 2>&1 || bundle install))
  else
    echo "Notice: 'bundle' command not found; skipping bundle install (system ruby-ffi package will be used)."
  fi
fi

detect_vulkan
detect_sdl3
print_verification_commands
