#!/bin/bash
# Updates popallin.one on the server: `web/deploy.sh [ssh-host]`. Deploys what is on GitHub, never local edits.
# Deliberately not run from CI: a push to main must not be able to reach the machine that holds the signing key.
set -euo pipefail
host=${1:-nas}
ssh "$host" bash -s <<'REMOTE'
set -euo pipefail
export ROOT=$HOME/popallinone
cd "$ROOT/src"
git fetch --quiet origin main
git reset --quiet --hard origin/main
echo "Deploying $(git log -1 --format='%h %s')"
docker tag popallinone-web popallinone-web:previous 2>/dev/null || true
docker compose -f web/compose.yml up -d --build --remove-orphans --wait --quiet-pull 2>&1 | tail -4
docker compose -f web/compose.yml exec -T web sh -c 'node publish.js plugins/*.paio'
REMOTE
curl -fsS --max-time 20 -o /dev/null -w 'https://popallin.one/ %{http_code} in %{time_total}s\n' https://popallin.one/
