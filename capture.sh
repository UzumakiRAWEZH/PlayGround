#!/usr/bin/env bash
set -Eeuo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$PROJECT_DIR"
: "${CAPTURE_URL:?Set CAPTURE_URL to the exact preview URL.}"
: "${CAPTURE_DIR:?Set CAPTURE_DIR to the evidence output directory.}"
RUNTIME_DIR="${RUNTIME_DIR:-/home/runner/work/_temp/omgithub-runtime}"
export CAPTURE_URL CAPTURE_DIR RUNTIME_DIR CAPTURE_STRICT=1

run_timed() {
  /usr/bin/time -p "$@"
}

run_timed node - "$CAPTURE_URL" "$RUNTIME_DIR/scripts/default-capture.mjs" <<'NODE'
const { URL } = require('node:url')
const fs = require('node:fs')
const [value, captureScript] = process.argv.slice(2)
let url
try { url = new URL(value) } catch { console.error(`Invalid CAPTURE_URL: ${value}`); process.exit(1) }
if (!['http:', 'https:'].includes(url.protocol)) { console.error('CAPTURE_URL must use http or https.'); process.exit(1) }
if (!fs.existsSync(captureScript)) { console.error(`Capture runtime is unavailable: ${captureScript}`); process.exit(1) }
NODE
run_timed mkdir -p "$CAPTURE_DIR"

set +e
run_timed node "$RUNTIME_DIR/scripts/default-capture.mjs"
status=$?
set -e
if (( status != 0 )); then
  exit "$status"
fi

run_timed node - "$CAPTURE_DIR" <<'NODE'
const fs = require('node:fs')
const path = require('node:path')
const dir = process.argv[2]
for (const name of ['final-desktop.png', 'final-mobile.png']) {
  const file = path.join(dir, name)
  if (!fs.existsSync(file)) { console.error(`Capture did not produce ${file}`); process.exit(1) }
  const data = fs.readFileSync(file)
  const signature = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10])
  if (data.length < 1024 || !data.subarray(0, 8).equals(signature)) {
    console.error(`Capture is empty or not a valid PNG: ${file}`)
    process.exit(1)
  }
  console.log(`${file}: ${data.length} bytes`)
}
NODE
