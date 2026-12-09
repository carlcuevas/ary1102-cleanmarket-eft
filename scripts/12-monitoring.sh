#!/usr/bin/env bash
# Paso 12: observabilidad con CloudWatch - dashboard, alarmas con SNS y retencion de logs.
# Uso: ALARM_EMAIL=tu@correo.cl bash scripts/12-monitoring.sh   (el correo es opcional)
source "$(dirname "$0")/lib.sh"
need_state API_ID
TOPIC_NAME=cleanmarket-alertas
log "Datos de los recursos"
LB_ARN=$(aws elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text)
LB_DIM=${LB_ARN#*:loadbalancer/}
TG_DIM=$(aws elbv2 describe-target-groups --load-balancer-arn "$LB_ARN" --query 'TargetGroups[?contains(TargetGroupName,`getprod`)].TargetGroupArn | [0]' --output text)
[ "$TG_DIM" = None ] && TG_DIM=$(aws elbv2 describe-target-groups --load-balancer-arn "$LB_ARN" --query 'TargetGroups[0].TargetGroupArn' --output text)
TG_DIM=${TG_DIM##*:}
export REGION CLUSTER_NAME NAMESPACE LB_DIM API_NAME RDS_ID TABLE_NAME QUEUE_NAME DLQ_NAME FN_CART FN_ORDER FN_PROCESS DASHBOARD CONTAINER_INSIGHTS
ok "ALB $LB_DIM | API $API_NAME ($API_ID)"

log "Dashboard $DASHBOARD"
python3 - > "$ROOT_DIR/build/dashboard.json" <<'PY'
import json, os
E=os.environ; R=E['REGION']; C=E['CLUSTER_NAME']; NS=E['NAMESPACE']; LB=E['LB_DIM']; API=E['API_NAME']; DB=E['RDS_ID']
SVCS=['get-products','create-product','update-product','delete-product']; FUN=[E['FN_CART'],E['FN_ORDER'],E['FN_PROCESS']]
def w(x,y,wd,title,metrics,stat='Average',h=6):
    return {'type':'metric','x':x,'y':y,'width':wd,'height':h,'properties':{'title':title,'region':R,'view':'timeSeries','stat':stat,'period':60,'metrics':metrics}}
fn=lambda m,f,st='Sum':['AWS/Lambda',m,'FunctionName',f,{'stat':st}]
ws=[{'type':'text','x':0,'y':0,'width':24,'height':1,'properties':{'markdown':'# CleanMarket Fintech SpA - EFT ARY1102 · S3 → API Gateway → (ALB → EKS) | (Lambda → DynamoDB / SQS) → RDS'}}]
y=1
if E.get('CONTAINER_INSIGHTS')=='1':
    ci=lambda m,s:['ContainerInsights',m,'ClusterName',C,'Namespace',NS,'Service',s]
    ws.append(w(0,y,8,'EKS - pods en ejecucion por servicio (HPA)',[ci('service_number_of_running_pods',s)+[{'stat':'Maximum'}] for s in SVCS]))
    ws.append(w(8,y,8,'EKS - CPU por servicio (%)',[ci('pod_cpu_utilization',s) for s in SVCS]))
    ws.append(w(16,y,8,'EKS - CPU y memoria de nodos (%)',[['ContainerInsights','node_cpu_utilization','ClusterName',C],['ContainerInsights','node_memory_utilization','ClusterName',C]]))
    y+=6
ws.append(w(0,y,8,'API Gateway - solicitudes, 4XX y 5XX',[['AWS/ApiGateway',m,'ApiName',API,'Stage','prod',{'stat':'Sum'}] for m in ['Count','4XXError','5XXError']],'Sum'))
ws.append(w(8,y,8,'API Gateway - latencia (ms) promedio y p95',[['AWS/ApiGateway','Latency','ApiName',API,'Stage','prod',{'stat':'Average'}],['AWS/ApiGateway','Latency','ApiName',API,'Stage','prod',{'stat':'p95'}]]))
ws.append(w(16,y,8,'ALB - solicitudes, 5XX de destino y hosts sanos',[['AWS/ApplicationELB','RequestCount','LoadBalancer',LB,{'stat':'Sum'}],['AWS/ApplicationELB','HTTPCode_Target_5XX_Count','LoadBalancer',LB,{'stat':'Sum'}],['AWS/ApplicationELB','TargetResponseTime','LoadBalancer',LB,{'stat':'Average','yAxis':'right'}]],'Sum'))
y+=6
ws.append(w(0,y,6,'Lambda - invocaciones',[fn('Invocations',f) for f in FUN],'Sum'))
ws.append(w(6,y,6,'Lambda - errores y throttles',[fn('Errors',f) for f in FUN]+[fn('Throttles',f) for f in FUN],'Sum'))
ws.append(w(12,y,6,'Lambda - duracion promedio (ms)',[fn('Duration',f,'Average') for f in FUN]))
ws.append(w(18,y,6,'Lambda - ejecuciones concurrentes (max)',[fn('ConcurrentExecutions',f,'Maximum') for f in FUN]))
y+=6
ws.append(w(0,y,8,'SQS - visibles, en vuelo y DLQ',[['AWS/SQS','ApproximateNumberOfMessagesVisible','QueueName',E['QUEUE_NAME'],{'stat':'Maximum'}],['AWS/SQS','ApproximateNumberOfMessagesNotVisible','QueueName',E['QUEUE_NAME'],{'stat':'Maximum'}],['AWS/SQS','ApproximateNumberOfMessagesVisible','QueueName',E['DLQ_NAME'],{'stat':'Maximum'}]]))
ws.append(w(8,y,8,'SQS - antiguedad del mensaje mas viejo (s)',[['AWS/SQS','ApproximateAgeOfOldestMessage','QueueName',E['QUEUE_NAME'],{'stat':'Maximum'}]]))
ws.append(w(16,y,8,'RDS - CPU (%) y conexiones',[['AWS/RDS','CPUUtilization','DBInstanceIdentifier',DB],['AWS/RDS','DatabaseConnections','DBInstanceIdentifier',DB,{'yAxis':'right'}]]))
y+=6
ws.append(w(0,y,12,'DynamoDB - capacidad consumida (carrito y estados)',[['AWS/DynamoDB','ConsumedReadCapacityUnits','TableName',E['TABLE_NAME'],{'stat':'Sum'}],['AWS/DynamoDB','ConsumedWriteCapacityUnits','TableName',E['TABLE_NAME'],{'stat':'Sum'}]],'Sum'))
ws.append({'type':'log','x':12,'y':y,'width':12,'height':6,'properties':{'title':'Process-Order - ultimas ordenes procesadas','region':R,'view':'table',
  'query':f"SOURCE '/aws/lambda/{E['FN_PROCESS']}' | fields @timestamp, orderId, messageId, estado | filter ispresent(orderId) | sort @timestamp desc | limit 20"}})
print(json.dumps({'widgets':ws}))
PY
aws cloudwatch put-dashboard --dashboard-name "$DASHBOARD" --dashboard-body "file://$ROOT_DIR/build/dashboard.json" >/dev/null
ok "https://${REGION}.console.aws.amazon.com/cloudwatch/home?region=${REGION}#dashboards/dashboard/${DASHBOARD}"

log "SNS para las alarmas"
TOPIC_ARN=$(aws sns create-topic --name "$TOPIC_NAME" --tags Key=Project,Value="$PROJECT" --query TopicArn --output text); save_state TOPIC_ARN "$TOPIC_ARN"
if [ -n "${ALARM_EMAIL:-}" ]; then
  aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$ALARM_EMAIL" >/dev/null
  ok "Suscripcion enviada a $ALARM_EMAIL (confirma el correo de AWS)"
else warn "Sin ALARM_EMAIL: las alarmas existen pero no envian correo"; fi
ACT=(--alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN" --treat-missing-data notBreaching)
alarm() { local n=$1; shift; aws cloudwatch put-metric-alarm --alarm-name "$n" "$@" "${ACT[@]}" && ok "$n"; }

log "Alarmas"
alarm cleanmarket-dlq-no-vacia --alarm-description "Ordenes que fallaron 3 veces y quedaron en la DLQ" \
  --namespace AWS/SQS --metric-name ApproximateNumberOfMessagesVisible --dimensions Name=QueueName,Value="$DLQ_NAME" \
  --statistic Maximum --period 60 --evaluation-periods 1 --threshold 1 --comparison-operator GreaterThanOrEqualToThreshold
alarm cleanmarket-ordenes-atrasadas --alarm-description "Ordenes esperando mas de 5 min en la cola (Process-Order detenido o lento)" \
  --namespace AWS/SQS --metric-name ApproximateAgeOfOldestMessage --dimensions Name=QueueName,Value="$QUEUE_NAME" \
  --statistic Maximum --period 60 --evaluation-periods 2 --threshold 300 --comparison-operator GreaterThanThreshold
jq -n --arg a "$FN_CART" --arg b "$FN_ORDER" --arg c "$FN_PROCESS" '[{Id:"total",Expression:"SUM(METRICS())",Label:"Errores Lambda (total)",ReturnData:true}] +
  ([$a,$b,$c] | to_entries | map({Id:("m\(.key)"),MetricStat:{Metric:{Namespace:"AWS/Lambda",MetricName:"Errors",Dimensions:[{Name:"FunctionName",Value:.value}]},Period:60,Stat:"Sum"},ReturnData:false}))' > "$ROOT_DIR/build/alarma-lambda.json"
alarm cleanmarket-lambda-errores --alarm-description "Errores en alguna de las 3 funciones Lambda" \
  --metrics "file://$ROOT_DIR/build/alarma-lambda.json" --evaluation-periods 1 --threshold 1 --comparison-operator GreaterThanOrEqualToThreshold
alarm cleanmarket-apigw-5xx --alarm-description "Errores 5XX en el stage prod de API Gateway" \
  --namespace AWS/ApiGateway --metric-name 5XXError --dimensions Name=ApiName,Value="$API_NAME" Name=Stage,Value=prod \
  --statistic Sum --period 60 --evaluation-periods 1 --threshold 3 --comparison-operator GreaterThanOrEqualToThreshold
alarm cleanmarket-alb-unhealthy --alarm-description "get-products con targets no sanos en el ALB" \
  --namespace AWS/ApplicationELB --metric-name UnHealthyHostCount --dimensions Name=LoadBalancer,Value="$LB_DIM" Name=TargetGroup,Value="$TG_DIM" \
  --statistic Maximum --period 60 --evaluation-periods 2 --threshold 1 --comparison-operator GreaterThanOrEqualToThreshold
alarm cleanmarket-rds-cpu --alarm-description "CPU de RDS sobre 80 %" \
  --namespace AWS/RDS --metric-name CPUUtilization --dimensions Name=DBInstanceIdentifier,Value="$RDS_ID" \
  --statistic Average --period 300 --evaluation-periods 1 --threshold 80 --comparison-operator GreaterThanThreshold
if [ "${CONTAINER_INSIGHTS:-0}" = 1 ]; then
  alarm cleanmarket-hpa-get-products-al-maximo --alarm-description "get-products llego al maximo del HPA (5 replicas)" \
    --namespace ContainerInsights --metric-name service_number_of_running_pods \
    --dimensions Name=ClusterName,Value="$CLUSTER_NAME" Name=Namespace,Value="$NAMESPACE" Name=Service,Value=get-products \
    --statistic Maximum --period 60 --evaluation-periods 1 --threshold 5 --comparison-operator GreaterThanOrEqualToThreshold
fi

log "Logs del plano de control de EKS (api, audit, authenticator)"
aws eks update-cluster-config --name "$CLUSTER_NAME" --logging '{"clusterLogging":[{"types":["api","audit","authenticator"],"enabled":true}]}' >/dev/null 2>&1 \
  && ok "habilitados" || ok "ya estaban habilitados (o en actualizacion)"

log "Retencion de logs a 14 dias"
for g in "/aws/lambda/$FN_CART" "/aws/lambda/$FN_ORDER" "/aws/lambda/$FN_PROCESS" "/aws/eks/$CLUSTER_NAME/cluster" \
         $(aws logs describe-log-groups --log-group-name-prefix "/aws/containerinsights/${CLUSTER_NAME}" --query 'logGroups[].logGroupName' --output text); do
  aws logs put-retention-policy --log-group-name "$g" --retention-in-days 14 >/dev/null 2>&1 && ok "$g" || warn "aun no existe $g"
done
aws cloudwatch describe-alarms --alarm-name-prefix cleanmarket- --query 'MetricAlarms[].[AlarmName,StateValue]' --output table
