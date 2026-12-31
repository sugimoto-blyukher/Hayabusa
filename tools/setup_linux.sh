#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

DRY_RUN=0
HEADLESS=1
RUN_BUNDLE=1

usage() {
  cat <<'EOF'
Usage: tools/setup_linux.sh [OPTIONS]

Install Phase 0 Linux x86-64 development and verification dependencies.

Options:
  --dry-run       Print environment checks and planned commands without modifying the system
  --no-headless   Skip headless X11/Vulkan verification packages (mesa-vulkan-drivers, xauth, xvfb)
  --no-bundle     Skip running bundle install
  -h, --help      Show this help message and exit
EOF
}

print_dependency_summary() {
  cat <<'EOF'
Required dependencies for Hayabusa Phase 0 on Linux x86-64:
  - Ruby 3.3+ (with ruby-dev headers)
  - Ruby-FFI 1.17+ (gem 'ffi ~> 1.17.0' or distro ruby-ffi), minitest, rexml
  - SDL 3.2.10+ runtime library and development headers (SDL3/SDL.h, SDL3/SDL_vulkan.h)
  - Vulkan loader (libvulkan1), Vulkan-Headers (libvulkan-dev), validation layers (vulkan-validationlayers)
  - gcc and libc6-dev (for ABI probes)
  - Optional headless verification: mesa-vulkan-drivers (lavapipe), xauth, xvfb
EOF
}

print_sdl3_manual_instructions() {
  cat <<'EOF'
SDL3 packages (libsdl3-0 / libsdl3-dev) are not available in the configured apt repositories.
Install or build SDL 3.2.10+ (https://github.com/libsdl-org/SDL/releases/tag/release-3.2.10) and set:
  export HAYABUSA_SDL3_LIBRARY=/path/to/libSDL3.so.0
  export SDL3_HEADERS=/path/to/sdl3-prefix   # containing include/SDL3/SDL.h
EOF
}

print_verification_commands() {
  cat <<'EOF'
Next verification commands:
  SDL3_HEADERS=/usr ruby tools/check_sdl3_abi.rb
  VULKAN_HEADERS=/usr ruby tools/check_vulkan_abi.rb
  VULKAN_HEADERS=/usr ruby tools/run_tests.rb
  ruby examples/phase0_probe.rb --validation
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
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
  echo "Error: sudo is required when not running as root." >&2
  exit 1
fi

run_privileged() {
  if [[ -n "$SUDO" ]]; then
    "$SUDO" "$@"
  else
    "$@"
  fi
}

echo "Environment: OS=$OS_NAME arch=$ARCH headless=$HEADLESS bundle=$RUN_BUNDLE dry_run=$DRY_RUN"

if [[ "$DRY_RUN" -eq 0 ]]; then
  run_privileged apt-get update
fi

PACKAGES=(
  gcc
  libc6-dev
  libvulkan1
  libvulkan-dev
  vulkan-validationlayers
  ruby
  ruby-dev
  ruby-ffi
  ruby-minitest
  ruby-rexml
)

if [[ "$RUN_BUNDLE" -eq 1 ]]; then
  PACKAGES+=(make libffi-dev)
fi

if [[ "$HEADLESS" -eq 1 ]]; then
  PACKAGES+=(mesa-vulkan-drivers xauth xvfb)
fi

MISSING_SDL3=()
for pkg in libsdl3-0 libsdl3-dev; do
  if command -v apt-cache >/dev/null 2>&1 && apt-cache show "$pkg" >/dev/null 2>&1; then
    PACKAGES+=("$pkg")
  else
    MISSING_SDL3+=("$pkg")
  fi
done

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo "[dry-run] ${SUDO:+$SUDO }apt-get update"
  echo "[dry-run] ${SUDO:+$SUDO }DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends ${PACKAGES[*]}"
  if [[ "$RUN_BUNDLE" -eq 1 ]]; then
    if command -v bundle >/dev/null 2>&1; then
      echo "[dry-run] (cd \"$REPO_ROOT\" && (bundle check >/dev/null 2>&1 || bundle install))"
    else
      echo "Notice: 'bundle' command not found; skipping bundle install (system ruby-ffi package will be used)."
    fi
  fi
  if [[ "${#MISSING_SDL3[@]}" -gt 0 ]]; then
    echo "Notice: SDL3 package(s) not found in local apt cache (${MISSING_SDL3[*]}); apt-get update has not been run in --dry-run mode."
    print_sdl3_manual_instructions
  fi
  print_verification_commands
  exit 0
fi

run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${PACKAGES[@]}"

if [[ "$RUN_BUNDLE" -eq 1 ]]; then
  if command -v bundle >/dev/null 2>&1; then
    (cd "$REPO_ROOT" && (bundle check >/dev/null 2>&1 || bundle install))
  else
    echo "Notice: 'bundle' command not found; skipping bundle install (system ruby-ffi package will be used)."
  fi
fi

if [[ "${#MISSING_SDL3[@]}" -gt 0 ]]; then
  echo "Incomplete setup: SDL3 package(s) not available in apt repository (${MISSING_SDL3[*]})." >&2
  print_sdl3_manual_instructions >&2
  exit 2
fi

print_verification_commands
