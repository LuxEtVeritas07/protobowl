#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v npm >/dev/null 2>&1; then
  echo "Node.js 22.5+ and npm are required. Install Node.js 24, then rerun ./deploy.sh." >&2
  exit 1
fi

npm install
echo "Starting Protobowl on http://localhost:${PORT:-5566}/"
exec npm start "$@"
