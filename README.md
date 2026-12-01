# OpenFilm on GCP Cloud Run Jobs (NVIDIA RTX PRO 6000)

This setup packages [`openfilm`](https://github.com/openfilm/openfilm) into a GPU-enabled Docker container and deploys it as a **Google Cloud Run Job** backed by an **NVIDIA RTX PRO 6000** (`nvidia-rtx-pro-6000`).

## How OpenFilm Uses the RTX PRO 6000

- **WebGL / 2D Canvas Rendering (`openfilm/packages/openfilm/src/browser.mjs`):** On Linux, OpenFilm launches Playwright's `chromium-headless-shell` with `--use-angle=vulkan` and `--ignore-gpu-blocklist`, using the RTX PRO 6000 instead of CPU SwiftShader.
- **Hardware Video Encoding & Decoding (`openfilm/packages/openfilm/src/encoders.mjs`):** On Linux, OpenFilm's FFmpeg pipeline automatically probes and uses `h264_nvenc`, `hevc_nvenc`, and `-hwaccel cuda`.
- **Container Runtime:** `Dockerfile` sets `NVIDIA_DRIVER_CAPABILITIES=all` so Cloud Run mounts both `graphics` (Vulkan ICD) and `video` (NVENC/NVDEC) driver libraries.

## Prerequisites

1. **Authenticate `gcloud`:**
   ```bash
   gcloud auth login
   gcloud config set project home-serv-513015
   ```
2. **GCS Bucket (recommended):** Create or pick a Cloud Storage bucket to hold your `openfilm` project folders (`film.html`, `assets/`, etc.) and rendered `.mp4` outputs.

## Deploy

Run `deploy.sh` (optionally passing your GCS bucket name):

```bash
BUCKET_NAME=your-openfilm-bucket ./deploy.sh
```

By default, `deploy.sh` targets:
- **Region:** `us-central1` (supports `nvidia-rtx-pro-6000`)
- **Resources:** `1` × `nvidia-rtx-pro-6000` (96 GB VRAM), `20` vCPUs, `80Gi` memory (minimum required for full RTX PRO 6000)
- **Zonal redundancy:** `--no-gpu-zonal-redundancy`
- **Timeout:** `3600s` (60 min max for GPU Cloud Run Jobs)

## Run & Verify

1. **Verify GPU, Vulkan, and NVENC (`openfilm doctor`):**
   ```bash
   gcloud run jobs execute openfilm-render \
     --region=us-central1 \
     --update-env-vars=MODE=doctor \
     --wait
   ```

2. **Render a project from GCS (`/films/<project>`):**
   ```bash
   gcloud run jobs execute openfilm-render \
     --region=us-central1 \
     --update-env-vars=MODE=render,PROJECT_DIR=/films/my-video \
     --wait
   ```

3. **Optional render env vars:**
   - `OUT_PATH`: Output file path (defaults to `<project>/<folder>.mp4`)
   - `FPS`: Frame rate override
   - `FOUR_K=true`: Render at 4K (`--4k`)
   - `WORKERS`: Number of parallel browser workers (`--workers`)
   - `LOUDNESS`: Target loudness in LUFS (`--loudness`)
   - `FILM_URL`: Clone & open a film from a GitHub/GitLab URL instead of `PROJECT_DIR`
