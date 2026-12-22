#!/bin/bash
#=============================================================================
# InfraStack CLI - Main entry point
# Part of InfraStack sysadmin infrastructure toolkit
# https://github.com/TecnoSoul/InfraStack
#
# Description: Command-line interface for InfraStack tools
# Usage: infrastack <category> <command> [options]
# Author: TecnoSoul
# Version: 3.0.0
#
# History:
#   v1.0.0 - Initial release (setup, php, health modules)
#   v2.0.0 - Integrated RadioStack as radio module
#   v2.1.0 - Added containers category (debian-base, node-webapp, nextcloud, vaultwarden)
#   v2.2.0 - nextcloud.sh: --domain/--dataset/--trusted-proxy flags, DB/Redis on NVMe
#   v3.0.0 - Site settings moved to /etc/infrastack/infrastack.conf (breaking), SSL scripts read the config
#=============================================================================

set -euo pipefail

# Determine InfraStack root directory
if [[ -L "${BASH_SOURCE[0]}" ]]; then
    # Running from symlink
    INFRASTACK_ROOT="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
else
    # Running from installation directory
    INFRASTACK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

# Export for use in submodules
export INFRASTACK_ROOT

# Configuration file location (exported so container/radio subprocesses load the same file)
export INFRASTACK_CONFIG="${INFRASTACK_CONFIG:-/etc/infrastack/infrastack.conf}"

# Load configuration if exists
[[ -f "$INFRASTACK_CONFIG" ]] && source "$INFRASTACK_CONFIG"

# Source common library
source "$INFRASTACK_ROOT/scripts/lib/common.sh"

VERSION="3.0.0"

#=============================================================================
# COMMAND FUNCTIONS
#=============================================================================

# Show version
cmd_version() {
    echo "InfraStack v$VERSION"
    echo "Sysadmin Infrastructure Toolkit"
    echo "https://github.com/TecnoSoul/InfraStack"
}

# Show main help
cmd_help() {
    cat << 'EOF'
InfraStack - Sysadmin Infrastructure Toolkit

Usage: infrastack <category> <command> [options]

Categories & Commands:

  setup                         System setup and configuration
    base                        Install base sysadmin packages
    zsh [username]              Install and configure Zsh with Oh My Zsh

  php                           PHP development tools
    xdebug-check [version]      Check Xdebug status
    xdebug-profile <on|off>     Toggle Xdebug profiler
    xdebug-audit [version]      Audit Xdebug configuration

  health                        Server monitoring
    check                       Run server health check

  hosting                       Virtualmin hosting servers (run with sudo)
    diagnose [site ...]         Find why sites are slow (changes no configuration)
    followup [<site> <ip> ...]  CPU by user, requests from an IP, dead public names
    php-speed <version...>      Unload Xdebug from FPM, enlarge OPcache (preview by default)
    fpm-quiet <user...>         Release idle PHP-FPM workers (preview by default)
    wp-jail                     fail2ban jail for WordPress logins (preview by default)

  containers                    Container deployment
    debian-base                 Debian base container with InfraStack pre-installed
    node-webapp                 Node.js + PM2 + DB (MariaDB/PostgreSQL) container
    nextcloud                   Nextcloud + MariaDB + Redis on Docker
    vaultwarden                 Vaultwarden (Bitwarden-compatible) on Docker
    n8n-ai                      n8n + task runner + PostgreSQL (pgvector) on Docker

  radio                         Radio platform deployment (formerly RadioStack)
    deploy <platform>           Deploy radio platform (azuracast/libretime)
    status                      Check status of radio stations
    update                      Update radio platforms
    backup                      Backup radio station
    logs                        View station logs
    info                        Show detailed information
    remove                      Remove radio station

  Other Commands:
    version                     Show version information
    help                        Show this help message

Examples:
  infrastack setup base
  infrastack setup zsh
  infrastack php xdebug-check
  infrastack php xdebug-profile on 8.2
  infrastack health check
  sudo infrastack hosting diagnose
  sudo infrastack hosting php-speed --apply 8.3 8.4

  # Radio Module (formerly RadioStack)
  infrastack radio deploy azuracast -i 340 -n main-station
  infrastack radio deploy libretime -i 350 -n station1
  infrastack radio status
  infrastack radio status --platform azuracast
  infrastack radio update --ctid 340
  infrastack radio backup --ctid 340
  infrastack radio logs --ctid 340 --follow
  infrastack radio info --ctid 340
  infrastack radio remove --ctid 340

Documentation: /opt/infrastack/docs/
Radio Module Docs: /opt/infrastack/docs/radio/

EOF
}

# Show radio help
cmd_radio_help() {
    cat << 'EOF'
InfraStack Radio Module - Radio Platform Deployment

Usage: infrastack radio <command> [options]

Commands:
  deploy <platform>     Deploy radio platform (azuracast/libretime)
  status               Check status of radio stations
  update               Update radio platforms
  backup               Backup radio station
  logs                 View station logs
  info                 Show detailed information
  remove               Remove radio station

Deploy Options:
  -i, --ctid ID        Container ID (required)
  -n, --name NAME      Station name (required)
  -c, --cores NUM      CPU cores
  -m, --memory MB      Memory in MB
  -q, --quota SIZE     Storage quota (e.g., 500G)
  -p, --ip-suffix NUM  IP address suffix

Status Options:
  -a, --all            Show all containers (default)
  -p, --platform TYPE  Filter by platform (azuracast/libretime)
  -i, --ctid ID        Show specific container

Update Options:
  -i, --ctid ID        Update specific container
  -p, --platform TYPE  Update all of platform type
  -a, --all            Update all containers

Backup Options:
  -i, --ctid ID        Backup specific container
  -a, --all            Backup all containers
  -t, --type TYPE      Backup type: container/application/full
  -l, --list           List available backups

Logs Options:
  -i, --ctid ID        Container ID (required)
  -t, --type TYPE      Log type: container/application/both
  -n, --lines NUM      Number of lines (default: 50)
  -f, --follow         Follow logs in real-time

Info Options:
  -i, --ctid ID        Show container details
  -s, --summary        Show system summary (default)

Remove Options:
  -i, --ctid ID        Container to remove (required)
  -d, --data           Also remove ZFS dataset

Examples:
  infrastack radio deploy azuracast -i 340 -n main
  infrastack radio deploy libretime -i 350 -n station1 -c 4 -m 8192
  infrastack radio status --platform azuracast
  infrastack radio update --ctid 340
  infrastack radio backup --ctid 340 --type full
  infrastack radio logs --ctid 340 --follow
  infrastack radio remove --ctid 340 --data

EOF
}

#=============================================================================
# COMMAND ROUTING
#=============================================================================

# Main command router
main() {
    # Handle no arguments
    if [[ $# -eq 0 ]]; then
        cmd_help
        exit 0
    fi

    local category="$1"
    shift

    case "$category" in
        setup)
            if [[ $# -eq 0 ]]; then
                log_error "Missing setup command"
                echo "Usage: infrastack setup <base|zsh>"
                exit 1
            fi
            local setup_cmd="$1"
            shift
            case "$setup_cmd" in
                base)
                    source "$INFRASTACK_ROOT/scripts/setup/base-packages.sh"
                    ;;
                zsh)
                    source "$INFRASTACK_ROOT/scripts/setup/zsh-setup.sh"
                    ;;
                *)
                    log_error "Unknown setup command: $setup_cmd"
                    echo "Available: base, zsh"
                    exit 1
                    ;;
            esac
            ;;

        php)
            if [[ $# -eq 0 ]]; then
                log_error "Missing PHP command"
                echo "Usage: infrastack php <xdebug-check|xdebug-profile|xdebug-audit>"
                exit 1
            fi
            local php_cmd="$1"
            shift
            case "$php_cmd" in
                xdebug-check)
                    source "$INFRASTACK_ROOT/scripts/php/xdebug-check.sh"
                    ;;
                xdebug-profile)
                    source "$INFRASTACK_ROOT/scripts/php/xdebug-profile.sh"
                    ;;
                xdebug-audit)
                    source "$INFRASTACK_ROOT/scripts/php/xdebug-audit.sh"
                    ;;
                *)
                    log_error "Unknown PHP command: $php_cmd"
                    echo "Available: xdebug-check, xdebug-profile, xdebug-audit"
                    exit 1
                    ;;
            esac
            ;;

        health|monitor|monitoring)
            if [[ $# -eq 0 || "$1" == "check" ]]; then
                source "$INFRASTACK_ROOT/scripts/monitoring/health-check.sh"
            else
                log_error "Unknown monitoring command: $1"
                echo "Available: check"
                exit 1
            fi
            ;;
            
        hosting)
            local sub="${1:-}"
            case "$sub" in
                diagnose|followup|php-speed|fpm-quiet|wp-jail)
                    shift
                    bash "$INFRASTACK_ROOT/scripts/hosting/$sub.sh" "$@"
                    ;;
                *)
                    [[ -z "$sub" ]] || log_error "Unknown hosting command: $sub"
                    echo "Usage: infrastack hosting <diagnose|followup|php-speed|fpm-quiet|wp-jail> [options]"
                    exit 1
                    ;;
            esac
            ;;

        containers)
            if [[ $# -eq 0 ]]; then
                log_error "Missing containers command"
                echo "Usage: infrastack containers <debian-base|node-webapp|nextcloud|vaultwarden|n8n-ai>"
                exit 1
            fi
            local sub="$1"; shift
            case "$sub" in
                debian-base)  bash "$INFRASTACK_ROOT/scripts/containers/debian-base.sh"  "$@" ;;
                node-webapp)  bash "$INFRASTACK_ROOT/scripts/containers/node-webapp.sh"  "$@" ;;
                nextcloud)    bash "$INFRASTACK_ROOT/scripts/containers/nextcloud.sh"     "$@" ;;
                vaultwarden)  bash "$INFRASTACK_ROOT/scripts/containers/vaultwarden.sh"  "$@" ;;
                n8n-ai)       bash "$INFRASTACK_ROOT/scripts/containers/n8n-ai.sh"       "$@" ;;
                *)  log_error "Unknown container type: $sub"; exit 1 ;;
            esac
            ;;


        radio)
            # Radio module (formerly RadioStack)
            if [[ $# -eq 0 ]]; then
                cmd_radio_help
                exit 0
            fi

            local radio_cmd="$1"
            shift

            case "$radio_cmd" in
                deploy)
                    if [[ $# -eq 0 ]]; then
                        log_error "Missing platform for deploy"
                        echo "Usage: infrastack radio deploy <azuracast|libretime> [options]"
                        exit 1
                    fi
                    bash "$INFRASTACK_ROOT/scripts/radio/platforms/deploy.sh" "$@"
                    ;;
                status)
                    bash "$INFRASTACK_ROOT/scripts/radio/tools/status.sh" "$@"
                    ;;
                update)
                    bash "$INFRASTACK_ROOT/scripts/radio/tools/update.sh" "$@"
                    ;;
                backup)
                    bash "$INFRASTACK_ROOT/scripts/radio/tools/backup.sh" "$@"
                    ;;
                logs)
                    bash "$INFRASTACK_ROOT/scripts/radio/tools/logs.sh" "$@"
                    ;;
                info)
                    bash "$INFRASTACK_ROOT/scripts/radio/tools/info.sh" "$@"
                    ;;
                remove)
                    bash "$INFRASTACK_ROOT/scripts/radio/tools/remove.sh" "$@"
                    ;;
                help|--help|-h)
                    cmd_radio_help
                    ;;
                *)
                    log_error "Unknown radio command: $radio_cmd"
                    echo ""
                    echo "Available commands: deploy, status, update, backup, logs, info, remove"
                    echo "Run 'infrastack radio help' for more information"
                    exit 1
                    ;;
            esac
            ;;

        version|--version|-v)
            cmd_version
            ;;

        help|--help|-h)
            cmd_help
            ;;

        *)
            log_error "Unknown category: $category"
            echo ""
            echo "Available categories: setup, php, health, hosting, containers, radio"
            echo "Run 'infrastack help' for more information"
            exit 1
            ;;
    esac
}

# Execute main function
main "$@"
