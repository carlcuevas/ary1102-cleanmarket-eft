#!/usr/bin/env bash
# Paso 3: cluster EKS (subredes APP) + Managed Node Group en las 2 subredes APP con EBS cifrado. Usa LabRole.
source "$(dirname "$0")/lib.sh"
need_state APP_A APP_B SG_EKS LAB_ROLE_ARN EKS_VERSION

log "Cluster $CLUSTER_NAME (Kubernetes $EKS_VERSION, endpoint publico+privado)"
if ! aws eks describe-cluster --name "$CLUSTER_NAME" >/dev/null 2>&1; then
  aws eks create-cluster --name "$CLUSTER_NAME" --kubernetes-version "$EKS_VERSION" --role-arn "${CLUSTER_ROLE_ARN:-$LAB_ROLE_ARN}" \
    --resources-vpc-config "subnetIds=$APP_A,$APP_B,securityGroupIds=$SG_EKS,endpointPublicAccess=true,endpointPrivateAccess=true" \
    --access-config authenticationMode=API_AND_CONFIG_MAP,bootstrapClusterCreatorAdminPermissions=true \
    --tags Project="$PROJECT" >/dev/null
fi
log "Esperando cluster ACTIVE (~10-12 min)"
aws eks wait cluster-active --name "$CLUSTER_NAME"
aws eks update-kubeconfig --name "$CLUSTER_NAME" --region "$REGION" >/dev/null
save_state CLUSTER_SG "$(aws eks describe-cluster --name "$CLUSTER_NAME" --query cluster.resourcesVpcConfig.clusterSecurityGroupId --output text)"
ok "Cluster activo, kubeconfig listo, SG del cluster $CLUSTER_SG"

log "Launch template (EBS gp3 cifrado, IMDSv2, SG-EKS + SG del cluster)"
if ! aws ec2 describe-launch-templates --launch-template-names cleanmarket-ng-lt >/dev/null 2>&1; then
  LT_DATA=$(jq -nc --arg a "$SG_EKS" --arg b "$CLUSTER_SG" '{
    BlockDeviceMappings:[{DeviceName:"/dev/xvda",Ebs:{VolumeSize:20,VolumeType:"gp3",Encrypted:true,DeleteOnTermination:true}}],
    MetadataOptions:{HttpEndpoint:"enabled",HttpTokens:"required",HttpPutResponseHopLimit:2},
    SecurityGroupIds:[$a,$b],
    TagSpecifications:[{ResourceType:"instance",Tags:[{Key:"Name",Value:"cleanmarket-node"},{Key:"Project",Value:"cleanmarket"}]}]}')
  aws ec2 create-launch-template --launch-template-name cleanmarket-ng-lt --launch-template-data "$LT_DATA" >/dev/null
fi
ok "cleanmarket-ng-lt"

log "Node group $NODEGROUP ($NODE_TYPE, min $NODE_MIN / max $NODE_MAX, subredes APP en 2 AZ)"
if ! aws eks describe-nodegroup --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP" >/dev/null 2>&1; then
  aws eks create-nodegroup --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP" \
    --scaling-config "minSize=$NODE_MIN,maxSize=$NODE_MAX,desiredSize=$NODE_DESIRED" \
    --subnets "$APP_A" "$APP_B" --node-role "$LAB_ROLE_ARN" \
    --ami-type "$NODE_AMI" --instance-types "$NODE_TYPE" --capacity-type ON_DEMAND \
    --launch-template name=cleanmarket-ng-lt,version=1 \
    --tags "k8s.io/cluster-autoscaler/enabled=true,k8s.io/cluster-autoscaler/${CLUSTER_NAME}=owned,Project=${PROJECT}" >/dev/null
fi
log "Esperando nodos (~5 min)"
aws eks wait nodegroup-active --cluster-name "$CLUSTER_NAME" --nodegroup-name "$NODEGROUP"
kubectl get nodes -L topology.kubernetes.io/zone,node.kubernetes.io/instance-type
