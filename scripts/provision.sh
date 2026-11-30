#!/usr/bin/env bash
# Crea o actualiza la infraestructura: secretos, SQS, ECR, EC2, Lambda y API Gateway.
source "$(dirname "$0")/common.sh"
cd "$(dirname "$0")/.."

# Crea el secreto solo si no existe; si ya existe, conserva su valor.
ensure_secret() {
  if ! aws ssm get-parameter --name "/incendios/$1" >/dev/null 2>&1; then
    aws ssm put-parameter --name "/incendios/$1" --type SecureString \
      --value "$(openssl rand -hex "$2")" >/dev/null
    echo "Creado /incendios/$1"
  fi
}
ensure_secret jwt-secret 32
ensure_secret origin-secret 32
ensure_secret db-password 16
ensure_secret admin-password 8
ensure_secret operador-password 8

JWT_SECRET=$(aws ssm get-parameter --name /incendios/jwt-secret --with-decryption --query Parameter.Value --output text)
ORIGIN_SECRET=$(aws ssm get-parameter --name /incendios/origin-secret --with-decryption --query Parameter.Value --output text)
mask "$JWT_SECRET"
mask "$ORIGIN_SECRET"

VPC_ID=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query 'Vpcs[0].VpcId' --output text)
# us-east-1e no ofrece instancias t3.
SUBNET_ID=$(aws ec2 describe-subnets \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=availability-zone,Values=${AWS_REGION}a" \
  --query 'Subnets[0].SubnetId' --output text)
LAB_ROLE_ARN=$(aws iam get-role --role-name LabRole --query Role.Arn --output text)

aws cloudformation deploy --stack-name "$STACK_NAME" --template-file cloudformation.yml \
  --no-fail-on-empty-changeset \
  --parameter-overrides \
  "VpcId=$VPC_ID" "SubnetId=$SUBNET_ID" "LabRoleArn=$LAB_ROLE_ARN" \
  "JwtSecret=$JWT_SECRET" "OriginSecret=$ORIGIN_SECRET" "AdminCidr=${ADMIN_CIDR:-127.0.0.1/32}"

# Los contenedores necesitan un salto mas para usar el rol de la instancia (SQS).
for key in ManagerInstanceId WorkerInstanceId; do
  aws ec2 modify-instance-metadata-options --instance-id "$(stack_output "$key")" \
    --http-tokens required --http-put-response-hop-limit 2 >/dev/null
done

echo "API: $(stack_output ApiUrl)"
echo "Cola: $(stack_output QueueUrl)"
