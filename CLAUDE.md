# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this project is

InfraStack is a Bash-based sysadmin toolkit for Debian/Ubuntu servers and Proxmox VE. It is **not a compiled project** — there is no build step. All scripts are executed directly with `bash` or via the installed `infrastack` CLI.

Target environments:
- Development: Arch/Manjaro workstation
- Production: Debian servers, Proxmox VE, Virtualmin

## Running tests

```bash
# Syntax and structure validation (no Proxmox required)
bash tests/test-radio-module.sh

# Check that no private data (real hosts, IPs, client names) is in tracked files.
# Reads strings from the gitignored .private/patterns.txt; skips if absent.
bash tests/check-private-data.sh

# Syntax check a single script
bash -n scripts/lib/common.sh
bash -n scripts/radio/platforms/azuracast.sh
```

Tests validate file existence, executability, syntax (`bash -n`), and CLI output — they do **not** provision real containers.

## Architecture

### Entry point and dispatch

`infrastack.sh` is the single CLI entry point. It resolves `INFRASTACK_ROOT` (works as a direct script or via `/usr/local/bin/infrastack` symlink), sources `scripts/lib/common.sh`, then routes by category (`setup`, `php`, `health`, `hosting`, `containers`, `radio`) and sub-command.

- **setup / php / health** commands are loaded with `source` (run in the same shell process)
- **hosting / containers / radio** commands are invoked with `bash` (run as subprocesses)
- Not yet wired into the CLI (run directly): `scripts/containers/virtualmin-host.sh`, `scripts/network/generate-config.sh`, `scripts/ssl-management/*`

### Shared libraries (`scripts/lib/`)

All scripts source from `scripts/lib/` using `$INFRASTACK_ROOT` or `$SCRIPT_DIR`. Never use relative paths.

| File | Provides |
|------|----------|
| `common.sh` | Logging (`log_info`, `log_warn`, `log_error`, `log_step`, `log_success`), `die`, `check_root`, `check_proxmox_version`, `validate_ctid`, `validate_ip`, `load_config`, `confirm_action`, `detect_php_versions` |
| `container.sh` | LXC lifecycle via `pct`: `create_base_container`, `start/stop/restart/delete_container`, `setup_container_system`, `setup_docker`, `exec_in_container`, `attach_mount_point` |
| `storage.sh` | ZFS operations: `create_media_dataset`, `delete_dataset`, `check_storage_pool`, `fix_dataset_permissions`, `create_snapshot`, `rollback_snapshot` |
| `inventory.sh` | CSV-based station tracking at `/etc/infrastack/inventory/stations.csv`: `add_to_inventory`, `remove_from_inventory`, `update_inventory_status`, `list_all_stations`, `find_available_ctid` |

All library functions are exported (`export -f`) so they're available to subprocesses.

### Radio module (`scripts/radio/`)

Mirrors the structure of the old RadioStack project. `platforms/deploy.sh` dispatches to `azuracast.sh` or `libretime.sh`. Tools in `scripts/radio/tools/` (status, update, backup, logs, info, remove) each source the lib files independently via `$INFRASTACK_ROOT`.

### Hosting scripts (`scripts/hosting/`)

Run on Virtualmin servers (`infrastack hosting <cmd>`). Standalone: they don't source `scripts/lib/`, so one file can also be copied to a server. Commands that change configuration preview by default, validate before reloading, and have `--rollback`. Keep that pattern.

### Container scripts (`scripts/containers/`)

| Script | Purpose |
|--------|---------|
| `debian-base.sh` | Crea un CT Debian genérico con InfraStack, base packages y Zsh preinstalados. Punto de partida para cualquier servicio que no tenga su propio script. |
| `node-webapp.sh` | Node.js (nvm) + PM2 nativo + DB en Docker (MariaDB o PostgreSQL) + nginx opcional para SPA. Stack genérico para backends/fullstack JS. |
| `nextcloud.sh` | Nextcloud (apache) + MariaDB + Redis sobre Docker, con dataset ZFS en `hdd-pool`. |
| `vaultwarden.sh` | Vaultwarden (Bitwarden-compatible) sobre Docker. |
| `n8n-ai.sh` | Despliega `stacks/n8n-ai` (n8n + task runner + PostgreSQL con pgvector) sobre Docker. El stack se copia a `/opt/n8n-ai` dentro del CT; `.env` se genera ahí y nunca entra al repo. Acceso por Cloudflare Tunnel (`--tunnel-token-file`, profile `tunnel`) o por NPM. Profile `ai` (LiteLLM) se activa dentro del CT con `stacks/n8n-ai/scripts/enable-ai.sh`; su imagen se fija por digest con `pin-litellm.sh` (nunca `latest`). |
| `virtualmin-host.sh` | Contenedor Virtualmin para hosting compartido (requiere `--privileged`). |

**`node-webapp.sh` flags:**
```bash
infrastack containers node-webapp \
  -i <ctid>                    # ID del contenedor (requerido)
  -n <name>                    # Nombre de la app (requerido); usado para hostname, paths y DB name
  --hostname <fqdn>            # Hostname custom (default: <name>.<INFRASTACK_DOMAIN>)
  -c <cores>                   # CPU cores (default: 2)
  -m <memory_mb>               # RAM en MB (default: 2048)
  -p <ip_suffix>               # Último octeto de IP (default: igual al CTID)
  --db-type mariadb|postgres   # Motor de base de datos (default: mariadb)
  --db-name <name>             # Nombre de la DB (default: igual a --name)
  --node-version <num>         # Versión LTS de Node.js (default: 22)
  --app-port <port>            # Puerto donde corre PM2 (default: 3000)
  --no-nginx                   # Omite nginx (para backends API-only)
```

Qué instala: Debian 13 LXC (unprivileged, nesting=1) · InfraStack + Zsh · Docker CE + Compose · nvm + Node LTS · PM2 con systemd startup · nginx con config SPA (opcional) · `docker-compose.yml` para la DB · `/opt/<name>/{app,docker,public,logs}`.

Ejemplo producción:
```bash
infrastack containers node-webapp -i 150 -n myapp-prod \
  --hostname app.example.com \
  --db-type mariadb --db-name myapp_prod --app-port 4001
```

**`debian-base.sh` flags:**
```bash
./scripts/containers/debian-base.sh \
  -i <ctid>            # ID del contenedor (requerido)
  -n <name>            # Nombre base (requerido); hostname por defecto: <name>.<INFRASTACK_DOMAIN>
  --hostname <fqdn>    # Sobreescribe el hostname (útil para dominios externos)
  -c <cores>           # CPU cores (default: 2)
  -m <memory_mb>       # RAM en MB (default: 2048)
  -p <ip_suffix>       # Último octeto de IP (default: igual al CTID)
  --privileged         # Contenedor privilegiado (default: unprivileged)
```

Ejemplo con hostname externo:
```bash
./scripts/containers/debian-base.sh -i 140 -n myservice --hostname svc.example.org -c 2 -m 2048 -p 140
```

### Container deployment pattern

New container scripts (e.g., `scripts/containers/nextcloud.sh`) follow this sequence:
1. Create ZFS dataset on `hdd-pool` with correct UID-offset permissions (`chown 100000+uid`)
2. `pct create` with unprivileged + nesting for Docker
3. Mount dataset into container as a bind mount (`--mp0`)
4. `pct start` + `wait_for_container`
5. System update, InfraStack install inside container, base packages, Zsh, timezone
6. Docker CE install
7. Deploy application stack

### Network and storage conventions

- Internal network: `192.168.2.0/24`, gateway `192.168.2.1`, bridge `vmbr1`
- IP assignment: container IP typically matches CTID (e.g., CT210 → `192.168.2.210`)
- LXC template: `debian-13-standard_13.1-2_amd64.tar.zst` from local storage
- Root disk: NVMe pool (`data:`) — size in GB specified directly
- User data: `hdd-pool/container-data/<service>` (ZFS, mounted at `/mnt/<service>-data`)
- Unprivileged UID mapping: host UID = container UID + 100000 (e.g., www-data uid 33 → host uid 100033)
- SSL proxy: NPM at CT200; public DNS → NPM → internal container port. Exception: `n8n-ai` with `--tunnel-token-file` uses Cloudflare Tunnel + Access instead (no NPM, service bound to `127.0.0.1`, hostname and Access policy configured in the Cloudflare dashboard)
- Credentials generated on deployment are saved to `/root/<service>-credentials-ct<ctid>.txt` (chmod 600) on the Proxmox host

### Configuration

Runtime config: `/etc/infrastack/infrastack.conf` (path overridable with `INFRASTACK_CONFIG`, exported by `infrastack.sh`). Example at `configs/infrastack.conf.example`. Inventory file: `/etc/infrastack/inventory/stations.csv`.

- Container scripts call `load_container_defaults` (in `common.sh`) right after sourcing `common.sh`. It loads the config and sets `CT_NETWORK`, `CT_GATEWAY`, `CT_BRIDGE`, `CT_NAMESERVER`, `CT_TEMPLATE`, `CT_ROOTFS_STORAGE`, `CT_DATA_BASE`, `PROXY_INTERNAL_IP`, `PROXY_PUBLIC_IP` with the defaults listed under *Network and storage conventions*.
- `INFRASTACK_DOMAIN` has no default. Scripts call `require_config INFRASTACK_DOMAIN` (unless `--hostname` is given) so a missing value fails with a clear message.
- Service domains: `--domain` > `NEXTCLOUD_DOMAIN` / `VAULTWARDEN_DOMAIN` > `<name>.<INFRASTACK_DOMAIN>`.
- SSL scripts read `SSL_CERT_DIR`, `SSL_REMOTE_HOST/PORT/USER` and `PROXMOX_HOSTS` from the same file; `rsync-certs-proxmox.sh` still honors the legacy `.rsync-certs-proxmox.conf`.
- Never hard-code site-specific values (domains, public IPs, hostnames, users) in scripts or docs. Use the config, and `example.com` / `203.0.113.x` in examples. Real values live only in the gitignored `.private/` directory.

## Changelog

Record user-visible changes in `CHANGELOG.md` under `[Unreleased]` (Keep a Changelog format: Added / Changed / Fixed / Removed). When releasing, bump `VERSION` in `infrastack.sh` and the header `History:` block, and update the version check in `tests/test-radio-module.sh`.
