#!/usr/bin/env bash
# Despliega stack.yml en Swarm. Requiere que las tres imagenes ya esten en ECR.
source "$(dirname "$0")/common.sh"
cd "$(dirname "$0")/.."

for svc in ms-usuarios ms-reportes ms-monitoreo; do
  if ! aws ecr describe-images --repository-name "incendios/$svc" --image-ids imageTag=latest >/dev/null 2>&1; then
    echo "AVISO: falta la imagen de $svc en ECR. Ejecuta su pipeline y vuelve a lanzar este workflow."
    echo "El stack NO se desplego."
    exit 0
  fi
done

ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT.dkr.ecr.$AWS_REGION.amazonaws.com"
MANAGER=$(stack_output ManagerInstanceId)

ssm_run "$MANAGER" "
set -eu
cd /opt/incendios
echo $(base64 -w0 stack.yml) | base64 -d > stack.yml
echo $(base64 -w0 init-db.sql) | base64 -d > init-db.sql

# Los secretos van de Parameter Store a Docker secrets sin pasar por GitHub.
for n in db-password jwt-secret admin-password operador-password; do
  s=incendios_\$(echo \$n | tr - _)
  if ! docker secret inspect \$s >/dev/null 2>&1; then
    v=\$(aws ssm get-parameter --region $AWS_REGION --name /incendios/\$n --with-decryption --query Parameter.Value --output text)
    printf '%s' \"\$v\" | docker secret create \$s - >/dev/null
  fi
done

aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $REGISTRY >/dev/null 2>&1

export REGISTRY=$REGISTRY AWS_REGION=$AWS_REGION QUEUE_URL='$(stack_output QueueUrl)'
export EDGE_PRIVATE_IP=$(stack_output EdgePrivateIp) MANAGER_PRIVATE_IP=$(stack_output ManagerPrivateIp)

deploy() { docker stack deploy --with-registry-auth --detach=true -c stack.yml incendios >/dev/null; }
wait_ready() {
  for i in \$(seq 60); do
    pend=\$(docker stack services incendios --format '{{.Replicas}}' | awk '{split(\$1,a,\"/\"); if (a[1]!=a[2]) n++} END {print n+0}')
    [ \"\$pend\" = 0 ] && return 0
    sleep 5
  done
  return 1
}

# La primera vez parte con 1 replica, para que dos no creen las tablas a la vez.
if ! docker service inspect incendios_ms-usuarios >/dev/null 2>&1; then
  REPLICAS=1 deploy
  sleep 30
  wait_ready || { docker stack ps incendios --no-trunc | head -20; exit 1; }
fi
REPLICAS=2 deploy
sleep 15
wait_ready || { docker stack ps incendios --no-trunc | head -20; exit 1; }
docker stack services incendios
"
