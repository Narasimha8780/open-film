#!/usr/bin/env bash
set -euo pipefail

PROJECT_ID="${PROJECT_ID:-home-serv-513015}"
REGION="${REGION:-us-central1}"
REPO_NAME="${REPO_NAME:-narasimha8780}"
SERVICE_NAME="${SERVICE_NAME:-openfilm-dashboard}"
JOB_NAME="${JOB_NAME:-openfilm-render}"
BUCKET_NAME="${BUCKET_NAME:-ai-models}"
ALLOW_UNAUTHENTICATED="${ALLOW_UNAUTHENTICATED:-false}"

IMAGE="${REGION}-docker.pkg.dev/${PROJECT_ID}/${REPO_NAME}/${SERVICE_NAME}:latest"

echo "Project: $PROJECT_ID | Region: $REGION | Service: $SERVICE_NAME | Job: $JOB_NAME | Bucket: $BUCKET_NAME"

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
    --description="OpenFilm images"
fi

# 3. Build dashboard image via Cloud Build
gcloud builds submit \
  --tag="$IMAGE" \
  --project="$PROJECT_ID" \
  ./dashboard

# 4. Deploy Cloud Run Service
AUTH_FLAG="--no-allow-unauthenticated"
if [ "$ALLOW_UNAUTHENTICATED" = "true" ]; then
  AUTH_FLAG="--allow-unauthenticated"
fi

gcloud run deploy "$SERVICE_NAME" \
  --image="$IMAGE" \
  --region="$REGION" \
  --project="$PROJECT_ID" \
  --platform=managed \
  --cpu=1 \
  --memory=512Mi \
  --min-instances=0 \
  --max-instances=2 \
  "$AUTH_FLAG" \
  --set-env-vars="PROJECT_ID=${PROJECT_ID},REGION=${REGION},JOB_NAME=${JOB_NAME},BUCKET_NAME=${BUCKET_NAME}"

echo ""
echo "=== Deployed Cloud Run Service: $SERVICE_NAME ==="
if [ "$ALLOW_UNAUTHENTICATED" = "true" ]; then
  URL="$(gcloud run services describe "$SERVICE_NAME" --region="$REGION" --project="$PROJECT_ID" --format='value(status.url)')"
  echo "Dashboard URL: $URL"
else
  echo "Open securely from your machine via Cloud Run proxy:"
  echo "  gcloud run services proxy $SERVICE_NAME --region=$REGION --project=$PROJECT_ID --port=8080"
  echo "Then visit: http://localhost:8080"
fi
