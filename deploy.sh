#!/usr/bin/env bash
set -euo pipefail

PROJECT_ID="${PROJECT_ID:-home-serv-513015}"
REGION="${REGION:-us-central1}"
REPO_NAME="${REPO_NAME:-narasimha8780}"
IMAGE_NAME="${IMAGE_NAME:-openfilm-gpu}"
JOB_NAME="${JOB_NAME:-openfilm-render}"
BUCKET_NAME="${BUCKET_NAME:-ai-models}"

IMAGE="${REGION}-docker.pkg.dev/${PROJECT_ID}/${REPO_NAME}/${IMAGE_NAME}:latest"

echo "Project: $PROJECT_ID | Region: $REGION | Image: $IMAGE | Job: $JOB_NAME"

# 1. Enable required APIs
gcloud services enable \
  run.googleapis.com \
  artifactregistry.googleapis.com \
  cloudbuild.googleapis.com \
  --project "$PROJECT_ID"

# 2. Ensure Artifact Registry repo exists
if ! gcloud artifacts repositories describe "$REPO_NAME" --location "$REGION" --project "$PROJECT_ID" >/dev/null 2>&1; then
  gcloud artifacts repositories create "$REPO_NAME" \
    --repository-format=docker \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    --description="OpenFilm GPU rendering images"
fi

# 3. Build image on Cloud Build (linux/amd64)
gcloud builds submit \
  --config=cloudbuild.yaml \
  --substitutions="_IMAGE=${IMAGE}" \
  --project="$PROJECT_ID" \
  .

# 4. Create or update the Cloud Run Job with NVIDIA RTX PRO 6000 GPU
# Full RTX PRO 6000 (96 GB VRAM) requires at least 20 vCPUs and 80 GiB memory.
VOLUME_FLAGS=()
if [ -n "$BUCKET_NAME" ]; then
  VOLUME_FLAGS+=(--add-volume="name=films,type=cloud-storage,bucket=${BUCKET_NAME}")
  VOLUME_FLAGS+=(--add-volume-mount="volume=films,mount-path=/films")
fi

if gcloud beta run jobs describe "$JOB_NAME" --region="$REGION" --project="$PROJECT_ID" >/dev/null 2>&1; then
  ACTION="update"
else
  ACTION="create"
fi

gcloud beta run jobs "$ACTION" "$JOB_NAME" \
  --image="$IMAGE" \
  --region="$REGION" \
  --project="$PROJECT_ID" \
  --cpu=20 \
  --memory=80Gi \
  --gpu=1 \
  --gpu-type=nvidia-rtx-pro-6000 \
  --no-gpu-zonal-redundancy \
  --task-timeout=3600s \
  --max-retries=0 \
  --set-env-vars="MODE=doctor" \
  "${VOLUME_FLAGS[@]}"

echo ""
echo "=== Deployed Cloud Run Job: $JOB_NAME ==="
echo "Verify GPU + Vulkan + NVENC:"
echo "  gcloud beta run jobs execute $JOB_NAME --region=$REGION --project=$PROJECT_ID --update-env-vars=MODE=doctor --wait"
if [ -n "$BUCKET_NAME" ]; then
  echo "Render a project from gs://${BUCKET_NAME}/my-project:"
  echo "  gcloud beta run jobs execute $JOB_NAME --region=$REGION --project=$PROJECT_ID --update-env-vars=MODE=render,PROJECT_DIR=/films/my-project --wait"
fi
