#!/usr/bin/env bash
# Prueba de extremo a extremo.
# Uso: ADMIN_PASSWORD=... OPERADOR_PASSWORD=... ./scripts/e2e.sh <URL base>
set -euo pipefail
BASE="${1:?Indica la URL base, por ejemplo http://localhost:8080}"
: "${ADMIN_PASSWORD:?}" "${OPERADOR_PASSWORD:?}"
RUN="$(date +%s)"
BODY="$(mktemp)"
trap 'rm -f "$BODY"' EXIT

# call <codigo esperado> <metodo> <ruta> [token] [json]
call() {
  local want="$1" method="$2" path="$3" token="${4:-}" json="${5:-}" code
  local args=(-sS -m 20 -o "$BODY" -w '%{http_code}' -X "$method" "$BASE$path")
  if [[ -n "$token" ]]; then args+=(-H "Authorization: Bearer $token"); fi
  if [[ -n "$json" ]]; then args+=(-H 'Content-Type: application/json' --data-raw "$json"); fi
  code=$(curl "${args[@]}")
  if [[ "$code" != "$want" ]]; then
    echo "FALLA  $method $path -> $code (se esperaba $want)"
    cat "$BODY"
    echo
    exit 1
  fi
  echo "OK     $method $path -> $code"
}
login() {
  call 200 POST /api/auth/login "" "$(jq -nc --arg e "$1" --arg p "$2" '{email:$e,password:$p}')"
  TOKEN=$(jq -r .token "$BODY")
}

echo "== Seguridad y cuentas"
call 401 GET /api/reportes
PASS="$(openssl rand -hex 8)"
CIUDADANO="ciudadano-$RUN@example.com"
BRIGADISTA="brigadista-$RUN@example.com"
call 201 POST /api/auth/register "" "$(jq -nc --arg e "$CIUDADANO" --arg p "$PASS" '{nombre:"Ciudadano Demo",email:$e,password:$p}')"
call 201 POST /api/auth/register "" "$(jq -nc --arg e "$BRIGADISTA" --arg p "$PASS" '{nombre:"Brigadista Demo",email:$e,password:$p}')"
login "$CIUDADANO" "$PASS"; T_CIU="$TOKEN"
login "$BRIGADISTA" "$PASS"; T_TMP="$TOKEN"
call 200 GET /api/usuarios/me "$T_TMP"; BRIGADISTA_ID=$(jq -r .id "$BODY")
login admin@incendios.cl "$ADMIN_PASSWORD"; T_ADM="$TOKEN"
login operador@incendios.cl "$OPERADOR_PASSWORD"; T_OPE="$TOKEN"

echo "== Brigada"
call 201 POST /api/brigadas "$T_ADM" "$(jq -nc --arg n "Brigada $RUN" '{nombre:$n,zona:"Valparaiso",activa:true}')"
BRIGADA_ID=$(jq -r .id "$BODY")
call 200 PUT "/api/usuarios/$BRIGADISTA_ID" "$T_ADM" "{\"rol\":\"BRIGADISTA\",\"brigadaId\":$BRIGADA_ID}"
login "$BRIGADISTA" "$PASS"; T_BRI="$TOKEN"

echo "== Reporte -> SQS -> foco"
call 400 POST /api/reportes "$T_CIU" '{"descripcion":"Humo","latitud":120,"longitud":-71.6}'
call 201 POST /api/reportes "$T_CIU" '{"descripcion":"Humo en el cerro","latitud":-33.04,"longitud":-71.61}'
REPORTE_ID=$(jq -r .id "$BODY")
FOCO_ID=""
for _ in $(seq 20); do
  call 200 GET /api/focos "$T_OPE" >/dev/null
  FOCO_ID=$(jq -r --argjson r "$REPORTE_ID" '[(if type=="array" then . else .content end)[] | select(.reporteId==$r) | .id][0] // empty' "$BODY")
  if [[ -n "$FOCO_ID" ]]; then break; fi
  sleep 2
done
if [[ -z "$FOCO_ID" ]]; then echo "FALLA  el consumidor no creo el foco"; exit 1; fi
echo "OK     SQS: el reporte $REPORTE_ID creo el foco $FOCO_ID"

echo "== Gestion del foco"
call 403 PUT "/api/focos/$FOCO_ID/confirmar" "$T_CIU"
call 200 PUT "/api/focos/$FOCO_ID/confirmar" "$T_OPE"
call 200 GET "/api/reportes/$REPORTE_ID" "$T_CIU"
if [[ "$(jq -r .estado "$BODY")" != "CONFIRMADO" ]]; then echo "FALLA  el reporte no quedo CONFIRMADO"; exit 1; fi
echo "OK     ms-monitoreo actualizo el reporte en ms-reportes"
call 201 POST "/api/focos/$FOCO_ID/asignaciones" "$T_OPE" "{\"brigadaId\":$BRIGADA_ID}"
call 409 POST "/api/focos/$FOCO_ID/asignaciones" "$T_OPE" "{\"brigadaId\":$BRIGADA_ID}"
call 409 PUT "/api/focos/$FOCO_ID/avance" "$T_BRI" '{"estado":"EXTINGUIDO"}'
call 200 PUT "/api/focos/$FOCO_ID/avance" "$T_BRI" '{"estado":"CONTROLADO"}'
call 200 PUT "/api/focos/$FOCO_ID/avance" "$T_BRI" '{"estado":"EXTINGUIDO"}'

echo "== Balanceo: replicas que respondieron"
for _ in $(seq 12); do
  curl -sS -m 20 -o /dev/null -D - -H "Authorization: Bearer $T_OPE" "$BASE/api/reportes" |
    tr -d '\r' | awk 'tolower($1)=="x-instance:" {print $2}'
done | sort | uniq -c
echo "FLUJO COMPLETO OK"
