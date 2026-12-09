#!/usr/bin/env bash
# Paso 9: empaqueta y despliega las 3 Lambdas (nodejs22.x, LabRole), limita su concurrencia y conecta SQS -> Process-Order
source "$(dirname "$0")/lib.sh"
need_state LAB_ROLE_ARN SQS_URL SQS_ARN RDS_ENDPOINT APP_A APP_B SG_LAMBDA
BUILD="$ROOT_DIR/build/lambda"; rm -rf "$BUILD"; mkdir -p "$BUILD"
zipdir() { python3 - "$1" "$2" <<'PY'
import os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(src):
        for f in files:
            p = os.path.join(root, f); z.write(p, os.path.relpath(p, src))
PY
}
log "Empaquetando (index.js + package.json + lock + node_modules en la raiz del ZIP)"
for f in procesar-carrito crear-orden procesar-orden; do
  cp -r "$ROOT_DIR/app/lambda/$f" "$BUILD/$f"
  (cd "$BUILD/$f" && npm ci --omit=dev --no-audit --no-fund >/dev/null 2>&1) || die "npm ci de $f fallo"
  zipdir "$BUILD/$f" "$BUILD/$f.zip"; ok "$f.zip ($(du -h "$BUILD/$f.zip" | cut -f1))"
done

deploy() { # nombre zip timeout env-json [args extra]
  local name=$1 zip=$2 to=$3 envj=$4; shift 4
  if aws lambda get-function --function-name "$name" >/dev/null 2>&1; then
    aws lambda update-function-code --function-name "$name" --zip-file "fileb://$zip" >/dev/null
    aws lambda wait function-updated-v2 --function-name "$name"
    aws lambda update-function-configuration --function-name "$name" --timeout "$to" --memory-size 256 --environment "$envj" "$@" >/dev/null
    aws lambda wait function-updated-v2 --function-name "$name"
  else
    aws lambda create-function --function-name "$name" --runtime nodejs22.x --architectures "$LAMBDA_ARCH" --handler index.handler \
      --role "$LAB_ROLE_ARN" --zip-file "fileb://$zip" --timeout "$to" --memory-size 256 --environment "$envj" \
      --tags Project="$PROJECT" "$@" >/dev/null
    aws lambda wait function-active-v2 --function-name "$name"
  fi
  aws logs create-log-group --log-group-name "/aws/lambda/$name" >/dev/null 2>&1 || true
  aws logs put-retention-policy --log-group-name "/aws/lambda/$name" --retention-in-days 14 >/dev/null 2>&1 || true
  if aws lambda put-function-concurrency --function-name "$name" --reserved-concurrent-executions "$LAMBDA_RESERVED" >/dev/null 2>&1; then
    ok "$name (concurrencia reservada $LAMBDA_RESERVED)"
  else warn "$name creada, pero la cuota de la cuenta no permitio reservar $LAMBDA_RESERVED (documentar)"; fi
}
log "Funciones"
deploy "$FN_CART"  "$BUILD/procesar-carrito.zip" 30 "$(jq -nc --arg t "$TABLE_NAME" '{Variables:{TABLE_NAME:$t}}')"
deploy "$FN_ORDER" "$BUILD/crear-orden.zip" 30 "$(jq -nc --arg t "$TABLE_NAME" --arg q "$SQS_URL" '{Variables:{TABLE_NAME:$t,QUEUE_URL:$q}}')"
deploy "$FN_PROCESS" "$BUILD/procesar-orden.zip" 60 \
  "$(jq -nc --arg t "$TABLE_NAME" --arg h "$RDS_ENDPOINT" --arg u "$APP_DB_USER" --arg p "$APP_DB_PASS" --arg d "$DB_NAME" '{Variables:{TABLE_NAME:$t,DB_HOST:$h,DB_USER:$u,DB_PASS:$p,DB_NAME:$d,DB_PORT:"3306"}}')" \
  --vpc-config "SubnetIds=$APP_A,$APP_B,SecurityGroupIds=$SG_LAMBDA"
save_state CART_ARN "$(aws lambda get-function --function-name "$FN_CART" --query Configuration.FunctionArn --output text)"
save_state ORDER_ARN "$(aws lambda get-function --function-name "$FN_ORDER" --query Configuration.FunctionArn --output text)"

log "Trigger SQS -> Process-Order (lote 1, maximo $SQS_MAX_CONCURRENCY consumidores para no agotar conexiones MySQL)"
UUID=$(aws lambda list-event-source-mappings --function-name "$FN_PROCESS" --event-source-arn "$SQS_ARN" --query 'EventSourceMappings[0].UUID' --output text)
if [ "$UUID" = None ] || [ -z "$UUID" ]; then
  UUID=$(aws lambda create-event-source-mapping --function-name "$FN_PROCESS" --event-source-arn "$SQS_ARN" \
    --batch-size 1 --scaling-config "MaximumConcurrency=$SQS_MAX_CONCURRENCY" --query UUID --output text)
fi
save_state MAPPING_UUID "$UUID"
for _ in $(seq 1 30); do S=$(aws lambda get-event-source-mapping --uuid "$UUID" --query State --output text); [ "$S" = Enabled ] && break; sleep 5; done
aws lambda get-event-source-mapping --uuid "$UUID" --query '{Estado:State,Lote:BatchSize,MaxConcurrencia:ScalingConfig.MaximumConcurrency}' --output table
