#!/usr/bin/env bash
set -euo pipefail

SRC_DIR=""
DEST_DIR="/srv/vscode-offline"
APACHE_ALIAS="/vscode-offline"
CONFIGURE_HTTPD="yes"

show_help() {
  cat <<'EOF'
Usage:
  publish_on_repo_server.sh --source /path/offline-vscode-bundle [options]

Options:
  --source PATH            Source bundle directory copied from staging host. (required)
  --dest PATH              Destination publish directory (default: /srv/vscode-offline)
  --alias PATH             Apache URL alias (default: /vscode-offline)
  --no-httpd               Do not install/configure Apache.
  -h, --help               Show help.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --source)
      SRC_DIR="$2"
      shift 2
      ;;
    --dest)
      DEST_DIR="$2"
      shift 2
      ;;
    --alias)
      APACHE_ALIAS="$2"
      shift 2
      ;;
    --no-httpd)
      CONFIGURE_HTTPD="no"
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

if [[ -z "$SRC_DIR" ]]; then
  echo "--source is required." >&2
  exit 1
fi

if [[ ! -d "$SRC_DIR/rpms" || ! -d "$SRC_DIR/vsix" || ! -d "$SRC_DIR/metadata" ]]; then
  echo "Source directory does not look like a valid bundle: $SRC_DIR" >&2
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

for cmd in rsync createrepo_c; do
  require_cmd "$cmd"
done

echo "[1/4] Copying bundle to $DEST_DIR ..."
"${SUDO_CMD[@]}" mkdir -p "$DEST_DIR"
"${SUDO_CMD[@]}" rsync -a --delete "$SRC_DIR/" "$DEST_DIR/"

echo "[2/4] Refreshing RPM repo metadata ..."
"${SUDO_CMD[@]}" createrepo_c --update "$DEST_DIR/rpms" >/dev/null

if [[ "$CONFIGURE_HTTPD" == "yes" ]]; then
  echo "[3/4] Installing/configuring Apache ..."
  "${SUDO_CMD[@]}" dnf -y install httpd >/dev/null

  CONF_PATH="/etc/httpd/conf.d/vscode-offline.conf"
  "${SUDO_CMD[@]}" tee "$CONF_PATH" >/dev/null <<EOF
Alias ${APACHE_ALIAS} ${DEST_DIR}

<Directory ${DEST_DIR}>
    Options Indexes FollowSymLinks
    AllowOverride None
    Require all granted
</Directory>
EOF

  "${SUDO_CMD[@]}" systemctl enable --now httpd

  if command -v firewall-cmd >/dev/null 2>&1; then
    "${SUDO_CMD[@]}" firewall-cmd --add-service=http --permanent >/dev/null || true
    "${SUDO_CMD[@]}" firewall-cmd --reload >/dev/null || true
  fi
else
  echo "[3/4] Skipping Apache configuration (--no-httpd)."
fi

echo "[4/4] Publish complete."
echo
echo "DNF repo URL: http://<repo-server-hostname>${APACHE_ALIAS}/rpms"
echo "VSIX URL base: http://<repo-server-hostname>${APACHE_ALIAS}/vsix"
echo "Extension index: http://<repo-server-hostname>${APACHE_ALIAS}/metadata/extensions-index.csv"
