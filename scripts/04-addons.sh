#!/usr/bin/env bash
# Paso 4: metrics-server (HPA) y CloudWatch Observability (add-ons), AWS Load Balancer Controller y Cluster Autoscaler (Helm)
source "$(dirname "$0")/lib.sh"
need_state VPC_ID

addon() {
  aws eks describe-addon --cluster-name "$CLUSTER_NAME" --addon-name "$1" >/dev/null 2>&1 || \
    aws eks create-addon --cluster-name "$CLUSTER_NAME" --addon-name "$1" --resolve-conflicts OVERWRITE >/dev/null
  if aws eks wait addon-active --cluster-name "$CLUSTER_NAME" --addon-name "$1" 2>/dev/null; then ok "add-on $1 ACTIVE"
  else warn "add-on $1 no quedo ACTIVE: $(aws eks describe-addon --cluster-name "$CLUSTER_NAME" --addon-name "$1" --query 'addon.[status,health.issues[0].message]' --output text)"; return 1; fi
}
log "Add-ons gestionados"
addon metrics-server || die "metrics-server es obligatorio para el HPA"
if addon amazon-cloudwatch-observability; then save_state CONTAINER_INSIGHTS 1
else save_state CONTAINER_INSIGHTS 0; warn "Container Insights no disponible: se documenta la restriccion del laboratorio (excepcion de la pauta)"; fi

log "AWS Load Balancer Controller (credenciales via rol del nodo = LabRole)"
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo add autoscaler https://kubernetes.github.io/autoscaler >/dev/null 2>&1 || true
helm repo update >/dev/null
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller -n kube-system \
  --set clusterName="$CLUSTER_NAME" --set region="$REGION" --set vpcId="$VPC_ID" --set replicaCount=1 --set keepTLSSecret=true >/dev/null
kubectl -n kube-system rollout status deploy/aws-load-balancer-controller --timeout=240s
# Si una reinstalacion cambio el certificado del webhook, reiniciar para que el pod lo tome
kubectl -n kube-system rollout restart deploy/aws-load-balancer-controller >/dev/null
kubectl -n kube-system rollout status deploy/aws-load-balancer-controller --timeout=240s
for _ in $(seq 1 30); do kubectl -n kube-system get endpoints aws-load-balancer-webhook-service -o jsonpath='{.subsets[0].addresses[0].ip}' 2>/dev/null | grep -q . && break; sleep 5; done
sleep 10
kubectl get ingressclass alb >/dev/null 2>&1 && ok "IngressClass alb (controlador ingress.k8s.aws/alb)" || warn "No aparece IngressClass alb"

if [ "${INSTALL_CLUSTER_AUTOSCALER:-1}" = 1 ]; then
  log "Cluster Autoscaler (escala nodos solo si hay pods Pending; acotado por min/max del Node Group)"
  helm upgrade --install cluster-autoscaler autoscaler/cluster-autoscaler -n kube-system \
    --set autoDiscovery.clusterName="$CLUSTER_NAME" --set awsRegion="$REGION" >/dev/null
  kubectl -n kube-system rollout status deploy/cluster-autoscaler-aws-cluster-autoscaler --timeout=240s || warn "Revisa: kubectl -n kube-system get deploy | grep autoscaler"
fi
kubectl top nodes 2>/dev/null || warn "metrics-server aun sin datos (espera 1-2 min)"
log "Add-ons listos"
