#!/usr/bin/env bash
# Levanta el sistema completo en local. Crea .env con claves aleatorias la primera vez.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ ! -f .env ]]; then
  umask 077
  {
    echo "DB_PASSWORD=$(openssl rand -hex 16)"
    echo "JWT_SECRET=$(openssl rand -hex 32)"
    echo "ADMIN_PASSWORD=$(openssl rand -hex 8)"
    echo "OPERADOR_PASSWORD=$(openssl rand -hex 8)"
  } > .env
  echo "Creado .env (no se sube a Git)"
fi

docker compose up -d "$@"
docker compose ps
