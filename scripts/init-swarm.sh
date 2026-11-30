#!/usr/bin/env bash
# Inicia Swarm en el manager y une el worker. Se puede ejecutar mas de una vez.
source "$(dirname "$0")/common.sh"

MANAGER=$(stack_output ManagerInstanceId)
WORKER=$(stack_output WorkerInstanceId)
MANAGER_IP=$(stack_output ManagerPrivateIp)

wait_ssm "$MANAGER"
wait_ssm "$WORKER"

ssm_run "$MANAGER" "
set -eu
if [ \"\$(docker info --format '{{.Swarm.LocalNodeState}}')\" != active ]; then
  docker swarm init --advertise-addr $MANAGER_IP >/dev/null
  echo 'Swarm iniciado'
else
  echo 'Swarm ya estaba activo'
fi"

TOKEN=$(ssm_run "$MANAGER" "docker swarm join-token -q worker" | tr -d '[:space:]')
mask "$TOKEN"

ssm_run "$WORKER" "
set -eu
if [ \"\$(docker info --format '{{.Swarm.LocalNodeState}}')\" != active ]; then
  docker swarm join --token $TOKEN $MANAGER_IP:2377
else
  echo 'El worker ya pertenece al cluster'
fi"

ssm_run "$MANAGER" "docker node ls"
