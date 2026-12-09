#!/usr/bin/env bash
# IE3.3.1: recuperacion de UN pod (sin borrar el Deployment ni usar --force), con consultas HTTP antes / durante / despues.
# Sirve para el registro previo y para la demo en vivo: muestra el pod original, lo elimina y espera el reemplazo Ready.
# Uso: bash scripts/evidence/33-recuperacion.sh [deployment=get-products]
source "$(dirname "$0")/../lib.sh"
need_state API_URL
DEP=${1:-get-products}; S=$(stamp); OUT="$ROOT_DIR/evidencias/recuperacion-$S.json"
log "ANTES: pods de $DEP (nombre, UID, nodo, zona)"
kubectl -n "$NAMESPACE" get pods -l app="$DEP" -o custom-columns='POD:.metadata.name,UID:.metadata.uid,NODO:.spec.nodeName,LISTO:.status.conditions[?(@.type=="Ready")].status,INICIO:.status.startTime'
echo "  GET /api/products -> $(curl -s -o /dev/null -w '%{http_code} en %{time_total}s' "$API_URL/api/products")"
log "Eliminando 1 pod (kubectl delete pod <nombre> --wait=false) y consultando la API cada 0,25 s"
set +e
python3 -I "$ROOT_DIR/tests/architecture.py" recover --api-url "$API_URL" --deployment "$DEP" --output "$OUT"; RC=$?
set -e
log "DESPUES: pods de $DEP"
kubectl -n "$NAMESPACE" get pods -l app="$DEP" -o custom-columns='POD:.metadata.name,UID:.metadata.uid,NODO:.spec.nodeName,LISTO:.status.conditions[?(@.type=="Ready")].status,INICIO:.status.startTime'
kubectl -n "$NAMESPACE" get events --field-selector involvedObject.kind=Pod --sort-by=.lastTimestamp 2>/dev/null | grep "$DEP" | tail -8
python3 "$(dirname "$0")/resumen.py" recuperacion "$OUT" | tee "$ROOT_DIR/evidencias/recuperacion-$S.md"
[ $RC -eq 0 ] && ok "Registro: ${OUT#"$ROOT_DIR"/}" || { fail "No se acredito el reemplazo en 120 s (ver $OUT)"; exit 1; }
