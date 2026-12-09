#!/usr/bin/env bash
# IE4.3.1: prueba funcional de extremo a extremo con tests/e2e.py del paquete EFT (CRUD + carrito + orden + confirmacion).
source "$(dirname "$0")/../lib.sh"
need_state API_URL
OUT="$ROOT_DIR/evidencias/e2e-$(stamp).json"
log "E2E contra $API_URL"
python3 -I "$ROOT_DIR/tests/e2e.py" "$API_URL" --output "$OUT"
OID=$(jq -r .orderId "$OUT")
ROW=$(kubectl -n "$NAMESPACE" exec deploy/get-products -- node -e "(async()=>{const c=await require('mysql2/promise').createConnection({host:process.env.DB_HOST,user:process.env.DB_USER,password:process.env.DB_PASS,database:process.env.DB_NAME});const [r]=await c.execute('SELECT order_id,user_id,total,estado,processed_at FROM ordenes WHERE order_id=?',[process.argv[1]]);console.log(JSON.stringify(r));await c.end()})()" "$OID")
jq --argjson r "$ROW" '. + {rds_rows:$r, fecha_local:(now|strflocaltime("%Y-%m-%d %H:%M:%S"))}' "$OUT" > "$OUT.tmp" && mv "$OUT.tmp" "$OUT"
ok "orden $OID -> RDS: $ROW"
ok "Registro: ${OUT#"$ROOT_DIR"/}"
