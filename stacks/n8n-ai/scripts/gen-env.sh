#!/bin/bash
#=============================================================================
# InfraStack — stack n8n-ai
# Genera .env a partir de .env.example reemplazando cada __GENERATE__ por un
# secreto aleatorio (y cada __GENERATE_SK__ por uno con prefijo "sk-"). No pisa un .env existente.
#
# Uso: scripts/gen-env.sh [--host n8n.midominio.com] [--tunnel-token-file FILE]
#
#   --tunnel-token-file FILE  Activa Cloudflare Tunnel (COMPOSE_PROFILES=tunnel,
#                             n8n atado a 127.0.0.1) con el token leído de FILE.
#                             Con "-" lo lee de stdin. Nunca pasar el token como
#                             argumento: quedaría en el historial y en ps.
#=============================================================================
set -euo pipefail

STACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXAMPLE="$STACK_DIR/.env.example"
TARGET="$STACK_DIR/.env"
HOST=""
TOKEN_FILE=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --host) HOST="$2"; shift 2 ;;
        --tunnel-token-file) TOKEN_FILE="$2"; shift 2 ;;
        -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; exit 1 ;;
    esac
done

if [[ -f "$TARGET" ]]; then
    echo "Ya existe $TARGET — no lo piso. Borralo a mano si querés regenerarlo." >&2
    exit 1
fi

command -v openssl >/dev/null || { echo "Falta openssl" >&2; exit 1; }

TOKEN=""
if [[ -n "$TOKEN_FILE" ]]; then
    if [[ "$TOKEN_FILE" == "-" ]]; then
        IFS= read -r TOKEN || true
    else
        IFS= read -r TOKEN < "$TOKEN_FILE" || true
    fi
    TOKEN="${TOKEN//[[:space:]]/}"
    # Los tokens de túnel son base64: cualquier otra cosa es un error de copiado
    if [[ ! "$TOKEN" =~ ^[A-Za-z0-9+/=_-]{40,}$ ]]; then
        echo "El token del túnel está vacío o no parece válido" >&2
        exit 1
    fi
fi

umask 077
while IFS= read -r line; do
    while [[ "$line" == *__GENERATE_SK__* ]]; do
        line="${line/__GENERATE_SK__/sk-$(openssl rand -hex 32)}"
    done
    while [[ "$line" == *__GENERATE__* ]]; do
        line="${line/__GENERATE__/$(openssl rand -hex 32)}"
    done
    echo "$line"
done < "$EXAMPLE" > "$TARGET"

if [[ -n "$HOST" ]]; then
    sed -i \
        -e "s|^N8N_HOST=.*|N8N_HOST=${HOST}|" \
        -e "s|^N8N_PUBLIC_URL=.*|N8N_PUBLIC_URL=https://${HOST}/|" \
        "$TARGET"
fi

if [[ -n "$TOKEN" ]]; then
    sed -i \
        -e "s|^COMPOSE_PROFILES=.*|COMPOSE_PROFILES=tunnel|" \
        -e "s|^N8N_BIND_ADDR=.*|N8N_BIND_ADDR=127.0.0.1|" \
        -e "s|^CLOUDFLARE_TUNNEL_TOKEN=.*|CLOUDFLARE_TUNNEL_TOKEN=${TOKEN}|" \
        "$TARGET"
    echo "Cloudflare Tunnel activado (COMPOSE_PROFILES=tunnel, n8n en 127.0.0.1)"
fi

echo "Listo: $TARGET (permisos 600)"
echo "Guardá N8N_ENCRYPTION_KEY en Vaultwarden: grep ^N8N_ENCRYPTION_KEY= $TARGET"
