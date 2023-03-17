PACKAGE_NAME=malta

rm -r ./app/dist
pip3 install build
python3 -m build --wheel . -o ./app/dist

WHL_PATH=$(ls app/dist/malta-*.whl)
VERSION=$(echo $WHL_PATH | cut -d "-" -f 2)

ECR_REPO_URL=553593639791.dkr.ecr.us-west-1.amazonaws.com/$PACKAGE_NAME

aws ecr get-login-password --region us-west-1 --no-cli-auto-prompt | docker login --username AWS --password-stdin 553593639791.dkr.ecr.us-west-1.amazonaws.com

# # Build for ARM64 
# docker build --platform=linux/arm64 -t $ECR_REPO_URL:$VERSION-arm64 -t $ECR_REPO_URL:latest-arm64 .
# docker push $ECR_REPO_URL:$VERSION-arm64
# docker push $ECR_REPO_URL:latest-arm64

# # Build for AMD64
docker build --platform=linux/amd64 -t $ECR_REPO_URL:$VERSION-amd64 -t $ECR_REPO_URL:latest-amd64 .
docker push $ECR_REPO_URL:$VERSION-amd64
docker push $ECR_REPO_URL:latest-amd64

# Try Docker BuildX
# docker buildx build \
#   --push \
#   --platform linux/arm/v7,linux/arm64/v8,linux/amd64 \ 
#   --tag 553593639791.dkr.ecr.us-west-1.amazonaws.com/$PACKAGE_NAME:$VERSION .

# Delete old Malta pods to recreate with new image
MALTA_POD_NAME=$(kubectl get pods -n malta | grep malta- | cut -d " " -f 1)
kubectl delete pod -n malta $MALTA_POD_NAME