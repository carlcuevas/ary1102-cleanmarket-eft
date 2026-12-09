#!/usr/bin/env bash
# Paso 7: 4 Deployments (2 replicas c/u) + Services + HPA (2-5, CPU 70 %) y un Ingress (ALB) que despacha por metodo HTTP
source "$(dirname "$0")/lib.sh"
need_state ECR_URI RDS_ENDPOINT PUB_A PUB_B SG_ALB
kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n "$NAMESPACE" create configmap cleanmarket-config --from-literal=DB_HOST="$RDS_ENDPOINT" --from-literal=DB_NAME="$DB_NAME" --from-literal=DB_PORT=3306 --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n "$NAMESPACE" create secret generic cleanmarket-secret --from-literal=DB_USER="$APP_DB_USER" --from-literal=DB_PASS="$APP_DB_PASS" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
ok "ConfigMap cleanmarket-config y Secret cleanmarket-secret (usuario de app sin DROP/ALTER)"
for SVC in "${SERVICES[@]}"; do
  PORT=$(port_of "$SVC") SVC=$SVC RENDER_VARS='${SVC} ${PORT} ${NAMESPACE} ${ECR_URI}' render "$ROOT_DIR/k8s/10-service.tpl.yaml" | kubectl apply -f - >/dev/null
  ok "$SVC:$(port_of "$SVC")"
done
RENDER_VARS='${NAMESPACE} ${PUB_A} ${PUB_B} ${SG_ALB} ${ALB_NAME}' render "$ROOT_DIR/k8s/20-ingress.yaml" | kubectl apply -f - >/dev/null
for s in "${SERVICES[@]}"; do kubectl -n "$NAMESPACE" rollout status deploy/"$s" --timeout=300s; done
log "Esperando el ALB (2-4 min)"
H=""
for i in $(seq 1 40); do
  H=$(kubectl -n "$NAMESPACE" get ingress cleanmarket-ingress -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)
  [ -n "$H" ] && break; sleep 10
done
[ -n "$H" ] || { kubectl -n "$NAMESPACE" describe ingress cleanmarket-ingress | tail -15; die "El ALB no aparecio (revisa los eventos del Ingress)"; }
save_state ALB_DNS "$H"; ok "ALB $ALB_DNS"
log "Esperando targets healthy (8 pods en 4 target groups)"
for _ in $(seq 1 36); do
  LB=$(aws elbv2 describe-load-balancers --names "$ALB_NAME" --query 'LoadBalancers[0].LoadBalancerArn' --output text 2>/dev/null || true)
  BAD=0; N=0; HEALTHY=0
  if [ -n "$LB" ] && [ "$LB" != None ]; then
    for tg in $(aws elbv2 describe-target-groups --load-balancer-arn "$LB" --query 'TargetGroups[].TargetGroupArn' --output text); do
      N=$((N+1))
      BAD=$((BAD + $(aws elbv2 describe-target-health --target-group-arn "$tg" --query "length(TargetHealthDescriptions[?TargetHealth.State!='healthy'])" --output text)))
      HEALTHY=$((HEALTHY + $(aws elbv2 describe-target-health --target-group-arn "$tg" --query "length(TargetHealthDescriptions[?TargetHealth.State=='healthy'])" --output text)))
    done
  fi
  [ "$N" -ge 4 ] && [ "$BAD" -eq 0 ] && [ "$HEALTHY" -ge 8 ] && break; sleep 10
done
echo "  target groups: $N | healthy: $HEALTHY | no healthy: $BAD"
echo "  GET  /api/products via ALB -> $(curl -s -o /dev/null -w '%{http_code}' "http://$ALB_DNS/api/products")"
echo "  POST {} via ALB (debe responder create-product con 400) -> $(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' -d '{}' "http://$ALB_DNS/api/products")"
kubectl -n "$NAMESPACE" get pods -o wide; kubectl -n "$NAMESPACE" get svc,hpa,ingress
