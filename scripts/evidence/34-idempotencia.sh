#!/usr/bin/env bash
# IE4.2.1: reentrega del MISMO evento de orden por SQS (mismo orderId y contenido) y comprobacion de UNA sola fila en RDS.
#   bash scripts/evidence/34-idempotencia.sh            -> crea una orden nueva, la procesa, guarda su evento original y lo reenvia
#   bash scripts/evidence/34-idempotencia.sh --replay   -> (defensa) reenvia el evento ya guardado en evidencias/idempotencia.event.json
source "$(dirname "$0")/../lib.sh"
need_state API_URL SQS_URL
S=$(stamp); OUT="$ROOT_DIR/evidencias/idempotencia-$S.json"; EVENT="$ROOT_DIR/evidencias/idempotencia.event.json"
ARGS=(--api-url "$API_URL" --queue-url "$SQS_URL" --processor-function "$FN_PROCESS" --namespace "$NAMESPACE" --region "$REGION" --output "$OUT")
if [ "${1:-}" = --replay ]; then
  [ -f "$EVENT" ] || die "No existe $EVENT: corre primero sin --replay"
  ARGS+=(--event-file "$EVENT"); log "Reenviando el evento original guardado (orderId $(jq -r .orderId "$EVENT"))"
else log "Creando una orden de prueba, esperando 'procesado' y reenviando el mismo evento"; fi
python3 -I "$ROOT_DIR/tests/idempotency.py" "${ARGS[@]}"
# idempotency.py guarda el evento junto al resultado; se deja una copia estable para --replay
[ -f "${OUT%.json}.event.json" ] && cp "${OUT%.json}.event.json" "$EVENT"
OID=$(jq -r .orderId "$OUT"); MID=$(jq -r .messageId "$OUT")
log "Consulta SQL de comprobacion (desde un pod de la capa APP, unico origen autorizado a la RDS)"
echo "  SELECT order_id,total,estado,processed_at FROM ordenes WHERE order_id='$OID';"
kubectl -n "$NAMESPACE" exec deploy/get-products -- node -e "(async()=>{const c=await require('mysql2/promise').createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME});const [r]=await c.execute('SELECT order_id,total,estado,processed_at FROM ordenes WHERE order_id=?',[process.argv[1]]);console.table(r);await c.end()})()" "$OID"
log "CloudWatch Logs de $FN_PROCESS con el nuevo messageId $MID"
aws logs filter-log-events --log-group-name "/aws/lambda/$FN_PROCESS" --filter-pattern "\"$MID\"" --query 'events[].[timestamp,message]' --output text | tail -3
echo "  DLQ: $(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names ApproximateNumberOfMessages --query Attributes.ApproximateNumberOfMessages --output text) mensajes"
python3 "$(dirname "$0")/resumen.py" idempotencia "$OUT" | tee "$ROOT_DIR/evidencias/idempotencia-$S.md"
