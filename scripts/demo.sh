#!/usr/bin/env bash
# Vistas cortas para la defensa en vivo (CloudShell). Cada comando cabe en una pantalla.
#   bash scripts/demo.sh red         VPC /22, 6 subredes, rutas, NAT y endpoint
#   bash scripts/demo.sh seguridad   matriz de trafico real + RDS privada
#   bash scripts/demo.sh eks         nodos por AZ, pods por nodo, HPA, imagenes ECR
#   bash scripts/demo.sh serverless  Lambdas, concurrencia, trigger SQS, cola/DLQ, TTL
#   bash scripts/demo.sh orden ORD-x SESION   estado en DynamoDB + fila en RDS + log de Process-Order
source "$(dirname "$0")/lib.sh"
h() { printf '\n\033[1;36m== %s ==\033[0m\n' "$*"; }
case "${1:-}" in
red)
  h "VPC $VPC_CIDR"; aws ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" --query 'sort_by(Subnets,&CidrBlock)[].[Tags[?Key==`Name`]|[0].Value,CidrBlock,AvailabilityZone]' --output table
  h "Tablas de rutas (0.0.0.0/0)"
  for rt in "$RT_PUB" "$RT_APP" "$RT_DATA"; do
    aws ec2 describe-route-tables --route-table-ids "$rt" --query 'RouteTables[0].{Tabla:Tags[?Key==`Name`]|[0].Value,Rutas:Routes[].[DestinationCidrBlock||DestinationPrefixListId,GatewayId||NatGatewayId]}' --output json | jq -c .
  done
  h "NAT (unico, punto unico de falla)"; aws ec2 describe-nat-gateways --nat-gateway-ids "$NAT_ID" --query 'NatGateways[0].[NatGatewayId,SubnetId,State]' --output text ;;
seguridad)
  h "Matriz de trafico (reglas reales)"; aws ec2 describe-security-groups --group-ids "$SG_ALB" "$SG_EKS" "$SG_LAMBDA" "$SG_RDS" --output json | SG_ALB=$SG_ALB SG_EKS=$SG_EKS SG_LAMBDA=$SG_LAMBDA SG_RDS=$SG_RDS python3 "$ROOT_DIR/scripts/evidence/matriz.py"
  h "RDS"; aws rds describe-db-instances --db-instance-identifier "$RDS_ID" --query 'DBInstances[0].{Publica:PubliclyAccessible,MultiAZ:MultiAZ,Primaria:AvailabilityZone,Standby:SecondaryAvailabilityZone,Cifrada:StorageEncrypted}' --output table
  h "Desde CloudShell (Internet) el 3306 NO responde"; timeout 5 bash -c "echo > /dev/tcp/$RDS_ENDPOINT/3306" 2>/dev/null && echo "ABIERTO (revisar)" || echo "sin respuesta: RDS privada OK"
  h "Desde un pod de la capa APP SI responde (acceso autorizado)"
  kubectl -n "$NAMESPACE" exec deploy/get-products -- node -e "require('mysql2/promise').createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME}).then(async c=>{const [r]=await c.query('SELECT COUNT(*) productos FROM productos');console.log(r);await c.end()})" ;;
eks)
  h "Nodos por AZ"; kubectl get nodes -L topology.kubernetes.io/zone,node.kubernetes.io/instance-type
  h "Pods por nodo"; kubectl -n "$NAMESPACE" get pods -o custom-columns='POD:.metadata.name,NODO:.spec.nodeName,LISTO:.status.conditions[?(@.type=="Ready")].status,IP:.status.podIP'
  h "HPA"; kubectl -n "$NAMESPACE" get hpa
  h "Services e Ingress (manifiestos aplicados)"; kubectl -n "$NAMESPACE" get svc,ingress -o wide
  h "Imagenes en uso"; kubectl -n "$NAMESPACE" get deploy -o custom-columns='DEPLOY:.metadata.name,LISTOS:.status.readyReplicas,IMAGEN:.spec.template.spec.containers[0].image' ;;
serverless)
  h "Lambdas"; for f in "$FN_CART" "$FN_ORDER" "$FN_PROCESS"; do aws lambda get-function-configuration --function-name "$f" --query '[FunctionName,Runtime,Architectures[0],Timeout,VpcConfig.VpcId||`sin VPC`]' --output text; echo "   reservada: $(aws lambda get-function-concurrency --function-name "$f" --query ReservedConcurrentExecutions --output text)"; done
  h "Trigger SQS -> Process-Order"; aws lambda get-event-source-mapping --uuid "$MAPPING_UUID" --query '[State,BatchSize,ScalingConfig.MaximumConcurrency]' --output text
  h "Cola y DLQ"; for u in "$SQS_URL" "$DLQ_URL"; do echo "$(basename "$u"): $(aws sqs get-queue-attributes --queue-url "$u" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible VisibilityTimeout --query 'Attributes' --output json | jq -c .)"; done
  aws sqs get-queue-attributes --queue-url "$SQS_URL" --attribute-names RedrivePolicy --query Attributes.RedrivePolicy --output text
  h "DynamoDB TTL"; aws dynamodb describe-time-to-live --table-name "$TABLE_NAME" --query 'TimeToLiveDescription' --output text ;;
orden)
  OID=${2:?uso: demo.sh orden ORD-xxxx SESION}; U=${3:?falta la sesion (userId) que muestra el sitio}
  h "Estado consultable (DynamoDB via API)"; curl -s "$API_URL/api/orders/$OID?userId=$U" | jq .
  h "Fila en RDS"; kubectl -n "$NAMESPACE" exec deploy/get-products -- node -e "(async()=>{const c=await require('mysql2/promise').createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME});const [r]=await c.execute('SELECT order_id,total,estado,processed_at FROM ordenes WHERE order_id=?',[process.argv[1]]);console.table(r);await c.end()})()" "$OID"
  h "Log de Process-Order"; aws logs filter-log-events --log-group-name "/aws/lambda/$FN_PROCESS" --filter-pattern "\"$OID\"" --query 'events[].message' --output text | tail -2 ;;
*) sed -n '2,8p' "$0"; exit 1;;
esac
