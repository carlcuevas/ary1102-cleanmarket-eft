#!/usr/bin/env bash
# Paso 0: verifica herramientas, cuenta y version de EKS. Instala kubectl y helm en ~/bin si faltan.
source "$(dirname "$0")/lib.sh"
mkdir -p "$HOME/bin"
ARCH=$(uname -m); case "$ARCH" in x86_64) A=amd64;; aarch64) A=arm64;; *) die "Arquitectura $ARCH no soportada";; esac

log "Herramientas"
for t in aws jq openssl curl python3 node npm; do have $t && ok "$t" || die "Falta $t"; done
if ! have envsubst; then
  warn "Falta envsubst: instalando gettext"
  (sudo dnf install -y gettext >/dev/null 2>&1 || sudo yum install -y gettext >/dev/null 2>&1) || true
  have envsubst || die "envsubst requerido: sudo dnf install -y gettext"
fi
ok envsubst
have docker && docker info >/dev/null 2>&1 && ok "docker" || warn "docker no responde (se necesita en 06-images; reabre CloudShell si falla)"

log "Cuenta AWS"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text) || die "Sin credenciales: inicia el Learner Lab (Start Lab) y abre CloudShell"
save_state ACCOUNT_ID "$ACCOUNT_ID"; ok "Cuenta $ACCOUNT_ID, region $REGION"
LAB_ROLE_ARN=$(aws iam get-role --role-name LabRole --query Role.Arn --output text) || die "No se puede leer LabRole"
save_state LAB_ROLE_ARN "$LAB_ROLE_ARN"; ok "LabRole: $LAB_ROLE_ARN"
N=$(aws ec2 describe-availability-zones --filters Name=state,Values=available --query 'length(AvailabilityZones)' --output text)
[ "$N" -ge 2 ] && ok "$N zonas de disponibilidad" || die "Se requieren 2 AZ"

log "Version de Kubernetes en soporte estandar"
if [ -z "${EKS_VERSION:-}" ]; then
  STD=$(aws eks describe-cluster-versions --query 'clusterVersions[?versionStatus==`STANDARD_SUPPORT`].clusterVersion' --output text 2>/dev/null | tr '\t' '\n' | sort -V || true)
  if [ -z "$STD" ]; then
    warn "No pude listar versiones (AWS CLI antigua o sin permiso); uso K8S_VERSION=$K8S_VERSION"; V="$K8S_VERSION"
  elif echo "$STD" | grep -qx "$K8S_VERSION"; then V="$K8S_VERSION"
  else V=$(echo "$STD" | tail -1); warn "$K8S_VERSION no esta en soporte estandar aqui; uso $V"; fi
  save_state EKS_VERSION "$V"
fi
ok "EKS $EKS_VERSION (estandar: $(echo "${STD:-?}" | tr '\n' ' '))"

if ! have kubectl; then
  log "Instalando kubectl en ~/bin"
  KV=$(curl -fsSL "https://dl.k8s.io/release/stable-${EKS_VERSION}.txt")
  curl -fsSL -o "$HOME/bin/kubectl" "https://dl.k8s.io/release/${KV}/bin/linux/${A}/kubectl"; chmod +x "$HOME/bin/kubectl"
fi
ok "kubectl $(kubectl version --client -o json | jq -r .clientVersion.gitVersion)"
if ! have helm; then
  log "Instalando helm en ~/bin"
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | USE_SUDO=false HELM_INSTALL_DIR="$HOME/bin" bash >/dev/null
fi
ok "helm $(helm version --short)"
log "Preflight OK"
