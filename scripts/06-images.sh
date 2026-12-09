#!/usr/bin/env bash
# Paso 6: construye las 4 imagenes Node.js 22 (linux/amd64, igual que los nodos t3.medium) y las sube a ECR con escaneo al subir
source "$(dirname "$0")/lib.sh"
need_state ACCOUNT_ID
have docker || die "Docker no disponible"
docker info >/dev/null 2>&1 || die "El demonio de Docker no responde (cierra y reabre CloudShell)"
ECR_URI="$ACCOUNT_ID.dkr.ecr.$REGION.amazonaws.com"; save_state ECR_URI "$ECR_URI"
aws ecr get-login-password | docker login --username AWS --password-stdin "$ECR_URI" >/dev/null 2>&1 || die "Login a ECR fallo"
ok "Login ECR $ECR_URI"
# Imagen base desde el espejo oficial de ECR Public (evita el limite de descargas de Docker Hub)
BASE=public.ecr.aws/docker/library/node:22-alpine
docker pull --platform linux/amd64 "$BASE" >/dev/null 2>&1 || { warn "ECR Public no respondio; uso Docker Hub"; BASE=node:22-alpine; }
STAGE="$ROOT_DIR/build/img"; rm -rf "$STAGE"; mkdir -p "$STAGE"
TAG="v$(date -u +%Y%m%d%H%M)"; save_state IMAGE_TAG "$TAG"
for svc in "${SERVICES[@]}"; do
  repo="cleanmarket-$svc"; log "$repo"
  aws ecr describe-repositories --repository-names "$repo" >/dev/null 2>&1 || \
    aws ecr create-repository --repository-name "$repo" --image-scanning-configuration scanOnPush=true \
      --encryption-configuration encryptionType=AES256 --tags Key=Project,Value="$PROJECT" >/dev/null
  cp -r "$ROOT_DIR/app/microservicios/$svc" "$STAGE/$svc"
  sed -i "s|^FROM .*|FROM $BASE|" "$STAGE/$svc/Dockerfile"
  docker build --platform linux/amd64 -t "$ECR_URI/$repo:latest" -t "$ECR_URI/$repo:$TAG" "$STAGE/$svc" >"$STAGE/$svc.build.log" 2>&1 || { tail -15 "$STAGE/$svc.build.log"; die "docker build de $svc fallo"; }
  for t in latest "$TAG"; do docker push "$ECR_URI/$repo:$t" >"$STAGE/$svc.push.log" 2>&1 || { tail -15 "$STAGE/$svc.push.log"; die "docker push de $svc fallo"; }; done
  ok "$repo:latest y :$TAG publicados"
done
docker image prune -af >/dev/null 2>&1 || true   # CloudShell tiene poco disco
aws ecr describe-images --repository-name cleanmarket-get-products --query 'imageDetails[].[imageTags[0],imagePushedAt,imageSizeInBytes]' --output table
log "Imagenes listas"
