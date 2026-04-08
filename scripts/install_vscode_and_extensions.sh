#!/usr/bin/env bash
set -euo pipefail

REPO_URL=""
REPO_FILE="/etc/yum.repos.d/vscode-offline.repo"
INSTALL_EXTENSIONS="yes"

show_help() {
  cat <<'EOF'
Usage:
  install_vscode_and_extensions.sh --repo-url http://repo-server/vscode-offline [options]

Options:
  --repo-url URL           Base URL of published offline repo (required)
  --repo-file PATH         Repo file path (default: /etc/yum.repos.d/vscode-offline.repo)
  --no-extensions          Install VS Code only, skip extensions
  -h, --help               Show help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo-url)
      REPO_URL="${2%/}"
      shift 2
      ;;
    --repo-file)
      REPO_FILE="$2"
      shift 2
      ;;
    --no-extensions)
      INSTALL_EXTENSIONS="no"
      shift
      ;;
    -h|--help)
      show_help
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      show_help
      exit 1
      ;;
  esac
done

if [[ -z "$REPO_URL" ]]; then
  echo "--repo-url is required." >&2
  show_help
  exit 1
fi

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
}

for cmd in dnf curl awk mktemp; do
  require_cmd "$cmd"
done

SUDO_CMD=()
if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  SUDO_CMD=(sudo)
fi

echo "[1/4] Configuring local DNF repo file: $REPO_FILE"
"${SUDO_CMD[@]}" tee "$REPO_FILE" >/dev/null <<EOF
[vscode-offline]
name=VS Code Offline Repo
baseurl=${REPO_URL}/rpms
enabled=1
gpgcheck=0
repo_gpgcheck=0
EOF

echo "[2/4] Installing VS Code from offline repo"
"${SUDO_CMD[@]}" dnf clean all >/dev/null
"${SUDO_CMD[@]}" dnf -y --disablerepo='*' --enablerepo=vscode-offline install code

if [[ "$INSTALL_EXTENSIONS" == "no" ]]; then
  echo "[3/4] Skipped extension installation (--no-extensions)."
  echo "[4/4] Complete."
  exit 0
fi

echo "[3/4] Installing extensions from offline VSIX files"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

INDEX_URL="${REPO_URL}/metadata/extensions-index.csv"
curl -fsSL "$INDEX_URL" -o "$TMP_DIR/extensions-index.csv"

if ! command -v code >/dev/null 2>&1; then
  echo "The code CLI was not found after installation. Open VS Code once and retry." >&2
  exit 1
fi

while IFS=',' read -r extension_id vsix_file checksum; do
  [[ "$extension_id" == "extension_id" ]] && continue
  [[ -z "$extension_id" ]] && continue

  vsix_url="${REPO_URL}/vsix/${vsix_file}"
  local_vsix="$TMP_DIR/$vsix_file"

  echo "  - $extension_id"
  curl -fsSL "$vsix_url" -o "$local_vsix"

  actual_sum="$(sha256sum "$local_vsix" | awk '{print $1}')"
  if [[ "$actual_sum" != "$checksum" ]]; then
    echo "Checksum mismatch for $vsix_file" >&2
    exit 1
  fi

  code --install-extension "$local_vsix" --force >/dev/null
done < "$TMP_DIR/extensions-index.csv"

echo "[4/4] Complete."
