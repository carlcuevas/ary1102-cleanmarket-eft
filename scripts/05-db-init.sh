#!/usr/bin/env bash
# Paso 5: espera RDS, guarda el endpoint y carga el esquema con un Job dentro del cluster (acceso autorizado a la RDS privada)
source "$(dirname "$0")/lib.sh"
log "Esperando RDS available (Multi-AZ tarda ~15-20 min en total)"
aws rds wait db-instance-available --db-instance-identifier "$RDS_ID"
save_state RDS_ENDPOINT "$(aws rds describe-db-instances --db-instance-identifier "$RDS_ID" --query 'DBInstances[0].Endpoint.Address' --output text)"
ok "Endpoint privado: $RDS_ENDPOINT"
aws rds describe-db-instances --db-instance-identifier "$RDS_ID" \
  --query 'DBInstances[0].{MultiAZ:MultiAZ,Publico:PubliclyAccessible,Cifrado:StorageEncrypted,AZ:AvailabilityZone,Standby:SecondaryAvailabilityZone}' --output table

kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl label namespace "$NAMESPACE" app=cleanmarket --overwrite >/dev/null
kubectl -n "$NAMESPACE" create secret generic db-bootstrap \
  --from-literal=DB_HOST="$RDS_ENDPOINT" --from-literal=DB_NAME="$DB_NAME" \
  --from-literal=ADMIN_USER="$DB_ADMIN_USER" --from-literal=ADMIN_PASS="$DB_ADMIN_PASS" \
  --from-literal=APP_USER="$APP_DB_USER" --from-literal=APP_PASS="$APP_DB_PASS" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n "$NAMESPACE" create configmap cleanmarket-init-sql --from-file=init.sql="$ROOT_DIR/app/sql/init.sql" --dry-run=client -o yaml | kubectl apply -f - >/dev/null

kubectl -n "$NAMESPACE" delete job init-db --ignore-not-found >/dev/null
RENDER_VARS='${NAMESPACE}' render "$ROOT_DIR/k8s/00-db-init-job.yaml" | kubectl apply -f - >/dev/null
kubectl -n "$NAMESPACE" wait --for=condition=complete job/init-db --timeout=300s || { kubectl -n "$NAMESPACE" logs job/init-db --tail=50; die "El Job init-db fallo"; }
kubectl -n "$NAMESPACE" logs job/init-db
log "Base de datos lista (productos, ordenes con order_id UNIQUE y usuario $APP_DB_USER)"
