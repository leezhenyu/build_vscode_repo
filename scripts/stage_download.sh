#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

BUNDLE_DIR="${BUNDLE_DIR:-$ROOT_DIR/offline-vscode-bundle}"
EXTENSIONS_FILE="${EXTENSIONS_FILE:-$ROOT_DIR/config/extensions.txt}"
RPM_DIR="$BUNDLE_DIR/rpms"
VSIX_DIR="$BUNDLE_DIR/vsix"
META_DIR="$BUNDLE_DIR/metadata"
INFRA_DIR="$BUNDLE_DIR/infra-rpms"
INCLUDE_INFRA="yes"

show_help() {
  cat <<'EOF'
Usage:
  stage_download.sh [--bundle-dir PATH] [--extensions-file PATH] [--repos repo1,repo2] [--no-infra]

Description:
  Downloads VS Code RPM + dependencies and VS Code extensions (VSIX)
  on an internet-connected Oracle Linux 9 server.
  RPM downloads are restricted to x86_64 and noarch.

Options:
  --bundle-dir PATH        Output directory (default: ./offline-vscode-bundle)
  --extensions-file PATH   Extension ID list file (default: ./config/extensions.txt)
  --repos LIST             Comma-separated enabled repo IDs for dependencies.
                           If omitted, script auto-detects OL9 BaseOS/AppStream repos.
  --no-infra               Skip downloading infra RPMs used by repo server setup
                           (httpd/rsync/createrepo_c and deps).
  -h, --help               Show this help.
EOF
}

REPOS_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bundle-dir)
      BUNDLE_DIR="$2"
      RPM_DIR="$BUNDLE_DIR/rpms"
      VSIX_DIR="$BUNDLE_DIR/vsix"
      META_DIR="$BUNDLE_DIR/metadata"
      INFRA_DIR="$BUNDLE_DIR/infra-rpms"
      shift 2
      ;;
    --extensions-file)
      EXTENSIONS_FILE="$2"
      shift 2
      ;;
    --repos)
      REPOS_OVERRIDE="$2"
      shift 2
      ;;
    --no-infra)
      INCLUDE_INFRA="no"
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

if [[ ! -f "$EXTENSIONS_FILE" ]]; then
  echo "Extensions file not found: $EXTENSIONS_FILE" >&2
  exit 1
fi

SUDO_CMD=()
if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  SUDO_CMD=(sudo)
fi

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Required command not found: $cmd" >&2
    exit 1
  fi
}

for cmd in dnf curl sha256sum awk sed grep; do
  require_cmd "$cmd"
done

echo "[1/6] Installing required utilities (dnf plugins + createrepo_c)..."
"${SUDO_CMD[@]}" dnf -y install dnf-plugins-core createrepo_c >/dev/null

mkdir -p "$RPM_DIR" "$VSIX_DIR" "$META_DIR" "$INFRA_DIR"

detect_repos() {
  local -a enabled
  local line

  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    [[ "$line" =~ ^repo[[:space:]] ]] && continue
    [[ "$line" =~ ^Last[[:space:]] ]] && continue
    enabled+=("${line%%[[:space:]]*}")
  done < <(dnf -q repolist --enabled)

  local -a filtered
  local repo
  for repo in "${enabled[@]:-}"; do
    if [[ "$repo" =~ (ol9.*baseos|ol9.*appstream|baseos|appstream) ]]; then
      filtered+=("$repo")
    fi
  done

  if [[ ${#filtered[@]} -eq 0 ]]; then
    printf '%s\n' "${enabled[@]:-}"
  else
    printf '%s\n' "${filtered[@]}"
  fi
}

mapfile -t AUTO_REPOS < <(detect_repos)
if [[ -n "$REPOS_OVERRIDE" ]]; then
  IFS=',' read -r -a SELECTED_REPOS <<<"$REPOS_OVERRIDE"
else
  SELECTED_REPOS=("${AUTO_REPOS[@]}")
fi

if [[ ${#SELECTED_REPOS[@]} -eq 0 ]]; then
  echo "Could not detect enabled dependency repos. Use --repos repo1,repo2." >&2
  exit 1
fi

echo "[2/6] Using dependency repos: ${SELECTED_REPOS[*]}"

declare -a ENABLE_REPO_ARGS
ENABLE_REPO_ARGS=(--enablerepo=vscode)
for repo in "${SELECTED_REPOS[@]}"; do
  ENABLE_REPO_ARGS+=("--enablerepo=$repo")
done

declare -a INFRA_REPO_ARGS
for repo in "${SELECTED_REPOS[@]}"; do
  INFRA_REPO_ARGS+=("--enablerepo=$repo")
done

declare -a ARCH_ARGS
ARCH_ARGS=(--arch=x86_64 --arch=noarch)

echo "[3/6] Downloading VS Code RPM and dependency RPMs..."
"${SUDO_CMD[@]}" dnf download \
  --resolve \
  --alldeps \
  "${ARCH_ARGS[@]}" \
  --destdir "$RPM_DIR" \
  --disablerepo='*' \
  --repofrompath=vscode,https://packages.microsoft.com/yumrepos/vscode \
  "${ENABLE_REPO_ARGS[@]}" \
  code

if [[ "$INCLUDE_INFRA" == "yes" ]]; then
  echo "[4/7] Downloading infra RPMs for repo server (httpd/rsync/createrepo_c)..."
  "${SUDO_CMD[@]}" dnf download \
    --resolve \
    --alldeps \
    "${ARCH_ARGS[@]}" \
    --destdir "$INFRA_DIR" \
    --disablerepo='*' \
    "${INFRA_REPO_ARGS[@]}" \
    httpd rsync createrepo_c
else
  echo "[4/7] Skipping infra RPM download (--no-infra)."
fi

echo "[5/7] Building local repo metadata for RPM folder..."
createrepo_c --update "$RPM_DIR" >/dev/null

if [[ "$INCLUDE_INFRA" == "yes" ]]; then
  createrepo_c --update "$INFRA_DIR" >/dev/null
fi

echo "[6/7] Downloading VSIX files listed in $EXTENSIONS_FILE ..."
EXT_CSV="$META_DIR/extensions-index.csv"
echo "extension_id,vsix_file,sha256" > "$EXT_CSV"

while IFS= read -r extension_id; do
  extension_id="$(echo "$extension_id" | sed 's/[[:space:]]*$//')"
  [[ -z "$extension_id" ]] && continue
  [[ "$extension_id" =~ ^# ]] && continue

  if [[ "$extension_id" != *.* ]]; then
    echo "Skipping invalid extension ID: $extension_id" >&2
    continue
  fi

  publisher="${extension_id%%.*}"
  name="${extension_id#*.}"
  vsix_file="${publisher}.${name}.vsix"
  target="$VSIX_DIR/$vsix_file"
  url="https://marketplace.visualstudio.com/_apis/public/gallery/publishers/${publisher}/vsextensions/${name}/latest/vspackage"

  echo "  - $extension_id"
  curl -fsSL "$url" -o "$target"

  sha="$(sha256sum "$target" | awk '{print $1}')"
  echo "${extension_id},${vsix_file},${sha}" >> "$EXT_CSV"
done < "$EXTENSIONS_FILE"

echo "[7/7] Writing checksums and bundle metadata..."
(
  cd "$BUNDLE_DIR"
  : > metadata/sha256sums.txt
  while IFS= read -r -d '' file; do
    sha256sum "$file" >> metadata/sha256sums.txt
  done < <(find rpms vsix infra-rpms -type f \( -name '*.rpm' -o -name '*.vsix' \) -print0)
)

dnf --version | head -n 1 > "$META_DIR/dnf-version.txt"
echo "Generated at: $(date -u +"%Y-%m-%dT%H:%M:%SZ")" > "$META_DIR/generated-at.txt"

echo
echo "Bundle prepared at: $BUNDLE_DIR"
echo "Next: rsync/scp this directory to the offline repo server, then run scripts/publish_on_repo_server.sh there."
