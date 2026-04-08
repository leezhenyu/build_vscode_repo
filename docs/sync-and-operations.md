# Sync and Operations Guide

## Topology

- `staging-host` (internet): downloads RPM/VSIX artifacts
- `repo-server` (offline): hosts HTTP repo for workstations
- `workstation-*`: consume DNF repo + VSIX index

## Directory layout of artifact bundle

After staging download:

- `offline-vscode-bundle/rpms`: VS Code RPM and all resolved dependencies
- `offline-vscode-bundle/vsix`: downloaded extension packages
- `offline-vscode-bundle/infra-rpms`: offline infra packages (`httpd`, `rsync`, `createrepo_c` + deps)
- `offline-vscode-bundle/metadata/extensions-index.csv`: extension-to-vsix map + checksum
- `offline-vscode-bundle/metadata/sha256sums.txt`: full checksum manifest

## Recommended sync command

Run from staging host:

```bash
./scripts/sync_bundle.sh --target user@repo-server:/tmp/offline-vscode-bundle/
```

Why `--delete`:

- keeps repo server exactly aligned with latest staged bundle
- removes old versions no longer present in staging output

Keep old files on target if needed:

```bash
./scripts/sync_bundle.sh --target user@repo-server:/tmp/offline-vscode-bundle/ --no-delete
```

## Publish command on repo server

```bash
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle
```

Webserver modes:

```bash
# default: setup Apache from local infra-rpms when available
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle --webserver setup

# skip Apache setup/configuration
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle --webserver skip
```

What it does:

1. copies bundle to `/srv/vscode-offline`
2. refreshes DNF metadata (`createrepo_c --update`)
3. installs/configures `httpd`
4. enables HTTP service and opens firewall HTTP service (if firewalld exists)

If `--webserver setup` is used, the script attempts local package install from `infra-rpms` first (air-gapped friendly).

## Manual update runbook (new VS Code/extensions)

1. On staging host, rebuild bundle:

```bash
./scripts/stage_download.sh
```

2. Sync to repo server:

```bash
./scripts/sync_bundle.sh --target user@repo-server:/tmp/offline-vscode-bundle/
```

3. On repo server, snapshot current publish dir:

```bash
sudo cp -a /srv/vscode-offline /srv/vscode-offline.backup.$(date +%F-%H%M%S)
```

4. Republish:

```bash
./scripts/publish_on_repo_server.sh --source /tmp/offline-vscode-bundle
```

5. On workstation, rerun installer to refresh code package/extensions:

```bash
./scripts/install_vscode_and_extensions.sh --repo-url http://repo-server/vscode-offline
```

## Workstation onboarding command

```bash
./scripts/install_vscode_and_extensions.sh --repo-url http://repo-server/vscode-offline
```

## Operational checks

On repo server:

```bash
curl -I http://repo-server/vscode-offline/rpms/repodata/repomd.xml
curl -I http://repo-server/vscode-offline/metadata/extensions-index.csv
```

On workstation:

```bash
dnf --disablerepo='*' --enablerepo=vscode-offline list available code
code --list-extensions | grep -E 'continue.continue|ms-python.python|redhat.ansible'
```

## Continue + Ollama setup on workstation

Run:

```bash
./scripts/configure_continue_ollama.sh --ollama-url http://ollama-host:11434
```

This writes `~/.continue/config.json` for Continue to use Ollama chat and autocomplete models.

## Rollback option

Before publish, you can keep snapshots:

```bash
sudo cp -a /srv/vscode-offline /srv/vscode-offline.backup.$(date +%F)
```

If a publish is bad, restore by replacing the directory and rerunning `createrepo_c`.
