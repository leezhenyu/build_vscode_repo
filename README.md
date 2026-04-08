# Offline VS Code Repo for Oracle Linux 9

This project helps you build and publish an **offline VS Code package + extension repository** using:

- **Server A (staging host):** Oracle Linux 9 with internet access
- **Server B (repo server):** Oracle Linux 9 without internet access
- **Workstations:** Oracle Linux 9 clients that can reach Server B

## What you get

- VS Code RPM and required dependency RPMs
- Local DNF repository metadata
- VSIX packages for selected extensions
- Automated scripts for:
  - downloading on staging host
  - publishing on repo server
  - installing on workstations

## Included extensions

Defined in [config/extensions.txt](config/extensions.txt):

- `continue.continue` (Ollama-capable AI coding assistant)
- `ms-python.python`
- `redhat.ansible`
- `ms-python.vscode-pylance`
- `ms-python.debugpy`
- `ms-toolsai.jupyter`
- `redhat.vscode-yaml`
- `eamodio.gitlens`
- HTML/XML/Markdown tools
- Terraform and HCL tools
- SRE/cloud tools: Docker, Kubernetes, Remote SSH, TOML, TODO tree

You can edit [config/extensions.txt](config/extensions.txt) anytime and re-run staging download.

## 1) On staging host (internet-accessible)

Copy this repository there, then run:

```bash
cd local_vscode_repo
chmod +x scripts/*.sh
./scripts/stage_download.sh
```

Optional flags:

```bash
./scripts/stage_download.sh \
  --bundle-dir /data/offline-vscode-bundle \
  --extensions-file ./config/extensions.txt \
  --repos ol9_baseos_latest,ol9_appstream
```

Output folder (default):

- `offline-vscode-bundle/rpms`
- `offline-vscode-bundle/vsix`
- `offline-vscode-bundle/metadata`
- `offline-vscode-bundle/infra-rpms` (offline infra packages for repo server setup)

If you do not want infra package download:

```bash
./scripts/stage_download.sh --no-infra
```

## 2) Sync bundle to repo server (no internet)

Use one of these methods from staging host:

### rsync over SSH (recommended)

```bash
./scripts/sync_bundle.sh --target user@repo-server:/tmp/offline-vscode-bundle/
```

### scp

```bash
scp -r ./offline-vscode-bundle user@repo-server:/tmp/
```

## 3) On repo server

Run publish script:

```bash
cd local_vscode_repo
chmod +x scripts/*.sh
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle
```

Webserver mode options:

```bash
# Setup mode (default): configure Apache, using local infra-rpms when available
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle --webserver setup

# Skip mode: do not install/configure Apache
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle --webserver skip
```

Default publish path: `/srv/vscode-offline`

Default URLs after publish:

- DNF RPM repo: `http://<repo-server>/vscode-offline/rpms`
- VSIX files: `http://<repo-server>/vscode-offline/vsix`
- Extension index: `http://<repo-server>/vscode-offline/metadata/extensions-index.csv`

## 4) On workstations

Run:

```bash
chmod +x scripts/*.sh
./scripts/install_vscode_and_extensions.sh --repo-url http://<repo-server>/vscode-offline
```

This will:

- configure `vscode-offline` DNF repo
- install `code` from offline repo only
- download and install extensions from offline VSIX packages

### Optional: preconfigure Continue for Ollama

```bash
./scripts/configure_continue_ollama.sh --ollama-url http://<ollama-host>:11434
```

Optional model overrides:

```bash
./scripts/configure_continue_ollama.sh \
  --ollama-url http://<ollama-host>:11434 \
  --chat-model llama3.1 \
  --autocomplete-model qwen2.5-coder:7b \
  --force
```

If you want only VS Code RPM install (no extensions):

```bash
./scripts/install_vscode_and_extensions.sh --repo-url http://<repo-server>/vscode-offline --no-extensions
```

## Verification

On workstation:

```bash
dnf repolist | grep vscode-offline
rpm -q code
code --list-extensions
```

## Update cycle

When new VS Code or extension versions are needed:

1. On staging host, run `./scripts/stage_download.sh` again
2. Sync updated `offline-vscode-bundle` to repo server
3. On repo server, run publish script again
4. On workstations, run install script again

### Manual repo sync/update (explicit commands)

On staging host:

```bash
cd local_vscode_repo
./scripts/stage_download.sh
./scripts/sync_bundle.sh --target user@repo-server:/tmp/offline-vscode-bundle/
```

On repo server:

```bash
cd local_vscode_repo
sudo cp -a /srv/vscode-offline /srv/vscode-offline.backup.$(date +%F-%H%M%S)
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle
```

On workstations:

```bash
./scripts/install_vscode_and_extensions.sh --repo-url http://<repo-server>/vscode-offline
```

Notes:

- Use `./scripts/sync_bundle.sh --no-delete ...` if you want to keep old artifacts on repo server.
- Use default sync with delete for clean mirror behavior.
- For fully air-gapped repo server setup, keep infra package download enabled (default).

## Notes

- Extension install in offline mode uses VSIX files and `code --install-extension`.
- Some extensions may require extra dependency extensions. Add them in `config/extensions.txt` and rebuild bundle if needed.
- If `code` command is missing on workstation, open VS Code once, then retry extension installation.
