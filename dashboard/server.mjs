import http from 'node:http';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Storage } from '@google-cloud/storage';
import { GoogleAuth } from 'google-auth-library';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PUBLIC_DIR = path.join(__dirname, 'public');

const PORT = Number(process.env.PORT || 8080);
const PROJECT_ID = process.env.PROJECT_ID || 'home-serv-513015';
const REGION = process.env.REGION || 'us-central1';
const JOB_NAME = process.env.JOB_NAME || 'openfilm-render';
const BUCKET_NAME = process.env.BUCKET_NAME || 'ai-models';

const storage = new Storage({ projectId: PROJECT_ID });
const auth = new GoogleAuth({
  scopes: ['https://www.googleapis.com/auth/cloud-platform'],
});

function sendJson(res, status, data) {
  const body = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': Buffer.byteLength(body),
  });
  res.end(body);
}

async function readJsonBody(req, maxBytes = 1024 * 1024) {
  const chunks = [];
  let total = 0;
  for await (const chunk of req) {
    total += chunk.length;
    if (total > maxBytes) throw new Error('Request body too large');
    chunks.push(chunk);
  }
  const raw = Buffer.concat(chunks).toString('utf8');
  return raw ? JSON.parse(raw) : {};
}

async function callCloudRunApi(apiPath, method = 'GET', body = null) {
  const client = await auth.getClient();
  const { token } = await client.getAccessToken();
  const url = `https://run.googleapis.com/v2/${apiPath}`;
  const resp = await fetch(url, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await resp.text();
  let parsed = null;
  try {
    parsed = text ? JSON.parse(text) : {};
  } catch {
    parsed = { raw: text };
  }
  if (!resp.ok) {
    const msg = parsed?.error?.message || text || `Cloud Run API error (${resp.status})`;
    const err = new Error(msg);
    err.status = resp.status;
    throw err;
  }
  return parsed;
}

function getExecutionStatus(exec) {
  if (exec.reconciling) return 'RUNNING';
  const completed = (exec.conditions || []).find((c) => c.type === 'Completed');
  if (!completed) return 'PENDING';
  if (completed.state === 'CONDITION_SUCCEEDED') return 'SUCCEEDED';
  if (completed.state === 'CONDITION_FAILED') return 'FAILED';
  return completed.state || 'RUNNING';
}

async function handleApi(req, res, url) {
  if (req.method === 'GET' && url.pathname === '/api/config') {
    return sendJson(res, 200, {
      projectId: PROJECT_ID,
      region: REGION,
      jobName: JOB_NAME,
      bucketName: BUCKET_NAME,
    });
  }

  if (req.method === 'GET' && url.pathname === '/api/files') {
    const bucket = storage.bucket(BUCKET_NAME);
    const [files] = await bucket.getFiles({ maxResults: 500 });
    const projects = new Set();
    const videos = [];
    const items = [];

    for (const f of files) {
      const name = f.name;
      const parts = name.split('/').filter(Boolean);
      if (parts.length > 1) projects.add(parts[0]);
      const meta = {
        name,
        size: Number(f.metadata?.size || 0),
        updated: f.metadata?.updated || null,
        contentType: f.metadata?.contentType || '',
      };
      items.push(meta);
      if (/\.(mp4|mov|webm)$/i.test(name)) videos.push(meta);
    }

    videos.sort((a, b) => String(b.updated || '').localeCompare(String(a.updated || '')));
    return sendJson(res, 200, {
      projects: Array.from(projects).sort(),
      videos,
      totalFiles: items.length,
    });
  }

  if (req.method === 'GET' && url.pathname === '/api/files/stream') {
    const objectName = url.searchParams.get('name');
    if (!objectName) return sendJson(res, 400, { error: 'Missing ?name=' });

    const file = storage.bucket(BUCKET_NAME).file(objectName);
    const [exists] = await file.exists();
    if (!exists) return sendJson(res, 404, { error: 'File not found' });

    const [metadata] = await file.getMetadata();
    const totalSize = Number(metadata.size || 0);
    const contentType = metadata.contentType || (objectName.endsWith('.mp4') ? 'video/mp4' : 'application/octet-stream');
    const range = req.headers.range;

    if (range && totalSize > 0) {
      const match = /bytes=(\d+)-(\d*)/.exec(range);
      if (match) {
        const start = Number(match[1]);
        const end = match[2] ? Math.min(Number(match[2]), totalSize - 1) : totalSize - 1;
        res.writeHead(206, {
          'Content-Range': `bytes ${start}-${end}/${totalSize}`,
          'Accept-Ranges': 'bytes',
          'Content-Length': end - start + 1,
          'Content-Type': contentType,
        });
        file.createReadStream({ start, end }).pipe(res);
        return;
      }
    }

    const headers = {
      'Content-Type': contentType,
      'Accept-Ranges': 'bytes',
    };
    if (totalSize > 0) headers['Content-Length'] = totalSize;
    if (url.searchParams.get('download') === '1') {
      headers['Content-Disposition'] = `attachment; filename="${path.basename(objectName)}"`;
    }
    res.writeHead(200, headers);
    file.createReadStream().pipe(res);
    return;
  }

  if (req.method === 'PUT' && url.pathname === '/api/files/upload') {
    const objectName = url.searchParams.get('name');
    if (!objectName || objectName.startsWith('/') || objectName.includes('..')) {
      return sendJson(res, 400, { error: 'Invalid ?name= path' });
    }
    const file = storage.bucket(BUCKET_NAME).file(objectName);
    await new Promise((resolve, reject) => {
      const ws = file.createWriteStream({
        resumable: false,
        metadata: {
          contentType: req.headers['content-type'] || 'application/octet-stream',
        },
      });
      req.pipe(ws).on('finish', resolve).on('error', reject);
    });
    return sendJson(res, 200, { ok: true, name: objectName });
  }

  if (req.method === 'GET' && url.pathname === '/api/executions') {
    const parent = `projects/${PROJECT_ID}/locations/${REGION}/jobs/${JOB_NAME}/executions?pageSize=15`;
    const data = await callCloudRunApi(parent);
    const executions = (data.executions || []).map((exec) => {
      const shortName = exec.name?.split('/').pop() || exec.name;
      const env = exec.template?.template?.containers?.[0]?.env || [];
      return {
        name: shortName,
        status: getExecutionStatus(exec),
        createTime: exec.createTime,
        startTime: exec.startTime,
        completionTime: exec.completionTime,
        logUri: exec.logUri || null,
        env: Object.fromEntries(env.map((e) => [e.name, e.value])),
      };
    });
    return sendJson(res, 200, { executions });
  }

  if (req.method === 'POST' && url.pathname === '/api/jobs/run') {
    const body = await readJsonBody(req);
    const mode = body.mode === 'doctor' ? 'doctor' : 'render';
    const env = [{ name: 'MODE', value: mode }];

    if (mode === 'render') {
      if (body.filmUrl) {
        env.push({ name: 'FILM_URL', value: String(body.filmUrl).trim() });
      } else if (body.project) {
        const cleanProject = String(body.project).replace(/^\/+|\/+$/g, '');
        env.push({ name: 'PROJECT_DIR', value: `/films/${cleanProject}` });
      } else {
        return sendJson(res, 400, { error: 'Provide either a bucket project or a Film URL.' });
      }

      if (body.outPath) env.push({ name: 'OUT_PATH', value: String(body.outPath).trim() });
      if (body.fps) env.push({ name: 'FPS', value: String(body.fps).trim() });
      if (body.fourK) env.push({ name: 'FOUR_K', value: 'true' });
      if (body.workers) env.push({ name: 'WORKERS', value: String(body.workers).trim() });
      if (body.loudness) env.push({ name: 'LOUDNESS', value: String(body.loudness).trim() });
    }

    const runPath = `projects/${PROJECT_ID}/locations/${REGION}/jobs/${JOB_NAME}:run`;
    const result = await callCloudRunApi(runPath, 'POST', {
      overrides: {
        containerOverrides: [{ env }],
      },
    });
    return sendJson(res, 200, { ok: true, operation: result });
  }

  return sendJson(res, 404, { error: 'Not found' });
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  try {
    if (url.pathname.startsWith('/api/')) {
      await handleApi(req, res, url);
      return;
    }

    if (req.method === 'GET' && (url.pathname === '/' || url.pathname === '/index.html')) {
      const html = await fs.readFile(path.join(PUBLIC_DIR, 'index.html'), 'utf8');
      res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
      res.end(html);
      return;
    }

    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not found');
  } catch (err) {
    console.error(err);
    const status = err.status && Number.isInteger(err.status) ? err.status : 500;
    sendJson(res, status, { error: err.message || 'Internal server error' });
  }
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`OpenFilm Dashboard listening on http://0.0.0.0:${PORT}`);
  console.log(`Project: ${PROJECT_ID} | Region: ${REGION} | Job: ${JOB_NAME} | Bucket: ${BUCKET_NAME}`);
});
