#!/usr/bin/env bash
set -euo pipefail

SRC_DIR=""
DEST_DIR="/srv/vscode-offline"
APACHE_ALIAS="/vscode-offline"
WEBSERVER_MODE="setup"

show_help() {
  cat <<'EOF'
Usage:
  publish_on_repo_server.sh --source /path/offline-vscode-bundle [options]

Options:
  --source PATH            Source bundle directory copied from staging host. (required)
  --dest PATH              Destination publish directory (default: /srv/vscode-offline)
  --alias PATH             Apache URL alias (default: /vscode-offline)
  --webserver MODE         MODE is setup or skip. (default: setup)
  --no-httpd               Alias of --webserver skip.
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
    --webserver)
      WEBSERVER_MODE="$2"
      shift 2
      ;;
    --no-httpd)
      WEBSERVER_MODE="skip"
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

if [[ "$WEBSERVER_MODE" != "setup" && "$WEBSERVER_MODE" != "skip" ]]; then
  echo "Invalid value for --webserver: $WEBSERVER_MODE (expected: setup|skip)" >&2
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

require_cmd dnf

install_missing_infra_tools() {
  local -a missing_pkgs=()

  command -v createrepo_c >/dev/null 2>&1 || missing_pkgs+=(createrepo_c)
  if [[ "$WEBSERVER_MODE" == "setup" ]]; then
    command -v rsync >/dev/null 2>&1 || missing_pkgs+=(rsync)
    command -v httpd >/dev/null 2>&1 || missing_pkgs+=(httpd)
  fi

  if [[ ${#missing_pkgs[@]} -eq 0 ]]; then
    return 0
  fi

  if ! compgen -G "$SRC_DIR/infra-rpms/*.rpm" > /dev/null; then
    echo "Missing required tools (${missing_pkgs[*]}) and no infra-rpms found at $SRC_DIR/infra-rpms" >&2
    return 1
  fi

  echo "Installing missing infra tools from local bundle: ${missing_pkgs[*]}"

  local repo_file="/etc/yum.repos.d/offline-infra-temp.repo"
  "${SUDO_CMD[@]}" tee "$repo_file" >/dev/null <<EOF
[offline-infra-temp]
name=Offline Infra Temp Repo
baseurl=file://$SRC_DIR/infra-rpms
enabled=0
gpgcheck=0
repo_gpgcheck=0
EOF

  "${SUDO_CMD[@]}" dnf -y --disablerepo='*' --enablerepo=offline-infra-temp install "${missing_pkgs[@]}" >/dev/null
  "${SUDO_CMD[@]}" rm -f "$repo_file"
}

install_missing_infra_tools

if ! command -v createrepo_c >/dev/null 2>&1; then
  echo "createrepo_c is not available. Provide it in bundle/infra-rpms or install it before running publish script." >&2
  exit 1
fi

echo "[1/4] Copying bundle to $DEST_DIR ..."
"${SUDO_CMD[@]}" mkdir -p "$DEST_DIR"
if command -v rsync >/dev/null 2>&1; then
  "${SUDO_CMD[@]}" rsync -a --delete "$SRC_DIR/" "$DEST_DIR/"
else
  "${SUDO_CMD[@]}" rm -rf "$DEST_DIR"/*
  "${SUDO_CMD[@]}" cp -a "$SRC_DIR"/. "$DEST_DIR/"
fi

echo "[2/4] Refreshing RPM repo metadata ..."
"${SUDO_CMD[@]}" createrepo_c --update "$DEST_DIR/rpms" >/dev/null

if command -v getenforce >/dev/null 2>&1; then
  if [[ "$(getenforce)" == "Enforcing" || "$(getenforce)" == "Permissive" ]]; then
    "${SUDO_CMD[@]}" chcon -R -t httpd_sys_content_t "$DEST_DIR" || true
  fi
fi

if [[ "$WEBSERVER_MODE" == "setup" ]]; then
  echo "[3/4] Installing/configuring Apache ..."
  if ! command -v httpd >/dev/null 2>&1; then
    echo "httpd is not available. Provide it in bundle/infra-rpms or install it before running with --webserver setup." >&2
    exit 1
  fi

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
  echo "[3/4] Skipping Apache configuration (--webserver skip)."
fi

echo "[4/4] Publish complete."
echo
echo "DNF repo URL: http://<repo-server-hostname>${APACHE_ALIAS}/rpms"
echo "VSIX URL base: http://<repo-server-hostname>${APACHE_ALIAS}/vsix"
echo "Extension index: http://<repo-server-hostname>${APACHE_ALIAS}/metadata/extensions-index.csv"
