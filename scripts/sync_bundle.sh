#!/usr/bin/env bash
set -euo pipefail

SOURCE_DIR="./offline-vscode-bundle/"
TARGET=""
DELETE_MODE="yes"

show_help() {
  cat <<'EOF'
Usage:
  sync_bundle.sh --target user@repo-server:/tmp/offline-vscode-bundle/ [options]

Options:
  --target DEST            rsync target (required)
  --source DIR             Source bundle dir (default: ./offline-vscode-bundle/)
  --no-delete              Do not delete files on target not present in source
  -h, --help               Show help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --target)
      TARGET="$2"
      shift 2
      ;;
    --source)
      SOURCE_DIR="$2"
      shift 2
      ;;
    --no-delete)
      DELETE_MODE="no"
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

if [[ -z "$TARGET" ]]; then
  echo "--target is required." >&2
  show_help
  exit 1
fi

if [[ ! -d "$SOURCE_DIR" ]]; then
  echo "Source directory not found: $SOURCE_DIR" >&2
  exit 1
fi

RSYNC_ARGS=(-avz)
if [[ "$DELETE_MODE" == "yes" ]]; then
  RSYNC_ARGS+=(--delete)
fi

echo "Syncing $SOURCE_DIR -> $TARGET"
rsync "${RSYNC_ARGS[@]}" "$SOURCE_DIR" "$TARGET"

echo "Sync complete."
