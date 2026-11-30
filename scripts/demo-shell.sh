#!/usr/bin/env bash
# Abre una terminal de bash lista para la demo, sin mostrar claves ni tokens.
# Uso: ./scripts/demo-shell.sh <URL base>
# Deja disponibles: API, ADMIN_PASSWORD, OPERADOR_PASSWORD, TOKEN (operador) y TOKEN_CIUDADANO.
# Los tokens duran 60 minutos. Para renovarlos, escribe exit y ejecuta el script otra vez.
set -euo pipefail
cd "$(dirname "$0")/.."
API="${1:?Indica la URL base, por ejemplo http://localhost:8080}"
API="${API%/}"

if [[ -z "${ADMIN_PASSWORD:-}" ]]; then read -rsp "Clave del admin (no se vera): " ADMIN_PASSWORD; echo; fi
if [[ -z "${OPERADOR_PASSWORD:-}" ]]; then read -rsp "Clave del operador (no se vera): " OPERADOR_PASSWORD; echo; fi
export API ADMIN_PASSWORD OPERADOR_PASSWORD

# Los datos viajan por stdin para que las claves no aparezcan en la lista de procesos.
post() { curl -fsS -m 20 -H 'Content-Type: application/json' --data-binary @- "$API$1"; }
login() { EMAIL="$1" CLAVE="$2" jq -nc '{email: env.EMAIL, password: env.CLAVE}' | post /api/auth/login | jq -er .token; }

TOKEN=$(login operador@incendios.cl "$OPERADOR_PASSWORD")
login admin@incendios.cl "$ADMIN_PASSWORD" >/dev/null

CORREO="demo-$(date +%s)@example.com"
PASE=$(openssl rand -hex 12)
EMAIL="$CORREO" CLAVE="$PASE" jq -nc '{nombre: "Ciudadano Demo", email: env.EMAIL, password: env.CLAVE}' |
  post /api/auth/register >/dev/null
TOKEN_CIUDADANO=$(login "$CORREO" "$PASE")
export TOKEN TOKEN_CIUDADANO

echo "Listo para grabar. No uses env, export ni set: mostrarian las claves."
export PS1='demo$ '
# Sin historial ni archivos de configuracion personales.
unset HISTFILE
exec bash --noprofile --norc
