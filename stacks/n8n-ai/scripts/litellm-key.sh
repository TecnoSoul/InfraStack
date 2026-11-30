#!/bin/bash
#=============================================================================
# InfraStack — stack n8n-ai
# Crea una clave virtual de LiteLLM (para n8n u otro cliente) con tope de gasto
# mensual, límite de pedidos por minuto y modelos permitidos. Imprime la clave
# una sola vez: guardala en Vaultwarden y en la credencial de n8n.
#
# El pedido corre dentro del contenedor de LiteLLM, con la master key que ya
# tiene en su entorno: la master key no pasa por la línea de comandos.
#
# Uso: scripts/litellm-key.sh [--alias n8n] [--budget 5] [--rpm 30] [--models chat-small]
#=============================================================================
set -euo pipefail

STACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ALIAS="n8n"
BUDGET="5"
RPM="30"
MODELS="chat-small"

while [[ $# -gt 0 ]]; do
    case $1 in
        --alias)  ALIAS="$2"; shift 2 ;;
        --budget) BUDGET="$2"; shift 2 ;;
        --rpm)    RPM="$2"; shift 2 ;;
        --models) MODELS="$2"; shift 2 ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "Opción desconocida: $1" >&2; exit 1 ;;
    esac
done

cd "$STACK_DIR"
docker compose exec -T litellm sh -c 'command -v python3 >/dev/null && exec python3 - "$@" || exec python - "$@"' \
    _ "$ALIAS" "$BUDGET" "$RPM" "$MODELS" <<'PY'
import json, os, sys, urllib.request, urllib.error
alias, budget, rpm, models = sys.argv[1], float(sys.argv[2]), int(sys.argv[3]), sys.argv[4].split(",")
body = json.dumps({
    "key_alias": alias,
    "models": models,
    "max_budget": budget,          # USD
    "budget_duration": "30d",      # se reinicia cada 30 días
    "rpm_limit": rpm,
}).encode()
req = urllib.request.Request(
    "http://localhost:4000/key/generate", data=body,
    headers={"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"],
             "Content-Type": "application/json"})
try:
    data = json.load(urllib.request.urlopen(req, timeout=30))
except urllib.error.HTTPError as e:
    sys.exit(f"LiteLLM respondió {e.code}: {e.read().decode()[:300]}")
print(f"Clave para '{alias}' (modelos: {', '.join(models)}; tope USD {budget:g} cada 30 días; {rpm} pedidos/min):")
print(data["key"])
PY
