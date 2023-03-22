# See GRPC Tutorial here
# https://kubernetes-sigs.github.io/aws-load-balancer-controller/v2.4/examples/grpc_server/

# 1. Env Setup
AWS_ACCOUNT_ID=553593639791
CLUSTER_NAME=malta
REGION=us-west-1
VPC_ID=vpc-0caed7993a5fcb93b
EFS_ID=fs-06e21eaeff1812b06

PRIVATE_SUBNET_1="subnet-0f8093a0524987b9f"
PRIVATE_SUBNET_2="subnet-084bb923c5aee3994"

# Get VPC CIDR Range
CIDR_RANGE=$(aws ec2 describe-vpcs \
    --vpc-ids $VPC_ID \
    --query "Vpcs[].CidrBlock" \
    --output text \
    --region $REGION)

# Add cluster to kubeconfig
aws eks --region $REGION update-kubeconfig --name $CLUSTER_NAME

# Creating IAM OIDC Provider for cluster 
# https://docs.aws.amazon.com/eks/latest/userguide/enable-iam-roles-for-service-accounts.html
oidc_id=$(aws eks describe-cluster --name $CLUSTER_NAME --query "cluster.identity.oidc.issuer" --output text | cut -d '/' -f 5)

## Creating an OIDC Identity Provider for cluster
eksctl utils associate-iam-oidc-provider --cluster $CLUSTER_NAME --approve


# TODO: MAKE SURE TO DELETE CLOUDFORMATION IAM SERVICE ROLES FOR OLD CLUSTERS

# 2. Create Load Balancer Controller IAM Policy
# https://docs.aws.amazon.com/eks/latest/userguide/aws-load-balancer-controller.html
curl -O https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v2.4.7/docs/install/iam_policy.json
aws iam create-policy \
    --policy-name AWSLoadBalancerControllerIAMPolicy \
    --policy-document file://iam_policy.json


## Update IAM Service Account
# NOTE: FIRST DELETE IS ASYNC SO YOU NEED TO RUN THESE TWO SEPERATELY
# eksctl delete iamserviceaccount --cluster $CLUSTER_NAME --name=aws-load-balancer-controller --namespace kube-system
eksctl create iamserviceaccount \
--cluster=$CLUSTER_NAME \
--namespace=kube-system \
--name=aws-load-balancer-controller \
--attach-policy-arn=arn:aws:iam::$AWS_ACCOUNT_ID:policy/AWSLoadBalancerControllerIAMPolicy \
--override-existing-serviceaccounts \
--region $REGION \
--approve


## Uninstall Existing ALB Ingress Controller 
helm delete aws-alb-ingress-controller -n kube-system
helm delete aws-load-balancer-controller -n kube-system

## Add EKS-Charts Repo
helm repo add eks https://aws.github.io/eks-charts
helm repo update
kubectl apply -k "github.com/aws/eks-charts/stable/aws-load-balancer-controller/crds?ref=master"
helm install aws-load-balancer-controller eks/aws-load-balancer-controller \
-n kube-system \
--set clusterName=$CLUSTER_NAME \
--set serviceAccount.create=false \
--set serviceAccount.name=aws-load-balancer-controller \
--set region=$REGION \
--set vpcId=$VPC_ID

## Verify controller is installed
kubectl get deployment -n kube-system aws-load-balancer-controller
kubectl logs -n kube-system --tail -1 -l app.kubernetes.io/name=aws-load-balancer-controller



# 3. ExternalDNS Setup
# https://github.com/kubernetes-sigs/external-dns/blob/master/docs/tutorials/aws.md#static-credentials
EXTERNALDNS_NS=default
# NOTE: DELETE IS ASYNC SO YOU NEED TO RUN THESE TWO SEPERATELY
# eksctl delete iamserviceaccount --cluster $CLUSTER_NAME --name=external-dns --namespace $EXTERNALDNS_NS
eksctl create iamserviceaccount \
  --cluster $CLUSTER_NAME \
  --name external-dns \
  --namespace default \
  --attach-policy-arn arn:aws:iam::$AWS_ACCOUNT_ID:policy/AllowExternalDNSUpdates \
  --approve \
  --override-existing-serviceaccounts

kubectl apply -f kubernetes/external-dns.yaml

# 4. Add EFS Driver
# https://docs.aws.amazon.com/eks/latest/userguide/efs-csi.html
curl -O https://raw.githubusercontent.com/kubernetes-sigs/aws-efs-csi-driver/master/docs/iam-policy-example.json
aws iam create-policy \
    --policy-name AmazonEKS_EFS_CSI_Driver_Policy \
    --policy-document file://iam-policy-example.json

# NOTE: DELETE IS ASYNC SO YOU NEED TO RUN THESE TWO SEPERATELY
# eksctl delete iamserviceaccount --cluster $CLUSTER_NAME --name=efs-csi-controller-sa --namespace kube-system
eksctl create iamserviceaccount \
    --cluster $CLUSTER_NAME \
    --namespace kube-system \
    --name efs-csi-controller-sa \
    --attach-policy-arn arn:aws:iam::$AWS_ACCOUNT_ID:policy/AmazonEKS_EFS_CSI_Driver_Policy \
    --approve \
    --region $REGION \
    --override-existing-serviceaccounts

## Install EFS-CSI Driver
helm repo add aws-efs-csi-driver https://kubernetes-sigs.github.io/aws-efs-csi-driver/
helm repo update
helm install aws-efs-csi-driver aws-efs-csi-driver/aws-efs-csi-driver \
--namespace kube-system \
--set image.repository=602401143452.dkr.ecr.$REGION.amazonaws.com/eks/aws-efs-csi-driver \
--set controller.serviceAccount.create=false \
--set controller.serviceAccount.name=efs-csi-controller-sa


# Create EFS Security group
EFS_SECURITY_GROUP_ID=$(aws ec2 create-security-group \
    --group-name malta-efs-sg \
    --description "Malta EFS SG" \
    --vpc-id $VPC_ID \
    --output text)
# EFS_SECURITY_GROUP_ID=

aws ec2 authorize-security-group-ingress \
    --group-id $EFS_SECURITY_GROUP_ID \
    --protocol tcp \
    --port 2049 \
    --cidr $CIDR_RANGE

aws efs create-mount-target \
    --file-system-id $EFS_ID \
    --subnet-id $PRIVATE_SUBNET_1 \
    --security-groups $EFS_SECURITY_GROUP_ID

aws efs create-mount-target \
    --file-system-id $EFS_ID \
    --subnet-id $PRIVATE_SUBNET_2 \
    --security-groups $EFS_SECURITY_GROUP_ID

kubectl get pod -n kube-system -l "app.kubernetes.io/name=aws-efs-csi-driver,app.kubernetes.io/instance=aws-efs-csi-driver"

## Create EFS
curl -O https://raw.githubusercontent.com/kubernetes-sigs/aws-efs-csi-driver/master/examples/kubernetes/dynamic_provisioning/specs/storageclass.yaml
