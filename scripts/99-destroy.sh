#!/usr/bin/env bash
# Elimina TODOS los recursos de CleanMarket en la cuenta (orden inverso al despliegue).
# Uso: bash scripts/99-destroy.sh   (pide escribir BORRAR; con SI=1 no pregunta). Tarda 25-40 min.
# Es idempotente: si se corta, se puede volver a correr y sigue con lo que falte.
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
export PATH="$HOME/bin:$PATH"
set -a; source config.env; [ -f state.env ] && source state.env; set +a
export AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""
c()  { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
ok() { printf '  \033[1;32m[ok]\033[0m %s\n' "$*"; }
q()  { aws "$@" 2>/dev/null; }

ACCOUNT_ID=${ACCOUNT_ID:-$(q sts get-caller-identity --query Account --output text)}
VPC_ID=${VPC_ID:-$(q ec2 describe-vpcs --filters Name=tag:Project,Values="$PROJECT" --query 'Vpcs[0].VpcId' --output text)}
[ "$VPC_ID" = None ] && VPC_ID=""
if [ "${SI:-0}" != 1 ]; then
  echo "Se eliminara TODO CleanMarket en la cuenta $ACCOUNT_ID (VPC ${VPC_ID:-no encontrada}). No se puede deshacer."
  read -r -p "Escribe BORRAR para continuar: " r; [ "$r" = BORRAR ] || { echo "Cancelado."; exit 1; }
fi

c "1/9 API Gateway"
for id in ${API_ID:-} $(q apigateway get-rest-apis --query "items[?name=='$API_NAME'].id" --output text); do
  q apigateway delete-rest-api --rest-api-id "$id" && ok "API $id"; done

c "2/9 Lambdas y trigger SQS"
for u in $(q lambda list-event-source-mappings --function-name "$FN_PROCESS" --query 'EventSourceMappings[].UUID' --output text); do
  q lambda delete-event-source-mapping --uuid "$u" >/dev/null && ok "trigger $u"; done
for f in "$FN_CART" "$FN_ORDER" "$FN_PROCESS"; do q lambda delete-function --function-name "$f" && ok "$f"; done

c "3/9 EKS: Ingress, ALB, Node Group y clúster (10-15 min)"
if q eks describe-cluster --name "$CLUSTER_NAME" >/dev/null; then
  aws eks update-kubeconfig --name "$CLUSTER_NAME" >/dev/null 2>&1
  timeout 60 kubectl -n "$NAMESPACE" delete ingress --all --wait=false >/dev/null 2>&1
  for i in $(seq 1 6); do q elbv2 describe-load-balancers --names "$ALB_NAME" >/dev/null || break; sleep 10; done
  ALB_ARN=$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
  [ -n "$ALB_ARN" ] && [ "$ALB_ARN" != None ] && q elbv2 delete-load-balancer --load-balancer-arn "$ALB_ARN" && ok "ALB"
  for ng in $(q eks list-nodegroups --cluster-name "$CLUSTER_NAME" --query 'nodegroups[]' --output text); do
    q eks delete-nodegroup --cluster-name "$CLUSTER_NAME" --nodegroup-name "$ng" >/dev/null; c "  esperando que se borre el Node Group $ng"
    aws eks wait nodegroup-deleted --cluster-name "$CLUSTER_NAME" --nodegroup-name "$ng" 2>/dev/null; ok "Node Group $ng"; done
  q eks delete-cluster --name "$CLUSTER_NAME" >/dev/null; c "  esperando que se borre el clúster"
  aws eks wait cluster-deleted --name "$CLUSTER_NAME" 2>/dev/null; ok "clúster $CLUSTER_NAME"
fi
for i in $(seq 1 12); do
  ALB_ARN=$(q elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
  [ -z "$ALB_ARN" ] || [ "$ALB_ARN" = None ] && break; q elbv2 delete-load-balancer --load-balancer-arn "$ALB_ARN"; sleep 10; done
sleep 20
for tg in $(q elbv2 describe-target-groups --query "TargetGroups[?starts_with(TargetGroupName,'k8s-cleanmar')].TargetGroupArn" --output text); do
  q elbv2 delete-target-group --target-group-arn "$tg" && ok "target group ${tg##*/k8s-}"; done
q ec2 delete-launch-template --launch-template-name cleanmarket-ng-lt >/dev/null && ok "launch template"

c "4/9 RDS (se borra en segundo plano, 5-10 min)"
q rds delete-db-instance --db-instance-identifier "$RDS_ID" --skip-final-snapshot --delete-automated-backups >/dev/null && ok "borrado de $RDS_ID iniciado"

c "5/9 DynamoDB, SQS, S3, ECR"
q dynamodb delete-table --table-name "$TABLE_NAME" >/dev/null && ok "tabla $TABLE_NAME"
for qn in "$QUEUE_NAME" "$DLQ_NAME"; do u=$(q sqs get-queue-url --queue-name "$qn" --query QueueUrl --output text); [ -n "$u" ] && q sqs delete-queue --queue-url "$u" && ok "cola $qn"; done
B=${BUCKET:-cleanmarket-frontend-$ACCOUNT_ID}
if q s3api head-bucket --bucket "$B"; then aws s3 rm "s3://$B" --recursive --quiet 2>/dev/null; q s3api delete-bucket --bucket "$B" && ok "bucket $B"; fi
for r in get-products create-product update-product delete-product; do q ecr delete-repository --repository-name "$PROJECT-$r" --force >/dev/null && ok "ECR $PROJECT-$r"; done

c "6/9 CloudWatch, alarmas, SNS y logs"
q cloudwatch delete-dashboards --dashboard-names "$DASHBOARD" && ok "dashboard"
AL=$(q cloudwatch describe-alarms --alarm-name-prefix "$PROJECT-" --query 'MetricAlarms[].AlarmName' --output text)
[ -n "$AL" ] && q cloudwatch delete-alarms --alarm-names $AL && ok "alarmas"
for t in ${TOPIC_ARN:-} $(q sns list-topics --query "Topics[?contains(TopicArn,'$PROJECT')].TopicArn" --output text); do q sns delete-topic --topic-arn "$t" && ok "SNS ${t##*:}"; done
for g in $(q logs describe-log-groups --log-group-name-prefix "/aws/lambda/$PROJECT" --query 'logGroups[].logGroupName' --output text) \
         $(q logs describe-log-groups --log-group-name-prefix "/aws/eks/$CLUSTER_NAME" --query 'logGroups[].logGroupName' --output text) \
         $(q logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/$CLUSTER_NAME" --query 'logGroups[].logGroupName' --output text); do
  q logs delete-log-group --log-group-name "$g" && ok "log $g"; done

c "7/9 Esperando que termine el borrado de RDS"
aws rds wait db-instance-deleted --db-instance-identifier "$RDS_ID" 2>/dev/null; ok "RDS eliminada"
q rds delete-db-subnet-group --db-subnet-group-name cleanmarket-db-subnets && ok "DB subnet group"

if [ -n "$VPC_ID" ]; then
  c "8/9 Red: endpoint, NAT, IGW e IP elástica"
  for e in $(q ec2 describe-vpc-endpoints --filters Name=vpc-id,Values="$VPC_ID" --query 'VpcEndpoints[].VpcEndpointId' --output text); do q ec2 delete-vpc-endpoints --vpc-endpoint-ids "$e" >/dev/null && ok "endpoint $e"; done
  NATS=$(q ec2 describe-nat-gateways --filter Name=vpc-id,Values="$VPC_ID" Name=state,Values=available,pending --query 'NatGateways[].NatGatewayId' --output text)
  for n in $NATS; do q ec2 delete-nat-gateway --nat-gateway-id "$n" >/dev/null && ok "NAT $n"; done
  [ -n "$NATS" ] && { c "  esperando que se borre el NAT (1-3 min)"; aws ec2 wait nat-gateway-deleted --nat-gateway-ids $NATS 2>/dev/null; }
  for a in ${EIP_ALLOC:-} $(q ec2 describe-addresses --filters Name=tag:Project,Values="$PROJECT" --query 'Addresses[].AllocationId' --output text); do q ec2 release-address --allocation-id "$a" && ok "IP elástica $a"; done
  for g in $(q ec2 describe-internet-gateways --filters Name=attachment.vpc-id,Values="$VPC_ID" --query 'InternetGateways[].InternetGatewayId' --output text); do
    q ec2 detach-internet-gateway --internet-gateway-id "$g" --vpc-id "$VPC_ID"; q ec2 delete-internet-gateway --internet-gateway-id "$g" && ok "IGW $g"; done

  c "9/9 Subredes, tablas de rutas, Security Groups y VPC (las ENI de Lambda pueden tardar hasta 20 min en liberarse)"
  for i in $(seq 1 40); do
    for n in $(q ec2 describe-network-interfaces --filters Name=vpc-id,Values="$VPC_ID" Name=status,Values=available --query 'NetworkInterfaces[].NetworkInterfaceId' --output text); do q ec2 delete-network-interface --network-interface-id "$n"; done
    for sg in $(q ec2 describe-security-groups --filters Name=vpc-id,Values="$VPC_ID" --query "SecurityGroups[?GroupName!='default'].GroupId" --output text); do
      P=$(q ec2 describe-security-groups --group-ids "$sg" --query 'SecurityGroups[0].IpPermissions' --output json); [ "$P" != "[]" ] && [ -n "$P" ] && q ec2 revoke-security-group-ingress --group-id "$sg" --ip-permissions "$P" >/dev/null
      P=$(q ec2 describe-security-groups --group-ids "$sg" --query 'SecurityGroups[0].IpPermissionsEgress' --output json); [ "$P" != "[]" ] && [ -n "$P" ] && q ec2 revoke-security-group-egress --group-id "$sg" --ip-permissions "$P" >/dev/null
    done
    for sg in $(q ec2 describe-security-groups --filters Name=vpc-id,Values="$VPC_ID" --query "SecurityGroups[?GroupName!='default'].GroupId" --output text); do q ec2 delete-security-group --group-id "$sg" && ok "SG $sg"; done
    for s in $(q ec2 describe-subnets --filters Name=vpc-id,Values="$VPC_ID" --query 'Subnets[].SubnetId' --output text); do q ec2 delete-subnet --subnet-id "$s" && ok "subred $s"; done
    for rt in $(q ec2 describe-route-tables --filters Name=vpc-id,Values="$VPC_ID" --query 'RouteTables[?length(Associations[?Main==`true`])==`0`].RouteTableId' --output text); do q ec2 delete-route-table --route-table-id "$rt" && ok "tabla $rt"; done
    if q ec2 delete-vpc --vpc-id "$VPC_ID"; then ok "VPC $VPC_ID"; break; fi
    echo "    la VPC aun tiene dependencias (intento $i/40); espero 30 s..."; sleep 30
  done
fi

c "Limpiando el estado local para poder redesplegar desde cero"
mkdir -p .borrado; ts=$(date +%Y%m%d%H%M)
[ -f state.env ] && mv state.env ".borrado/state-$ts.env"; [ -f .secrets.env ] && mv .secrets.env ".borrado/secrets-$ts.env"
rm -f logs/.ok-* ; ok "estado archivado en .borrado/ (fuera de Git)"
REST=$(q ec2 describe-vpcs --filters Name=tag:Project,Values="$PROJECT" --query 'length(Vpcs)' --output text)
[ "${REST:-0}" = 0 ] && c "Listo: no quedan recursos de CleanMarket. Para volver a desplegar: ALARM_EMAIL=tu@correo ./up.sh" \
  || c "La VPC sigue existiendo: espera 10 min y vuelve a correr bash scripts/99-destroy.sh (retoma lo que falte)"
