#!/usr/bin/env bash
set -euo pipefail

OLLAMA_URL="http://127.0.0.1:11434"
CHAT_MODEL="llama3.1"
AUTOCOMPLETE_MODEL="qwen2.5-coder:7b"
CONTINUE_DIR="${HOME}/.continue"
CONTINUE_CONFIG="${CONTINUE_DIR}/config.json"
FORCE_OVERWRITE="no"

show_help() {
  cat <<'EOF'
Usage:
  configure_continue_ollama.sh [options]

Description:
  Create or update Continue config for Ollama endpoint on this workstation.

Options:
  --ollama-url URL         Ollama API base URL (default: http://127.0.0.1:11434)
  --chat-model NAME        Continue chat model name (default: llama3.1)
  --autocomplete-model NAME Continue autocomplete model (default: qwen2.5-coder:7b)
  --force                  Overwrite existing ~/.continue/config.json
  -h, --help               Show help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ollama-url)
      OLLAMA_URL="$2"
      shift 2
      ;;
    --chat-model)
      CHAT_MODEL="$2"
      shift 2
      ;;
    --autocomplete-model)
      AUTOCOMPLETE_MODEL="$2"
      shift 2
      ;;
    --force)
      FORCE_OVERWRITE="yes"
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

mkdir -p "$CONTINUE_DIR"

if [[ -f "$CONTINUE_CONFIG" && "$FORCE_OVERWRITE" != "yes" ]]; then
  echo "Existing file detected: $CONTINUE_CONFIG"
  echo "Use --force to overwrite."
  exit 1
fi

if [[ -f "$CONTINUE_CONFIG" ]]; then
  cp -a "$CONTINUE_CONFIG" "${CONTINUE_CONFIG}.bak.$(date +%Y%m%d%H%M%S)"
fi

cat > "$CONTINUE_CONFIG" <<EOF
{
  "$schema": "https://raw.githubusercontent.com/continuedev/continue/main/extensions/vscode/config_schema.json",
  "models": [
    {
      "title": "Ollama Chat",
      "provider": "ollama",
      "model": "${CHAT_MODEL}",
      "apiBase": "${OLLAMA_URL}"
    }
  ],
  "tabAutocompleteModel": {
    "title": "Ollama Autocomplete",
    "provider": "ollama",
    "model": "${AUTOCOMPLETE_MODEL}",
    "apiBase": "${OLLAMA_URL}"
  },
  "allowAnonymousTelemetry": false
}
EOF

echo "Wrote Continue config: $CONTINUE_CONFIG"
echo "Next: open VS Code and choose Continue model profile if prompted."
