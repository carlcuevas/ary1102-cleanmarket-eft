#!/usr/bin/env bash
# IE3.2.2: registro fechado del HPA bajo carga real (antes / durante / despues) con tests/architecture.py del paquete EFT.
# Uso: bash scripts/evidence/32-hpa.sh [workers=48] [duracion=240] [enfriamiento=240]
# Preparalo ANTES de la defensa (dura ~8-10 min); en la defensa se muestra el JSON/CSV y el HPA activo.
source "$(dirname "$0")/../lib.sh"
need_state API_URL
W=${1:-48}; DUR=${2:-240}; COOL=${3:-240}; S=$(stamp)
OUT="$ROOT_DIR/evidencias/hpa-$S.json"; CTX="$ROOT_DIR/evidencias/hpa-$S.contexto.txt"
log "Contexto de la prueba -> ${CTX#"$ROOT_DIR"/}"
{
  echo "Fecha local: $(date '+%Y-%m-%d %H:%M:%S %Z') | Cuenta $ACCOUNT_ID | Region $REGION | Cluster $CLUSTER_NAME"
  echo "Carga: $W workers concurrentes sobre GET $API_URL/api/products durante $DUR s (enfriamiento $COOL s); origen: AWS CloudShell"
  echo "Camino: CloudShell -> API Gateway (stage prod, throttling $API_RATE/$API_BURST) -> ALB -> pods get-products -> RDS"
  echo; kubectl -n "$NAMESPACE" get hpa get-products-hpa -o custom-columns='HPA:.metadata.name,MIN:.spec.minReplicas,MAX:.spec.maxReplicas,OBJETIVO_CPU_%:.spec.metrics[0].resource.target.averageUtilization,VENTANA_BAJADA_s:.spec.behavior.scaleDown.stabilizationWindowSeconds'
  echo; kubectl -n "$NAMESPACE" get deploy get-products -o custom-columns='DEPLOY:.metadata.name,CPU_SOLICITADA:.spec.template.spec.containers[0].resources.requests.cpu,CPU_LIMITE:.spec.template.spec.containers[0].resources.limits.cpu,MEM_SOLICITADA:.spec.template.spec.containers[0].resources.requests.memory,MEM_LIMITE:.spec.template.spec.containers[0].resources.limits.memory'
  echo; echo "Node Group: $(aws eks describe-nodegroup --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP" --query 'nodegroup.[instanceTypes[0],scalingConfig]' --output json | jq -c .)"
  echo "Nodos antes:"; kubectl get nodes -L topology.kubernetes.io/zone --no-headers
  echo; echo "Uso antes:"; kubectl -n "$NAMESPACE" top pods -l app=get-products 2>/dev/null; kubectl top nodes 2>/dev/null
} | tee "$CTX"
log "Carga en curso: se registra CPU/HPA, replicas deseadas/disponibles y respuestas HTTP cada 15 s"
kubectl -n "$NAMESPACE" get hpa get-products-hpa --watch --output-watch-events 2>/dev/null | while read -r l; do echo "$(date +%H:%M:%S) $l"; done > "$ROOT_DIR/evidencias/hpa-$S.watch.txt" &
WATCH=$!
set +e
python3 -I "$ROOT_DIR/tests/architecture.py" load --api-url "$API_URL" --workers "$W" --duration "$DUR" --cooldown "$COOL" --output "$OUT"; RC=$?
set -e
kill "$WATCH" 2>/dev/null || true
{ echo; echo "Nodos despues:"; kubectl get nodes -L topology.kubernetes.io/zone --no-headers; echo; echo "Uso despues:"; kubectl -n "$NAMESPACE" top pods -l app=get-products 2>/dev/null; } | tee -a "$CTX"
python3 "$(dirname "$0")/resumen.py" hpa "$OUT" | tee "$ROOT_DIR/evidencias/hpa-$S.md"
[ $RC -eq 0 ] && ok "HPA: aumento y retorno observados. Registro: ${OUT#"$ROOT_DIR"/}" || { fail "La prueba no acredito escalamiento (ver $OUT). Revisa metricas, carga y capacidad; no presentes la configuracion como prueba."; exit 1; }
