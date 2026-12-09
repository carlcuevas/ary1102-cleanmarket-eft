#!/usr/bin/env bash
# Paso 1: VPC /22, 6 subredes /25 (2 publicas, 2 privadas APP, 2 privadas DATA), IGW, NAT, 3 tablas de rutas y Security Groups por capa
source "$(dirname "$0")/lib.sh"
mapfile -t AZS < <(aws ec2 describe-availability-zones --filters Name=state,Values=available Name=zone-type,Values=availability-zone --query 'AvailabilityZones[].ZoneName' --output text | tr '\t' '\n' | sort | head -2)
AZ_A=${AZS[0]}; AZ_B=${AZS[1]}; save_state AZ_A "$AZ_A"; save_state AZ_B "$AZ_B"; log "AZ: $AZ_A / $AZ_B"

log "VPC $VPC_CIDR"
if [ -z "${VPC_ID:-}" ]; then
  save_state VPC_ID "$(aws ec2 create-vpc --cidr-block "$VPC_CIDR" --tag-specifications "$(tags vpc cleanmarket-vpc)" --query Vpc.VpcId --output text)"
  aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-hostnames '{"Value":true}'
  aws ec2 modify-vpc-attribute --vpc-id "$VPC_ID" --enable-dns-support '{"Value":true}'
fi; ok "$VPC_ID"

mk_subnet() { # VAR nombre cidr az tagKey tagVal
  [ -n "${!1:-}" ] && { ok "$2 ya existe (${!1})"; return; }
  local id; id=$(aws ec2 create-subnet --vpc-id "$VPC_ID" --cidr-block "$3" --availability-zone "$4" \
    --tag-specifications "ResourceType=subnet,Tags=[{Key=Name,Value=$2},{Key=Project,Value=$PROJECT},{Key=$5,Value=$6},{Key=kubernetes.io/cluster/${CLUSTER_NAME},Value=shared}]" \
    --query Subnet.SubnetId --output text)
  save_state "$1" "$id"; ok "$2 $3 $4 $id"
}
log "Subredes"
mk_subnet PUB_A  cleanmarket-pub-a  "$CIDR_PUB_A"  "$AZ_A" kubernetes.io/role/elb 1
mk_subnet PUB_B  cleanmarket-pub-b  "$CIDR_PUB_B"  "$AZ_B" kubernetes.io/role/elb 1
mk_subnet APP_A  cleanmarket-app-a  "$CIDR_APP_A"  "$AZ_A" kubernetes.io/role/internal-elb 1
mk_subnet APP_B  cleanmarket-app-b  "$CIDR_APP_B"  "$AZ_B" kubernetes.io/role/internal-elb 1
mk_subnet DATA_A cleanmarket-data-a "$CIDR_DATA_A" "$AZ_A" Tier data
mk_subnet DATA_B cleanmarket-data-b "$CIDR_DATA_B" "$AZ_B" Tier data

log "Internet Gateway"
if [ -z "${IGW_ID:-}" ]; then
  save_state IGW_ID "$(aws ec2 create-internet-gateway --tag-specifications "$(tags internet-gateway cleanmarket-igw)" --query InternetGateway.InternetGatewayId --output text)"
  aws ec2 attach-internet-gateway --internet-gateway-id "$IGW_ID" --vpc-id "$VPC_ID"
fi; ok "$IGW_ID"

log "NAT Gateway (unico, en cleanmarket-pub-a / $AZ_A: punto unico de falla documentado)"
if [ -z "${NAT_ID:-}" ]; then
  save_state EIP_ALLOC "$(aws ec2 allocate-address --domain vpc --tag-specifications "$(tags elastic-ip cleanmarket-nat-eip)" --query AllocationId --output text)"
  save_state NAT_ID "$(aws ec2 create-nat-gateway --subnet-id "$PUB_A" --allocation-id "$EIP_ALLOC" --tag-specifications "$(tags natgateway cleanmarket-nat-a)" --query NatGateway.NatGatewayId --output text)"
fi
aws ec2 wait nat-gateway-available --nat-gateway-ids "$NAT_ID"; ok "$NAT_ID disponible"

log "Tablas de rutas"
if [ -z "${RT_PUB:-}" ]; then
  save_state RT_PUB "$(aws ec2 create-route-table --vpc-id "$VPC_ID" --tag-specifications "$(tags route-table cleanmarket-rt-public)" --query RouteTable.RouteTableId --output text)"
  aws ec2 create-route --route-table-id "$RT_PUB" --destination-cidr-block 0.0.0.0/0 --gateway-id "$IGW_ID" >/dev/null
  for s in "$PUB_A" "$PUB_B"; do aws ec2 associate-route-table --route-table-id "$RT_PUB" --subnet-id "$s" >/dev/null; done
fi
if [ -z "${RT_APP:-}" ]; then
  save_state RT_APP "$(aws ec2 create-route-table --vpc-id "$VPC_ID" --tag-specifications "$(tags route-table cleanmarket-rt-app)" --query RouteTable.RouteTableId --output text)"
  aws ec2 create-route --route-table-id "$RT_APP" --destination-cidr-block 0.0.0.0/0 --nat-gateway-id "$NAT_ID" >/dev/null
  for s in "$APP_A" "$APP_B"; do aws ec2 associate-route-table --route-table-id "$RT_APP" --subnet-id "$s" >/dev/null; done
fi
if [ -z "${RT_DATA:-}" ]; then
  save_state RT_DATA "$(aws ec2 create-route-table --vpc-id "$VPC_ID" --tag-specifications "$(tags route-table cleanmarket-rt-data)" --query RouteTable.RouteTableId --output text)"
  for s in "$DATA_A" "$DATA_B"; do aws ec2 associate-route-table --route-table-id "$RT_DATA" --subnet-id "$s" >/dev/null; done
fi
ok "public=$RT_PUB (0.0.0.0/0 -> IGW) | app=$RT_APP (0.0.0.0/0 -> NAT) | data=$RT_DATA (solo local, sin Internet)"

log "Security Groups (uno por capa)"
mk_sg() { # VAR nombre descripcion
  [ -n "${!1:-}" ] && { ok "$2 ya existe"; return; }
  local id
  id=$(aws ec2 describe-security-groups --filters Name=group-name,Values="$2" Name=vpc-id,Values="$VPC_ID" --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null)
  if [ -z "$id" ] || [ "$id" = None ]; then
    id=$(aws ec2 create-security-group --group-name "$2" --description "$3" --vpc-id "$VPC_ID" --tag-specifications "$(tags security-group "$2")" --query GroupId --output text)
  fi
  save_state "$1" "$id"; ok "$2 $id"
}
mk_sg SG_ALB    cleanmarket-sg-alb    "Capa publica: ALB"
mk_sg SG_EKS    cleanmarket-sg-eks    "Capa APP: nodos y pods EKS"
mk_sg SG_LAMBDA cleanmarket-sg-lambda "Capa APP: Lambda Process-Order en VPC"
mk_sg SG_RDS    cleanmarket-sg-rds    "Capa DATA: RDS MySQL"

# Matriz de trafico (origen -> destino:puerto). Ver docs/MATRIZ-TRAFICO.md
allow "$SG_ALB" "IpProtocol=tcp,FromPort=80,ToPort=80,IpRanges=[{CidrIp=0.0.0.0/0,Description=API-Gateway-y-clientes-HTTP}]"
allow "$SG_EKS" "IpProtocol=-1,UserIdGroupPairs=[{GroupId=$SG_EKS,Description=trafico-interno-del-cluster}]"
allow "$SG_EKS" "IpProtocol=tcp,FromPort=3001,ToPort=3004,UserIdGroupPairs=[{GroupId=$SG_ALB,Description=ALB-a-pods}]"
allow "$SG_RDS" "IpProtocol=tcp,FromPort=3306,ToPort=3306,UserIdGroupPairs=[{GroupId=$SG_EKS,Description=pods-EKS-a-MySQL}]"
allow "$SG_RDS" "IpProtocol=tcp,FromPort=3306,ToPort=3306,UserIdGroupPairs=[{GroupId=$SG_LAMBDA,Description=Process-Order-a-MySQL}]"
ok "ALB 80 <- Internet | EKS 3001-3004 <- SG-ALB | RDS 3306 <- SG-EKS y SG-Lambda | SG-Lambda sin entrada"
log "Red lista"
