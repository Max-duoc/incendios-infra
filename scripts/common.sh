#!/usr/bin/env bash
# Funciones comunes. Requiere aws CLI v2, jq y credenciales del Learner Lab.
set -euo pipefail

export AWS_REGION="${AWS_REGION:-us-east-1}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""
STACK_NAME="${STACK_NAME:-incendios}"

stack_output() {
  aws cloudformation describe-stacks --stack-name "$STACK_NAME" \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue | [0]" --output text
}

# ssm_run <instance-id> <script>: ejecuta el script como root en el EC2 (sin abrir SSH)
# y muestra su salida. Falla si el script falla.
ssm_run() {
  local instance="$1" script="$2" params id status="Pending" i
  # Se envuelve en base64 para usar bash sin problemas de comillas.
  params=$(jq -n --arg b64 "$(printf '%s' "$script" | base64 -w0)" \
    '{commands: ["echo \($b64) | base64 -d > /tmp/ssm-$$.sh && bash /tmp/ssm-$$.sh; rc=$?; rm -f /tmp/ssm-$$.sh; exit $rc"], executionTimeout: ["900"]}')
  id=$(aws ssm send-command --instance-ids "$instance" --document-name AWS-RunShellScript \
    --parameters "$params" --query Command.CommandId --output text)
  for ((i = 0; i < 190; i++)); do
    sleep 5
    status=$(aws ssm get-command-invocation --command-id "$id" --instance-id "$instance" \
      --query Status --output text 2>/dev/null || echo Pending)
    case "$status" in
      Success | Failed | Cancelled | TimedOut) break ;;
    esac
  done
  aws ssm get-command-invocation --command-id "$id" --instance-id "$instance" \
    --query StandardOutputContent --output text
  if [[ "$status" != "Success" ]]; then
    echo "ERROR: el comando remoto termino en estado $status" >&2
    aws ssm get-command-invocation --command-id "$id" --instance-id "$instance" \
      --query StandardErrorContent --output text >&2 || true
    return 1
  fi
}

wait_ssm() {
  local instance="$1" ping i
  for ((i = 0; i < 60; i++)); do
    ping=$(aws ssm describe-instance-information \
      --filters "Key=InstanceIds,Values=$instance" \
      --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null || true)
    if [[ "$ping" == "Online" ]]; then
      ssm_run "$instance" 'for i in $(seq 60); do [ -f /opt/incendios/.ready ] && exit 0; sleep 5; done; echo "Docker no quedo listo"; exit 1'
      return
    fi
    sleep 5
  done
  echo "ERROR: $instance no aparece en SSM" >&2
  return 1
}

mask() {
  if [[ "${GITHUB_ACTIONS:-}" == "true" ]]; then echo "::add-mask::$1"; fi
}
