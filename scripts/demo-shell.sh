#!/usr/bin/env bash
# Abre una terminal de bash lista para la demo, sin mostrar claves ni tokens.
# Uso: ./scripts/demo-shell.sh <URL base>
# Deja disponibles: API, ADMIN_PASSWORD, OPERADOR_PASSWORD, TOKEN (operador) y TOKEN_CIUDADANO.
# Los tokens duran 60 minutos. Para renovarlos, escribe exit y ejecuta el script otra vez.
set -euo pipefail
cd "$(dirname "$0")/.."
API="${1:?Indica la URL base, por ejemplo http://localhost:8080}"
API="${API%/}"

# Lee una clave sin mostrarla y quita lo que algunas terminales agregan al pegar.
pedir() {
  local valor
  while true; do
    read -rsp "Clave del $1 (no se vera): " valor; echo
    valor="${valor//$'\e[200~'/}"
    valor="${valor//$'\e[201~'/}"
    valor="${valor//[[:space:]]/}"
    if [[ "$valor" =~ ^[0-9a-f]{16}$ ]]; then break; fi
    echo "Formato incorrecto: se recibieron ${#valor} caracteres y deben ser 16 (0-9 y a-f). Copia el valor descifrado."
  done
  REPLY="$valor"
}
if [[ -z "${ADMIN_PASSWORD:-}" ]]; then pedir ADMIN; ADMIN_PASSWORD="$REPLY"; fi
if [[ -z "${OPERADOR_PASSWORD:-}" ]]; then pedir OPERADOR; OPERADOR_PASSWORD="$REPLY"; fi
export API ADMIN_PASSWORD OPERADOR_PASSWORD

# Los datos viajan por stdin para que las claves no aparezcan en la lista de procesos.
post() { curl -fsS -m 20 -H 'Content-Type: application/json' --data-binary @- "$API$1"; }
login() { EMAIL="$1" CLAVE="$2" jq -nc '{email: env.EMAIL, password: env.CLAVE}' | post /api/auth/login | jq -er .token; }

login admin@incendios.cl "$ADMIN_PASSWORD" >/dev/null ||
  { echo "ERROR: no se pudo iniciar sesion como ADMIN. Revisa /incendios/admin-password."; exit 1; }
TOKEN=$(login operador@incendios.cl "$OPERADOR_PASSWORD") ||
  { echo "ERROR: no se pudo iniciar sesion como OPERADOR. Revisa /incendios/operador-password."; exit 1; }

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
