#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$PROJECT_DIR"
PORT="${PORT:-3000}"
OPENCODE_WEB_DIR="${OPENCODE_WEB_DIR:-/home/runner/work/_temp/omgithub-web}"
export PORT

run_timed() {
  /usr/bin/time -p "$@"
}

if [[ ! "$PORT" =~ ^[0-9]+$ ]] || (( PORT == 0 || PORT >= 65536 )); then
  echo "Invalid PORT: $PORT" >&2
  exit 1
fi
run_timed mkdir -p "$OPENCODE_WEB_DIR"

if [[ -f package.json ]]; then
  if [[ -f package-lock.json || -f npm-shrinkwrap.json ]]; then
    run_timed npm ci --no-audit --no-fund
  elif [[ -f pnpm-lock.yaml ]]; then
    run_timed corepack pnpm install --frozen-lockfile
  elif [[ -f yarn.lock ]]; then
    run_timed corepack yarn install --immutable
  else
    run_timed npm install --no-audit --no-fund
  fi

  if run_timed node -e 'const p=require(process.argv[1]); process.exit(p.scripts?.build ? 0 : 1)' "$PROJECT_DIR/package.json"; then
    run_timed npm run build
  fi
fi

STATIC_DIR="${STATIC_DIR:-}"
if [[ -z "$STATIC_DIR" ]]; then
  for candidate in dist build out; do
    if [[ -f "$PROJECT_DIR/$candidate/index.html" ]]; then
      STATIC_DIR="$PROJECT_DIR/$candidate"
      break
    fi
  done
fi
if [[ -z "$STATIC_DIR" && -f "$PROJECT_DIR/index.html" ]]; then
  STATIC_DIR="$PROJECT_DIR"
fi
[[ -n "$STATIC_DIR" ]] || {
  cat >&2 <<'EOF'
No built static site was found. Provide package.json with a build script that creates dist/index.html,
or place a static index.html in the project directory.
EOF
  exit 1
}
[[ "$STATIC_DIR" = /* ]] || STATIC_DIR="$PROJECT_DIR/$STATIC_DIR"
STATIC_DIR="$(cd -- "$STATIC_DIR" 2>/dev/null && pwd -P)" || { echo "Static directory does not exist: $STATIC_DIR" >&2; exit 1; }
case "$STATIC_DIR/" in
  "$PROJECT_DIR/"*) ;;
  *) echo "Built static directory must be inside $PROJECT_DIR: $STATIC_DIR" >&2; exit 1 ;;
esac
[[ -f "$STATIC_DIR/index.html" ]] || { echo "Missing $STATIC_DIR/index.html" >&2; exit 1; }

run_timed node - "$OPENCODE_WEB_DIR/deployment-output.json" "$PROJECT_DIR" "$STATIC_DIR" <<'NODE'
const fs = require('node:fs')
const path = require('node:path')
const [file, project, directory] = process.argv.slice(2)
fs.writeFileSync(file, JSON.stringify({ project: path.resolve(project), directory: path.resolve(directory) }, null, 2) + '\n')
NODE

echo "Serving $STATIC_DIR on 0.0.0.0:$PORT"
run_timed node - "$STATIC_DIR" "$PORT" <<'NODE'
const fs = require('node:fs')
const path = require('node:path')
const http = require('node:http')
const root = fs.realpathSync(process.argv[2])
const port = Number(process.argv[3])
const mime = {
  '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8', '.svg': 'image/svg+xml',
  '.png': 'image/png', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg',
  '.webp': 'image/webp', '.ico': 'image/x-icon', '.woff': 'font/woff',
  '.woff2': 'font/woff2', '.glb': 'model/gltf-binary', '.wasm': 'application/wasm'
}
const server = http.createServer((req, res) => {
  let pathname
  try { pathname = decodeURIComponent(new URL(req.url, 'http://localhost').pathname) }
  catch { res.writeHead(400).end('Bad request'); return }
  let file = path.resolve(root, `.${pathname}`)
  if (file !== root && !file.startsWith(root + path.sep)) { res.writeHead(403).end('Forbidden'); return }
  try {
    if (fs.statSync(file).isDirectory()) file = path.join(file, 'index.html')
    if (!fs.statSync(file).isFile()) throw new Error('not a file')
  } catch {
    // Support client-side routes, but never mask missing asset requests.
    if (path.extname(pathname)) { res.writeHead(404).end('Not found'); return }
    file = path.join(root, 'index.html')
  }
  res.setHeader('Content-Type', mime[path.extname(file).toLowerCase()] || 'application/octet-stream')
  res.setHeader('Cache-Control', 'no-cache')
  fs.createReadStream(file).on('error', () => { if (!res.headersSent) res.writeHead(500); res.end('Read error') }).pipe(res)
})
server.listen(port, '0.0.0.0', () => console.log(`Static server listening on ${port}`))
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => server.close(() => process.exit(0)))
NODE
