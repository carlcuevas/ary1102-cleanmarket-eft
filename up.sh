#!/usr/bin/env bash
# CleanMarket EFT - punto de entrada unico (ejecutar en AWS CloudShell del Learner Lab).
#   ./up.sh            Despliega TODO (scripts 00 a 12) en segundo plano, muestra el avance y termina con verify. Reanuda si se corta.
#   ./up.sh resume     Despierta un laboratorio ya desplegado (credenciales, nodos, trigger SQS, targets) y verifica. ~5-8 min.
#   ./up.sh verify     Solo la verificacion end-to-end (deja registro fechado en evidencias/).
#   ./up.sh status     Nodos, pods, HPA, targets y trigger SQS.
#   ./up.sh pause      Baja los nodos a 0 para ahorrar presupuesto.
#   ./up.sh destroy    Elimina todos los recursos de CleanMarket (orden inverso, retomable).
#   ./up.sh evidence   Corre las 3 pruebas de la pauta (HPA, recuperacion de pod, idempotencia) y el snapshot de red/seguridad.
# Variables opcionales: ALARM_EMAIL=correo@dominio.cl  FORCE=1 (repite pasos)  DRY_RUN=1 (solo lista los pasos)
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
export PATH="$HOME/bin:$PATH"
mkdir -p logs evidencias
c()   { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
okm() { printf '  \033[1;32m[ok]\033[0m %s\n' "$*"; }
bad() { printf '  \033[1;31m[xx]\033[0m %s\n' "$*"; }

if [ $# -eq 0 ] && [ -z "${UP_CHILD:-}" ] && [ "${DRY_RUN:-0}" != 1 ]; then
  if pgrep -f "[u]p.sh" | grep -qv "^$$\$"; then c "Ya hay un despliegue en curso; muestro el avance (Ctrl+C solo sale de la vista)"
  else UP_CHILD=1 nohup "$PWD/up.sh" > up.log 2>&1 & sleep 1; c "Despliegue lanzado en segundo plano (Ctrl+C solo sale de la vista; ./up.sh vuelve a mostrarlo)"; fi
  touch up.log; exec tail -n +1 -f up.log
fi

STEPS=(00-preflight 01-network 02-rds 03-eks 04-addons 05-db-init 06-images 07-eks-apps 08-data 09-lambdas 10-apigw 11-frontend 12-monitoring)
cfg() { set -a; source config.env; [ -f state.env ] && source state.env; set +a; export AWS_DEFAULT_REGION="$REGION" AWS_PAGER=""; }

full() {
  local t0=$SECONDS
  c "Despliegue completo: ${#STEPS[@]} pasos (60-75 min la primera vez; RDS Multi-AZ y EKS son los lentos)"
  for s in "${STEPS[@]}"; do
    if [ "${DRY_RUN:-0}" = 1 ]; then echo "  - scripts/$s.sh"; continue; fi
    if [ -f "logs/.ok-$s" ] && [ "${FORCE:-0}" != 1 ]; then okm "$s ya estaba listo (FORCE=1 para repetir)"; continue; fi
    c "Paso $s"; local t1=$SECONDS
    if bash "scripts/$s.sh" 2>&1 | tee "logs/${s%%-*}.log"; [ "${PIPESTATUS[0]}" -eq 0 ]; then
      touch "logs/.ok-$s"; okm "$s listo en $((SECONDS - t1)) s"
    else bad "Fallo $s. Revisa logs/${s%%-*}.log y vuelve a correr ./up.sh (continua desde este paso)."; exit 1; fi
  done
  [ "${DRY_RUN:-0}" = 1 ] && exit 0
  verify; cfg
  c "Listo en $(( (SECONDS - t0) / 60 )) min. Sitio: ${SITE_URL:-?}  |  API: ${API_URL:-?}"
}
verify() { c "Verificacion end-to-end"; bash scripts/verify.sh; }

resume() {
  cfg; c "Despertando el laboratorio"
  aws sts get-caller-identity --query Arn --output text >/dev/null 2>&1 || { bad "Sin credenciales AWS: Start Lab y abre CloudShell."; exit 1; }
  aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$REGION" >/dev/null && okm "kubeconfig"
  ST=$(aws rds describe-db-instances --db-instance-identifier "$RDS_ID" --query 'DBInstances[0].DBInstanceStatus' --output text 2>/dev/null)
  if [ "$ST" = stopped ]; then c "RDS detenida por el lab: iniciando (5-10 min)"; aws rds start-db-instance --db-instance-identifier "$RDS_ID" >/dev/null; fi
  [ "$ST" != available ] && { c "Esperando RDS available"; aws rds wait db-instance-available --db-instance-identifier "$RDS_ID"; }
  okm "RDS available"
  bash scripts/nodes.sh resume
  c "Esperando nodos Ready (hasta 10 min)"
  for _ in $(seq 1 60); do n=$(kubectl get nodes --no-headers 2>/dev/null | grep -c ' Ready' || true); [ "${n:-0}" -ge "$NODE_DESIRED" ] && break; sleep 10; done
  kubectl get nodes -L topology.kubernetes.io/zone --no-headers 2>/dev/null | sed 's/^/    /'
  c "Habilitando el trigger SQS -> Process-Order"
  [ -n "${MAPPING_UUID:-}" ] && aws lambda update-event-source-mapping --uuid "$MAPPING_UUID" --enabled >/dev/null 2>&1 && okm "trigger habilitado"
  c "Esperando pods y targets del ALB"
  for i in 1 2 3 4 5; do
    if bash scripts/verify.sh > logs/verify-resume.log 2>&1; then okm "TODO OK"; tail -n 3 logs/verify-resume.log; return 0; fi
    echo "    aun no esta todo sano (intento $i/5); espero 60 s..."; sleep 60
  done
  bad "Quedaron comprobaciones fallidas:"; grep -a "xx" logs/verify-resume.log | sed 's/^/    /'; exit 1
}
status() {
  cfg
  kubectl get nodes -L topology.kubernetes.io/zone 2>&1 | sed 's/^/  /'
  kubectl -n "$NAMESPACE" get pods -o wide 2>&1 | sed 's/^/  /'; kubectl -n "$NAMESPACE" get hpa 2>&1 | sed 's/^/  /'
  aws lambda get-event-source-mapping --uuid "${MAPPING_UUID:-x}" --query State --output text 2>&1 | sed 's/^/  trigger SQS: /'
}
evidence() {
  bash scripts/evidence/30-snapshot.sh && bash scripts/evidence/31-e2e.sh && bash scripts/evidence/32-hpa.sh \
    && bash scripts/evidence/33-recuperacion.sh && bash scripts/evidence/34-idempotencia.sh && bash scripts/evidence/35-resumen.sh
}
case "${1:-full}" in
  full|up) full ;;
  resume)  resume ;;
  verify)  cfg; verify ;;
  pause)   bash scripts/nodes.sh pause ;;
  status)  status ;;
  evidence) evidence ;;
  destroy) bash scripts/99-destroy.sh ;;
  *) sed -n '2,11p' "$0"; exit 1 ;;
esac
