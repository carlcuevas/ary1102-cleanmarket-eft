#!/usr/bin/env bash
# Verificacion integral del EFT, agrupada por indicador de la pauta. Termina en TODO OK o con la lista de fallas.
# Deja un registro fechado (sin colores ni secretos) en evidencias/verify-<fecha>.log
source "$(dirname "$0")/lib.sh"
set +eu; ERR=0; WARN=0
mkdir -p "$ROOT_DIR/evidencias"; OUT="$ROOT_DIR/evidencias/verify-$(stamp).log"
exec > >(tee >(sed -u 's/\x1b\[[0-9;]*m//g' > "$OUT")) 2>&1
t() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else fail "$d"; ERR=$((ERR+1)); fi; }
w() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else warn "$d (advertencia, no bloquea)"; WARN=$((WARN+1)); fi; }
q() { aws "$@" --output text 2>/dev/null; }
echo "{}" > /tmp/vf.json
code() { curl -s -o /tmp/vf.json -w '%{http_code}' "$@"; }
J=(-H 'Content-Type: application/json')
sql() { kubectl -n "$NAMESPACE" exec deploy/get-products -- node -e "(async()=>{const c=await require('mysql2/promise').createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME});const [r]=await c.execute(process.argv[1]);console.log(JSON.stringify(r));await c.end()})().catch(e=>{console.error(e.message);process.exit(1)})" "$1" 2>/dev/null; }
echo "Verificacion EFT CleanMarket - $(date '+%Y-%m-%d %H:%M:%S %Z') - cuenta ${ACCOUNT_ID:-?} - region $REGION"

log "IE2.3.1 Red y seguridad"
t "VPC $VPC_ID con CIDR $VPC_CIDR" test "$(q ec2 describe-vpcs --vpc-ids "$VPC_ID" --query 'Vpcs[0].CidrBlock')" = "$VPC_CIDR"
t "6 subredes en la VPC" test "$(q ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" --query 'length(Subnets)')" = 6
t "subredes repartidas en 2 AZ" test "$(q ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" --query 'Subnets[].AvailabilityZone' | tr '\t' '\n' | sort -u | wc -l)" = 2
t "RT publica: 0.0.0.0/0 -> IGW" test "$(q ec2 describe-route-tables --route-table-ids "$RT_PUB" --query "RouteTables[0].Routes[?DestinationCidrBlock=='0.0.0.0/0'].GatewayId | [0]")" = "$IGW_ID"
t "RT APP: 0.0.0.0/0 -> NAT" test "$(q ec2 describe-route-tables --route-table-ids "$RT_APP" --query "RouteTables[0].Routes[?DestinationCidrBlock=='0.0.0.0/0'].NatGatewayId | [0]")" = "$NAT_ID"
t "RT DATA sin ruta a Internet" test "$(q ec2 describe-route-tables --route-table-ids "$RT_DATA" --query "length(RouteTables[0].Routes[?DestinationCidrBlock=='0.0.0.0/0'])")" = 0
t "NAT Gateway available" test "$(q ec2 describe-nat-gateways --nat-gateway-ids "$NAT_ID" --query 'NatGateways[0].State')" = available
t "VPC Endpoint DynamoDB available en RT APP" test "$(q ec2 describe-vpc-endpoints --vpc-endpoint-ids "$VPCE_ID" --query 'VpcEndpoints[0].[State,RouteTableIds[0]]' | tr '\t' ' ')" = "available $RT_APP"
t "SG-RDS: solo 3306 desde SG-EKS y SG-Lambda (sin CIDR)" test "$(aws ec2 describe-security-groups --group-ids "$SG_RDS" --output json | jq -r '[.SecurityGroups[0].IpPermissions[] | "\(.FromPort)-\(.ToPort)-\(.IpRanges|length)-\(.UserIdGroupPairs[].GroupId)"] | sort | join(" ")')" = "$(printf '3306-3306-0-%s\n' "$SG_EKS" "$SG_LAMBDA" | sort | xargs)"
t "SG-EKS: 3001-3004 desde SG-ALB" test "$(q ec2 describe-security-groups --group-ids "$SG_EKS" --query "SecurityGroups[0].IpPermissions[?FromPort==\`3001\`].UserIdGroupPairs[0].GroupId | [0]")" = "$SG_ALB"
t "SG-Lambda sin reglas de entrada" test "$(q ec2 describe-security-groups --group-ids "$SG_LAMBDA" --query 'length(SecurityGroups[0].IpPermissions)')" = 0
t "RDS privada (PubliclyAccessible=False)" test "$(q rds describe-db-instances --db-instance-identifier "$RDS_ID" --query 'DBInstances[0].PubliclyAccessible')" = False
t "RDS Multi-AZ y cifrada" test "$(q rds describe-db-instances --db-instance-identifier "$RDS_ID" --query 'DBInstances[0].[MultiAZ,StorageEncrypted]' | tr '\t' ' ')" = "True True"
t "RDS en subredes DATA" test "$(q rds describe-db-subnet-groups --db-subnet-group-name cleanmarket-db-subnets --query 'DBSubnetGroups[0].Subnets[].SubnetIdentifier' | tr '\t' '\n' | sort | xargs)" = "$(printf '%s\n' "$DATA_A" "$DATA_B" | sort | xargs)"
t "MySQL NO responde desde Internet (endpoint privado)" bash -c "! timeout 5 bash -c 'echo > /dev/tcp/$RDS_ENDPOINT/3306'"

log "IE3.3.1 Orquestacion de contenedores (EKS + ECR)"
t "cluster $CLUSTER_NAME ACTIVE (k8s $(q eks describe-cluster --name "$CLUSTER_NAME" --query cluster.version))" test "$(q eks describe-cluster --name "$CLUSTER_NAME" --query cluster.status)" = ACTIVE
t "nodos Ready >= $NODE_MIN" test "$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready')" -ge "$NODE_MIN"
t "nodos en 2 AZ" test "$(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.labels.topology\.kubernetes\.io/zone}{"\n"}{end}' | sort -u | wc -l)" = 2
for s in "${SERVICES[@]}"; do
  t "deployment $s: >= 2 replicas disponibles" test "$(kubectl -n "$NAMESPACE" get deploy "$s" -o jsonpath='{.status.availableReplicas}')" -ge 2
  t "imagen de $s desde ECR" bash -c "kubectl -n $NAMESPACE get deploy $s -o jsonpath='{.spec.template.spec.containers[0].image}' | grep -q '^$ECR_URI/cleanmarket-$s'"
  t "ECR cleanmarket-$s con imagen" test "$(q ecr describe-images --repository-name "cleanmarket-$s" --query 'length(imageDetails)')" -ge 1
done
w "pods de get-products en 2 AZ" test "$(for n in $(kubectl -n "$NAMESPACE" get pods -l app=get-products -o jsonpath='{.items[*].spec.nodeName}'); do kubectl get node "$n" -o jsonpath='{.metadata.labels.topology\.kubernetes\.io/zone}{"\n"}'; done | sort -u | wc -l)" = 2
LB=$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn')
BAD=0; for tg in $(q elbv2 describe-target-groups --load-balancer-arn "$LB" --query 'TargetGroups[].TargetGroupArn'); do BAD=$((BAD+$(q elbv2 describe-target-health --target-group-arn "$tg" --query "length(TargetHealthDescriptions[?TargetHealth.State!='healthy'])"))); done
t "ALB $ALB_NAME: todos los targets healthy" test "$BAD" = 0
t "ALB en 2 AZ (subredes publicas)" test "$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'length(LoadBalancers[0].AvailabilityZones)')" = 2

log "IE3.2.2 Escalabilidad, seguridad y alta disponibilidad"
for s in "${SERVICES[@]}"; do
  t "HPA $s-hpa (2-5, CPU 70 %) con metricas" test "$(kubectl -n "$NAMESPACE" get hpa "$s-hpa" -o jsonpath='{.spec.minReplicas}-{.spec.maxReplicas}-{.spec.metrics[0].resource.target.averageUtilization}-{.status.currentMetrics[0].resource.current.averageUtilization}' | grep -cE '^2-5-70-[0-9]+$')" = 1
done
t "Node Group min $NODE_MIN / max $NODE_MAX" test "$(q eks describe-nodegroup --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP" --query 'nodegroup.scalingConfig.[minSize,maxSize]' | tr '\t' '-')" = "$NODE_MIN-$NODE_MAX"
NODE_IDS=$(kubectl get nodes -o jsonpath='{.items[*].spec.providerID}' | tr ' ' '\n' | sed 's|.*/||' | xargs)
t "volumenes EBS de los nodos cifrados ($NODE_IDS)" test "$(q ec2 describe-volumes --filters Name=attachment.instance-id,Values="${NODE_IDS// /,}" --query 'length(Volumes[?Encrypted==`false`])')" = 0
for f in "$FN_CART" "$FN_ORDER" "$FN_PROCESS"; do
  w "$f concurrencia reservada $LAMBDA_RESERVED" test "$(q lambda get-function-concurrency --function-name "$f" --query ReservedConcurrentExecutions)" = "$LAMBDA_RESERVED"
done
t "trigger SQS: lote 1, max $SQS_MAX_CONCURRENCY consumidores, Enabled" test "$(q lambda get-event-source-mapping --uuid "$MAPPING_UUID" --query '[BatchSize,ScalingConfig.MaximumConcurrency,State]' | tr '\t' ' ')" = "1 $SQS_MAX_CONCURRENCY Enabled"

log "IE4.2.1 Desacoplamiento asincrono (SQS)"
t "cola: visibilidad 360 s y DLQ con maxReceiveCount 3" test "$(q sqs get-queue-attributes --queue-url "$SQS_URL" --attribute-names VisibilityTimeout RedrivePolicy --query 'Attributes.[VisibilityTimeout,RedrivePolicy]' | tr '\t' ' ' | grep -c '^360 .*"maxReceiveCount":"\?3')" = 1
t "cola cifrada (SSE-SQS)" test "$(q sqs get-queue-attributes --queue-url "$SQS_URL" --attribute-names SqsManagedSseEnabled --query Attributes.SqsManagedSseEnabled)" = true
t "Process-Order dentro de la VPC (subredes APP, SG-Lambda)" test "$(q lambda get-function-configuration --function-name "$FN_PROCESS" --query 'VpcConfig.[VpcId,SecurityGroupIds[0]]' | tr '\t' ' ')" = "$VPC_ID $SG_LAMBDA"
t "Cart y Create-Order fuera de la VPC" test "$(q lambda get-function-configuration --function-name "$FN_CART" --query 'VpcConfig.VpcId')$(q lambda get-function-configuration --function-name "$FN_ORDER" --query 'VpcConfig.VpcId')" != "$VPC_ID$VPC_ID"

log "IE4.3.1 Funciones, APIs y almacenamiento"
for f in "$FN_CART" "$FN_ORDER" "$FN_PROCESS"; do
  t "$f Active ($(q lambda get-function-configuration --function-name "$f" --query '[Runtime,Architectures[0]]' | tr '\t' ' '))" test "$(q lambda get-function-configuration --function-name "$f" --query State)" = Active
done
t "DynamoDB $TABLE_NAME con TTL (expiresAt) habilitado" test "$(q dynamodb describe-time-to-live --table-name "$TABLE_NAME" --query 'TimeToLiveDescription.[TimeToLiveStatus,AttributeName]' | tr '\t' ' ')" = "ENABLED expiresAt"
t "API Gateway $API_NAME stage prod" aws apigateway get-stage --rest-api-id "$API_ID" --stage-name prod
t "S3 sitio estatico responde 200" test "$(code "$SITE_URL")" = 200
t "config.js del sitio apunta al stage HTTPS" bash -c "curl -s '$SITE_URL/js/config.js' | grep -q '$API_URL'"

log "Flujo funcional (S3/API -> EKS CRUD | Lambda carrito -> orden -> SQS -> Process-Order -> RDS)"
t "GET /api/products = 200 (ALB -> get-products)" test "$(code "$API_URL/api/products")" = 200
t "POST /api/products = 201 (create-product)" test "$(code -X POST "${J[@]}" -d '{"nombre":"Verify temporal","descripcion":"x","precio":1000,"stock":5,"categoria":"Test"}' "$API_URL/api/products")" = 201
PID=$(jq -r .id /tmp/vf.json)
t "PUT /api/products/$PID = 200 (update-product)" test "$(code -X PUT "${J[@]}" -d '{"nombre":"Verify temporal 2","descripcion":"x","precio":1200,"stock":4,"categoria":"Test"}' "$API_URL/api/products/$PID")" = 200
t "GET /api/products/$PID refleja el cambio (precio 1200)" bash -c "test \"\$(curl -s '$API_URL/api/products/$PID' | jq -r '.precio|tonumber|floor')\" = 1200"
t "DELETE /api/products/$PID = 200 (delete-product)" test "$(code -X DELETE "$API_URL/api/products/$PID")" = 200
t "DELETE repetido = 404" test "$(code -X DELETE "$API_URL/api/products/$PID")" = 404
U="verify-$(date +%s)"
t "carrito: datos invalidos = 400" test "$(code -X POST "${J[@]}" -d "{\"userId\":\"$U\"}" "$API_URL/api/cart")" = 400
t "orden con carrito vacio = 400" test "$(code -X POST "${J[@]}" -d "{\"userId\":\"$U\"}" "$API_URL/api/orders")" = 400
code -X POST "${J[@]}" -d "{\"userId\":\"$U\",\"productId\":\"1\",\"nombre\":\"Detergente\",\"precio\":6990,\"cantidad\":2}" "$API_URL/api/cart" >/dev/null
code -X POST "${J[@]}" -d "{\"userId\":\"$U\",\"productId\":\"2\",\"nombre\":\"Desinfectante\",\"precio\":3490,\"cantidad\":1}" "$API_URL/api/cart" >/dev/null
t "carrito con 2 productos y total 17470" test "$(code "$API_URL/api/cart?userId=$U"; jq -r '"-\(.items|length)-\(.total)"' /tmp/vf.json)" = "200-2-17470"
t "otra sesion no ve el carrito (aislamiento por userId)" test "$(code "$API_URL/api/cart?userId=$U-otra"; jq -r '.items|length' /tmp/vf.json)" = 2000
t "DELETE /api/cart/2 = 200 y total 13980" test "$(code -X DELETE "$API_URL/api/cart/2?userId=$U"; code "$API_URL/api/cart?userId=$U" >/dev/null; jq -r .total /tmp/vf.json)" = 20013980
t "POST /api/orders = 202 (pendiente)" test "$(code -X POST "${J[@]}" -d "{\"userId\":\"$U\"}" "$API_URL/api/orders"; jq -r .estado /tmp/vf.json)" = 202pendiente
OID=$(jq -r .orderId /tmp/vf.json); echo "  orden: $OID total=$(jq -r .total /tmp/vf.json) sesion=$U"
EST=pendiente; T0=$SECONDS
for _ in $(seq 1 30); do sleep 2; code "$API_URL/api/orders/$OID?userId=$U" >/dev/null; EST=$(jq -r .estado /tmp/vf.json); [ "$EST" = procesado ] && break; done
t "orden procesada de forma asincrona en $((SECONDS-T0)) s (estado=$EST)" test "$EST" = procesado
t "carrito vaciado tras procesar" test "$(code "$API_URL/api/cart?userId=$U"; jq -r '.items|length' /tmp/vf.json)" = 2000
ROWS=$(sql "SELECT order_id,total,estado FROM ordenes WHERE order_id='$OID'")
echo "  RDS: $ROWS"
t "orden $OID registrada en RDS (1 fila, total 13980, procesado)" test "$(echo "$ROWS" | jq -r 'length as $n | "\($n)-\(.[0].total|tonumber|floor)-\(.[0].estado)"')" = "1-13980-procesado"
t "DLQ vacia" test "$(q sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages)" = 0

log "Observabilidad (CloudWatch)"
t "dashboard $DASHBOARD" aws cloudwatch get-dashboard --dashboard-name "$DASHBOARD"
t "alarmas cleanmarket-* creadas (>= 6)" test "$(q cloudwatch describe-alarms --alarm-name-prefix cleanmarket- --query 'length(MetricAlarms)')" -ge 6
LOGOK=1; for _ in $(seq 1 18); do N=$(aws logs filter-log-events --log-group-name /aws/lambda/$FN_PROCESS --filter-pattern "\"$OID\"" --start-time $(( ($(date +%s) - 900) * 1000 )) --query 'length(events)' --output text 2>/dev/null); [ "${N:-0}" != 0 ] && [ "$N" != None ] && { LOGOK=0; break; }; sleep 5; done
t "logs de Process-Order con el orderId $OID (CloudWatch tarda 10-60 s)" test "$LOGOK" = 0
w "Container Insights (add-on amazon-cloudwatch-observability)" test "${CONTAINER_INSIGHTS:-0}" = 1

echo; echo "Registro: ${OUT#"$ROOT_DIR"/}"
if [ $ERR -eq 0 ]; then printf '\033[1;32mTODO OK\033[0m (%s advertencias)\n' "$WARN"; else printf '\033[1;31m%s verificaciones fallaron\033[0m\n' "$ERR"; exit 1; fi
