AWS_ACCOUNT_ID=553593639791
CLUSTER_NAME=malta
REGION=us-west-1
VPC_ID=vpc-083364657921f2127
EFS_ID=fs-06e21eaeff1812b06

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


# Create Load Balancer Controller IAM Policy
# https://docs.aws.amazon.com/eks/latest/userguide/aws-load-balancer-controller.html
curl -O https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v2.4.7/docs/install/iam_policy.json
aws iam create-policy \
    --policy-name AWSLoadBalancerControllerIAMPolicy \
    --policy-document file://iam_policy.json

## Create IAM Service Account
eksctl delete iamserviceaccount --cluster $CLUSTER_NAME --name=aws-load-balancer-controller
eksctl create iamserviceaccount \
  --cluster=$CLUSTER_NAME \
  --namespace=kube-system \
  --name=aws-load-balancer-controller \
  --role-name AmazonEKSLoadBalancerControllerRole \
  --attach-policy-arn=arn:aws:iam::$AWS_ACCOUNT_ID:policy/AWSLoadBalancerControllerIAMPolicy \
  --approve \
  --override-existing-serviceaccounts


## Uninstall Existing ALB Ingress Controller 
helm delete aws-alb-ingress-controller -n kube-system
helm delete aws-load-balancer-controller -n kube-system

## Add EKS-Charts Repo
helm repo add eks https://aws.github.io/eks-charts
helm repo update
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set clusterName=$CLUSTER_NAME \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set region=$REGION \
  --set vpcId=$VPC_ID

## Verify controller is installed
kubectl get deployment -n kube-system aws-load-balancer-controller


# Add EFS Driver
# https://docs.aws.amazon.com/eks/latest/userguide/efs-csi.html
curl -O https://raw.githubusercontent.com/kubernetes-sigs/aws-efs-csi-driver/master/docs/iam-policy-example.json
aws iam create-policy \
    --policy-name AmazonEKS_EFS_CSI_Driver_Policy \
    --policy-document file://iam-policy-example.json

eksctl delete iamserviceaccount --cluster $CLUSTER_NAME --name=efs-csi-controller-sa
eksctl create iamserviceaccount \
    --cluster $CLUSTER_NAME \
    --namespace kube-system \
    --name efs-csi-controller-sa \
    --attach-policy-arn arn:aws:iam::$AWS_ACCOUNT_ID:policy/AmazonEKS_EFS_CSI_Driver_Policy \
    --approve \
    --region $REGION \
    --override-existing-serviceaccounts

# Install EFS-CSI Driver
helm repo add aws-efs-csi-driver https://kubernetes-sigs.github.io/aws-efs-csi-driver/
helm repo update
helm upgrade -i aws-efs-csi-driver aws-efs-csi-driver/aws-efs-csi-driver \
    --namespace kube-system \
    --set image.repository=602401143452.dkr.ecr.$REGION.amazonaws.com/eks/aws-efs-csi-driver \
    --set controller.serviceAccount.create=false \
    --set controller.serviceAccount.name=efs-csi-controller-sa

kubectl get pod -n kube-system -l "app.kubernetes.io/name=aws-efs-csi-driver,app.kubernetes.io/instance=aws-efs-csi-driver"

# Create EFS
curl -O https://raw.githubusercontent.com/kubernetes-sigs/aws-efs-csi-driver/master/examples/kubernetes/dynamic_provisioning/specs/storageclass.yaml
