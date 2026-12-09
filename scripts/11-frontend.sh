#!/usr/bin/env bash
# Paso 11: publica el frontend (HTML, CSS, JS) en S3 Static Website Hosting con la URL del stage de API Gateway en js/config.js
source "$(dirname "$0")/lib.sh"
need_state API_URL ACCOUNT_ID
BUCKET="cleanmarket-frontend-$ACCOUNT_ID"; save_state BUCKET "$BUCKET"
OUT="$ROOT_DIR/build/frontend"; rm -rf "$OUT"; mkdir -p "$OUT"; cp -r "$ROOT_DIR/app/frontend/." "$OUT/"
printf 'window.CLEANMARKET_CONFIG = %s;\n' "$(jq -nc --arg u "$API_URL" '{apiBase:$u,serverlessEnabled:true}')" > "$OUT/js/config.js"
grep -q "$API_URL" "$OUT/js/config.js" || die "No se escribio la URL del API en config.js"
aws s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1 || aws s3api create-bucket --bucket "$BUCKET" >/dev/null
aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging "TagSet=[{Key=Project,Value=$PROJECT}]" >/dev/null 2>&1 || true
aws s3api put-bucket-encryption --bucket "$BUCKET" --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}' >/dev/null 2>&1 || true
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=false,RestrictPublicBuckets=false 2>/dev/null || warn "No pude ajustar Block Public Access del bucket"
aws s3api put-bucket-website --bucket "$BUCKET" --website-configuration '{"IndexDocument":{"Suffix":"index.html"},"ErrorDocument":{"Key":"index.html"}}'
cat > "$ROOT_DIR/build/policy.json" <<JSON
{"Version":"2012-10-17","Statement":[{"Sid":"LecturaPublicaSoloObjetos","Effect":"Allow","Principal":"*","Action":"s3:GetObject","Resource":"arn:aws:s3:::$BUCKET/*"}]}
JSON
aws s3api put-bucket-policy --bucket "$BUCKET" --policy "file://$ROOT_DIR/build/policy.json" || warn "Politica publica rechazada (revisa Block Public Access de la cuenta con el docente)"
aws s3 sync "$OUT" "s3://$BUCKET" --delete --cache-control no-cache >/dev/null
save_state SITE_URL "http://$BUCKET.s3-website-$REGION.amazonaws.com"
save_state SITE_HTTPS "https://$BUCKET.s3.$REGION.amazonaws.com/index.html"
ok "$SITE_URL"; ok "$SITE_HTTPS (alternativa HTTPS si el navegador fuerza https)"
echo "  GET sitio -> $(curl -s -o /dev/null -w '%{http_code}' "$SITE_URL")"
