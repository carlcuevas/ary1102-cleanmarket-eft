#!/usr/bin/env bash
# Paso 8: DynamoDB (carrito y estado de ordenes, TTL), SQS + DLQ y VPC Endpoint Gateway para DynamoDB
source "$(dirname "$0")/lib.sh"
need_state VPC_ID RT_APP
log "DynamoDB $TABLE_NAME (on-demand, PK userId / SK productId, TTL en expiresAt, PITR)"
if ! aws dynamodb describe-table --table-name "$TABLE_NAME" >/dev/null 2>&1; then
  aws dynamodb create-table --table-name "$TABLE_NAME" --billing-mode PAY_PER_REQUEST \
    --attribute-definitions AttributeName=userId,AttributeType=S AttributeName=productId,AttributeType=S \
    --key-schema AttributeName=userId,KeyType=HASH AttributeName=productId,KeyType=RANGE \
    --tags Key=Project,Value="$PROJECT" >/dev/null
fi
aws dynamodb wait table-exists --table-name "$TABLE_NAME"
aws dynamodb update-time-to-live --table-name "$TABLE_NAME" --time-to-live-specification Enabled=true,AttributeName=expiresAt >/dev/null 2>&1 || true
aws dynamodb update-continuous-backups --table-name "$TABLE_NAME" --point-in-time-recovery-specification PointInTimeRecoveryEnabled=true >/dev/null 2>&1 || warn "PITR no habilitado (permiso del lab)"
ok "TTL: $(aws dynamodb describe-time-to-live --table-name "$TABLE_NAME" --query TimeToLiveDescription.TimeToLiveStatus --output text)"

log "SQS: cola de ordenes + DLQ (visibilidad 360 s = 6 x timeout de Process-Order, maxReceiveCount 3, SSE-SQS)"
DLQ_URL=$(aws sqs create-queue --queue-name "$DLQ_NAME" --attributes SqsManagedSseEnabled=true,MessageRetentionPeriod=1209600 --tags Project="$PROJECT" --query QueueUrl --output text)
DLQ_ARN=$(aws sqs get-queue-attributes --queue-url "$DLQ_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)
ATTR=$(jq -nc --arg d "$DLQ_ARN" '{VisibilityTimeout:"360",SqsManagedSseEnabled:"true",MessageRetentionPeriod:"345600",RedrivePolicy:({deadLetterTargetArn:$d,maxReceiveCount:"3"}|tojson)}')
SQS_URL=$(aws sqs create-queue --queue-name "$QUEUE_NAME" --attributes "$ATTR" --tags Project="$PROJECT" --query QueueUrl --output text 2>/dev/null) || \
  { SQS_URL=$(aws sqs get-queue-url --queue-name "$QUEUE_NAME" --query QueueUrl --output text); aws sqs set-queue-attributes --queue-url "$SQS_URL" --attributes "$ATTR"; }
save_state SQS_URL "$SQS_URL"; save_state DLQ_URL "$DLQ_URL"
save_state SQS_ARN "$(aws sqs get-queue-attributes --queue-url "$SQS_URL" --attribute-names QueueArn --query Attributes.QueueArn --output text)"
ok "$SQS_URL"; ok "$DLQ_URL"

log "VPC Endpoint Gateway para DynamoDB (asociado a la tabla de rutas APP)"
EP=$(aws ec2 describe-vpc-endpoints --filters Name=vpc-id,Values="$VPC_ID" Name=service-name,Values="com.amazonaws.$REGION.dynamodb" --query 'VpcEndpoints[?State!=`deleted`].VpcEndpointId' --output text)
if [ -z "$EP" ]; then
  EP=$(aws ec2 create-vpc-endpoint --vpc-id "$VPC_ID" --vpc-endpoint-type Gateway --service-name "com.amazonaws.$REGION.dynamodb" --route-table-ids "$RT_APP" \
    --tag-specifications "$(tags vpc-endpoint cleanmarket-dynamodb-endpoint)" --query VpcEndpoint.VpcEndpointId --output text)
fi
save_state VPCE_ID "$EP"; ok "$EP"
