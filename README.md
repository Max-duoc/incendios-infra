# Infraestructura – Incendios forestales (JVY0101, EP3)

Crea la infraestructura en AWS Academy, inicia Docker Swarm y despliega los microservicios.

## Arquitectura

```
Cliente (Postman)
   │ HTTPS + Bearer JWT
   ▼
AWS API Gateway ──► Lambda Authorizer (valida el JWT)
   │ agrega X-Origin-Verify
   ▼
EC2 "edge": Spring Cloud Gateway (8080) + Eureka (8761)
   │ red privada
   ▼
Docker Swarm: EC2 manager + EC2 worker
   ├─ ms-usuarios  (8083)  login, JWT y brigadas
   ├─ ms-reportes  (8081)  ──► SQS incendios-reportes ──► ms-monitoreo
   ├─ ms-monitoreo (8082)  focos y asignaciones            (3 fallos → DLQ)
   └─ postgres (solo en el manager; una base por microservicio)
```

`POST /api/auth/*` es público. Las demás rutas `/api/*` pasan por la Lambda. Cada microservicio vuelve a validar el JWT y el rol.

## Archivos

| Archivo | Uso |
|---|---|
| `cloudformation.yml` | SQS y DLQ, ECR, tres EC2, security groups, Lambda y API Gateway |
| `stack.yml` | Compose para **Docker Swarm**: réplicas, secretos, red overlay y rollback |
| `docker-compose.yml` | Entorno **local**, con ElasticMQ en lugar de SQS |
| `scripts/provision.sh` | Crea los secretos en Parameter Store y despliega CloudFormation |
| `scripts/init-swarm.sh` | Inicia el manager y une el worker |
| `scripts/deploy-stack.sh` | Crea los Docker secrets y ejecuta `docker stack deploy` |
| `scripts/e2e.sh` | Prueba el flujo completo |
| `scripts/demo-shell.sh` | Abre una terminal con los tokens de prueba, sin mostrarlos |

## Ejecutar en local

Clona los repositorios uno al lado del otro, en carpetas llamadas `infra`, `edge`, `ms-usuarios`, `ms-reportes` y `ms-monitoreo`. Necesitas Docker con Compose, `openssl`, `curl` y `jq`.

```bash
cd infra
./scripts/local-up.sh --build
set -a; source .env; set +a
./scripts/e2e.sh http://localhost:8080
```

Los servicios pueden tardar cerca de un minuto en aparecer en Eureka (<http://localhost:8761>). Para detenerlos, usa `docker compose down`.

La Lambda y AWS API Gateway no se ejecutan en local.

## Desplegar en AWS

1. Inicia el Learner Lab y agrega a **cada repositorio** los secretos `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` y `AWS_SESSION_TOKEN`. **Vencen con cada sesión del laboratorio**, así que hay que actualizarlos.
2. Ejecuta el pipeline de **infra**. La primera vez crea los recursos y Swarm, y avisa que faltan imágenes.
3. Ejecuta los pipelines de **edge**, la **Lambda** y los **tres microservicios**.
4. Ejecuta otra vez el de **infra** para desplegar el stack. Después, cada push a `main` en un microservicio actualiza solo ese servicio.

Las claves de la aplicación se generan al azar y se guardan como `SecureString` en Parameter Store, bajo `/incendios/`. Los despliegues usan **SSM**, por lo que no hace falta abrir SSH.

Para ver el panel de Eureka, crea en este repositorio la variable de Actions `ADMIN_CIDR` con tu IP pública y `/32`, y ejecuta el pipeline otra vez.

## Administrar Docker Swarm

Abre una sesión en el manager desde la consola de AWS: **EC2 → incendios-swarm-manager → Conectar → Session Manager**. Luego ejecuta `sudo -i`.

### Iniciar el clúster y agregar nodos

`scripts/init-swarm.sh` hace esto automáticamente. Para hacerlo a mano:

```bash
# En el primer manager
docker swarm init --advertise-addr <IP_PRIVADA_MANAGER>

# Muestran el comando completo para unir cada tipo de nodo
docker swarm join-token worker
docker swarm join-token manager

# En el nodo nuevo
docker swarm join --token <TOKEN> <IP_PRIVADA_MANAGER>:2377

# En el manager
docker node ls
docker node promote <NODO>   # convierte un worker en manager
```

El nodo nuevo debe usar el security group de Swarm, que permite entre nodos los puertos 2377/tcp, 7946/tcp, 7946/udp y 4789/udp. Para tolerar la caída de un manager se necesitan al menos **tres**. Los tokens de unión son secretos: no los publiques ni los muestres en el video.

### Ver y escalar servicios

```bash
docker stack services incendios
docker stack ps incendios --filter desired-state=running
docker service scale incendios_ms-reportes=4
docker service ps incendios_ms-reportes --filter desired-state=running
docker service scale incendios_ms-reportes=2
```

La cabecera `X-Instance` muestra qué réplica respondió. El escalado es **manual**: Swarm no incluye autoescalado. Al ejecutar otra vez el pipeline de infra, cada microservicio vuelve a tener 2 réplicas.

## Cómo funcionan Eureka y las réplicas

Desde el EC2 de Gateway no se puede acceder a las IP internas de los contenedores de Swarm. Por eso, cada réplica se registra con la **IP privada del manager** y el puerto publicado. El *routing mesh* de Swarm reparte las conexiones entre las réplicas de ambos nodos.

## Limitaciones

- Hay un solo manager y una sola instancia de PostgreSQL. Si el manager falla, el sistema deja de estar disponible.
- El tráfico entre AWS API Gateway y el EC2 usa HTTP, así que la cabecera secreta viaja sin cifrar en ese tramo. En producción convendría usar VPC Link y un balanceador privado.
- Gateway y Eureka tienen una sola instancia y se detienen un momento al actualizarse.
- Si SQS falla justo después de guardar un reporte, el foco no se crea automáticamente. En producción se usaría el patrón Outbox.

## Eliminar los recursos

Esto **borra de forma permanente** los EC2, la base de datos, las colas y las imágenes:

```bash
aws cloudformation delete-stack --stack-name incendios
aws ssm delete-parameters --names /incendios/jwt-secret /incendios/origin-secret \
  /incendios/db-password /incendios/admin-password /incendios/operador-password
```

## Uso de IA

Código y documentación desarrollados con apoyo de Claude (Anthropic).
