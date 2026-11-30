#!/bin/bash
#=============================================================================
# InfraStack — stack n8n-ai
# Activa el profile "ai" (LiteLLM) en un stack ya desplegado. Se puede correr
# más de una vez: solo agrega lo que falta.
#
#   1. Suma a .env las variables de LiteLLM que falten (con secretos nuevos).
#   2. Escribe la clave de Mistral desde un archivo o stdin (nunca como argumento).
#   3. Crea la base y el usuario "litellm" en el Postgres del stack, aislados de
#      la base de n8n.
#   4. Fija la imagen de LiteLLM (scripts/pin-litellm.sh).
#   5. Agrega "ai" a COMPOSE_PROFILES y levanta el contenedor.
#
# Uso: scripts/enable-ai.sh --litellm-version 1.110.4 --mistral-key-file /root/mistral.key
#      cat /root/mistral.key | scripts/enable-ai.sh --litellm-version 1.110.4 --mistral-key-file -
#=============================================================================
set -euo pipefail

STACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$STACK_DIR/.env"
VERSION=""
KEY_FILE=""

die() { echo "enable-ai: $*" >&2; exit 1; }
step() { echo "==> $*"; }

while [[ $# -gt 0 ]]; do
    case $1 in
        --litellm-version) VERSION="$2"; shift 2 ;;
        --mistral-key-file) KEY_FILE="$2"; shift 2 ;;
        -h|--help) sed -n '2,17p' "$0"; exit 0 ;;
        *) die "opción desconocida: $1" ;;
    esac
done

[[ -f "$ENV_FILE" ]] || die "no existe $ENV_FILE (correr primero scripts/gen-env.sh)"
[[ -n "$VERSION" ]] || die "falta --litellm-version (ver README: regla de las dos semanas)"
command -v openssl >/dev/null || die "falta openssl"
cd "$STACK_DIR"

get_var() { grep -E "^$1=" "$ENV_FILE" | head -1 | cut -d= -f2- || true; }
set_var() {
    if grep -qE "^$1=" "$ENV_FILE"; then
        sed -i "s|^$1=.*|$1=$2|" "$ENV_FILE"
    else
        echo "$1=$2" >> "$ENV_FILE"
    fi
}
ensure_var() {   # crea la variable solo si falta o está vacía
    [[ -n "$(get_var "$1")" ]] || set_var "$1" "$2"
}

# 1. Variables
step "Variables de LiteLLM en .env"
if ! grep -q '^# --- IA: LiteLLM' "$ENV_FILE"; then
    printf '\n# --- IA: LiteLLM (profile "ai"), agregado por enable-ai.sh -------------------\n' >> "$ENV_FILE"
fi
ensure_var LITELLM_MASTER_KEY "sk-$(openssl rand -hex 32)"
ensure_var LITELLM_SALT_KEY "sk-$(openssl rand -hex 32)"
ensure_var LITELLM_DB_NAME litellm
ensure_var LITELLM_DB_USER litellm
ensure_var LITELLM_DB_PASSWORD "$(openssl rand -hex 32)"
grep -q '^LITELLM_IMAGE=' "$ENV_FILE" || echo "LITELLM_IMAGE=" >> "$ENV_FILE"

# 2. Clave de Mistral
if [[ -n "$KEY_FILE" ]]; then
    if [[ "$KEY_FILE" == "-" ]]; then IFS= read -r key || true; else IFS= read -r key < "$KEY_FILE" || true; fi
    key="${key//[[:space:]]/}"
    [[ "$key" =~ ^[A-Za-z0-9_-]{20,}$ ]] || die "la clave de Mistral está vacía o no parece válida"
    set_var MISTRAL_API_KEY "$key"
fi
[[ -n "$(get_var MISTRAL_API_KEY)" ]] || die "falta la clave de Mistral: pasala con --mistral-key-file"
chmod 600 "$ENV_FILE"

# 3. Base de datos aislada
step "Base y usuario de LiteLLM en Postgres"
pg_user=$(get_var POSTGRES_USER)
n8n_db=$(get_var POSTGRES_DB)
n8n_user=$(get_var POSTGRES_NON_ROOT_USER)
docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U "$pg_user" -d postgres \
    -v db="$(get_var LITELLM_DB_NAME)" -v usr="$(get_var LITELLM_DB_USER)" \
    -v pass="$(get_var LITELLM_DB_PASSWORD)" -v n8n_db="$n8n_db" -v n8n_user="$n8n_user" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN', :'usr')
 WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'usr')\gexec
SELECT format('ALTER ROLE %I PASSWORD %L', :'usr', :'pass')\gexec
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'usr')
 WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db')\gexec
-- Cada uno entra solo a su base
SELECT format('REVOKE CONNECT ON DATABASE %I FROM PUBLIC', :'db')\gexec
SELECT format('GRANT CONNECT ON DATABASE %I TO %I', :'db', :'usr')\gexec
SELECT format('REVOKE CONNECT ON DATABASE %I FROM PUBLIC', :'n8n_db')\gexec
SELECT format('GRANT CONNECT ON DATABASE %I TO %I', :'n8n_db', :'n8n_user')\gexec
SQL

# 4. Imagen fijada
step "Imagen de LiteLLM"
"$STACK_DIR/scripts/pin-litellm.sh" "$VERSION"

# 5. Profile y arranque
step "Profile ai"
profiles=$(get_var COMPOSE_PROFILES)
if [[ ",$profiles," != *",ai,"* ]]; then
    set_var COMPOSE_PROFILES "${profiles:+$profiles,}ai"
fi
docker compose up -d

step "Esperando a LiteLLM (hasta 3 minutos)"
for _ in $(seq 1 36); do
    state=$(docker compose ps --format '{{.Service}} {{.Health}}' 2>/dev/null | awk '$1=="litellm"{print $2}')
    [[ "$state" == "healthy" ]] && { echo "LiteLLM listo."; break; }
    sleep 5
done
[[ "${state:-}" == "healthy" ]] || die "LiteLLM no quedó healthy: docker compose logs litellm"

echo
echo "Siguiente: scripts/litellm-key.sh  (clave virtual para n8n, con tope de gasto)"
echo "Guardá LITELLM_MASTER_KEY y LITELLM_SALT_KEY de .env en Vaultwarden."
