#!/bin/bash
#=============================================================================
# InfraStack — stack n8n-ai
# Fija la imagen de LiteLLM en .env por versión + digest, solo si esa versión
# lleva publicada al menos MIN_AGE_DAYS días (por defecto 14).
#
# Por qué: en 2026 la cadena de publicación de LiteLLM se comprometió dos veces.
# En octubre, el propio pipeline publicó y firmó una versión maliciosa, y los tags
# móviles (latest, main-stable) apuntaron a ella unas horas. Una versión con
# semanas de publicada y fijada por digest no cambia por debajo.
#
# Uso: scripts/pin-litellm.sh <versión>          (ej. 1.110.4)
#      MIN_AGE_DAYS=21 scripts/pin-litellm.sh 1.110.4
#      FORCE=1 scripts/pin-litellm.sh 1.111.1     (saltea el control de edad)
#=============================================================================
set -euo pipefail

STACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="$STACK_DIR/.env"
REPO="ghcr.io/berriai/litellm"
MIN_AGE_DAYS="${MIN_AGE_DAYS:-14}"
# Índice de imagen comprometido el 2026-10-21 (v1.107.0 y tags móviles)
BAD_DIGESTS="sha256:1bbcb1443bc962e45f5aad53fe3d2c30600e0379715fb6c664cdd3ac126c339e"

die() { echo "pin-litellm: $*" >&2; exit 1; }

VERSION="${1:-}"
[[ -n "$VERSION" ]] || die "uso: $0 <versión>   (ej. 1.110.4)"
VERSION="${VERSION#v}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "versión inválida: $VERSION (sin -rc, -dev ni sufijos)"
[[ -f "$ENV_FILE" ]] || die "no existe $ENV_FILE"
for cmd in curl docker; do command -v "$cmd" >/dev/null || die "falta $cmd"; done

# 1. Fecha de publicación en GitHub (la release, no el tag)
published=""
for tag in "v$VERSION" "$VERSION"; do
    json=$(curl -fsSL "https://api.github.com/repos/BerriAI/litellm/releases/tags/$tag" 2>/dev/null) || continue
    if grep -q '"prerelease": *true' <<<"$json"; then
        die "$tag es una pre-release"
    fi
    published=$(grep -o '"published_at": *"[^"]*"' <<<"$json" | head -1 | sed 's/.*"\([^"]*\)"$/\1/')
    [[ -n "$published" ]] && break
done
[[ -n "$published" ]] || die "no encuentro la release $VERSION en github.com/BerriAI/litellm"

age_days=$(( ( $(date +%s) - $(date -d "$published" +%s) ) / 86400 ))
echo "LiteLLM $VERSION publicada el $published (hace $age_days días)"
if (( age_days < MIN_AGE_DAYS )); then
    if [[ "${FORCE:-}" == 1 ]]; then
        echo "AVISO: tiene menos de $MIN_AGE_DAYS días; sigo porque FORCE=1" >&2
    else
        die "tiene menos de $MIN_AGE_DAYS días. Elegí una versión anterior, o FORCE=1 si sabés por qué"
    fi
fi

# 2. Bajar la imagen y tomar su digest
docker pull "$REPO:$VERSION" >/dev/null
digest=$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$REPO:$VERSION" \
    | grep "^$REPO@sha256:" | head -1 | cut -d@ -f2)
[[ -n "$digest" ]] || die "no pude obtener el digest de $REPO:$VERSION"
for bad in $BAD_DIGESTS; do
    [[ "$digest" == "$bad" ]] && die "el digest $digest es uno de los comprometidos conocidos"
done

# 3. Escribirlo en .env
ref="$REPO:$VERSION@$digest"
if grep -q '^LITELLM_IMAGE=' "$ENV_FILE"; then
    sed -i "s|^LITELLM_IMAGE=.*|LITELLM_IMAGE=$ref|" "$ENV_FILE"
else
    echo "LITELLM_IMAGE=$ref" >> "$ENV_FILE"
fi
echo "Fijada: $ref"
echo "Revisá avisos de seguridad antes de actualizar: https://docs.litellm.ai/blog/tags/security"
