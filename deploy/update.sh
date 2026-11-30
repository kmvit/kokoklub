#!/usr/bin/env bash
set -euo pipefail

cd /opt/kokoklub
exec 9>/run/lock/kokoklub-deploy.lock
flock 9

if [[ "$(git symbolic-ref --quiet --short HEAD)" != main ]] ||
   ! git diff --quiet || ! git diff --cached --quiet; then
  echo 'Deployment requires a clean main checkout.' >&2
  exit 1
fi

git fetch --quiet origin main
main_revision=$(git rev-parse refs/remotes/origin/main)
revision=${1:-$main_revision}
if [[ ! "$revision" =~ ^[0-9a-f]{40}$ ]] ||
   ! git merge-base --is-ancestor "$revision" "$main_revision" ||
   ! git merge-base --is-ancestor HEAD "$revision"; then
  echo "Cannot fast-forward the deployed checkout to $revision from main." >&2
  exit 1
fi
git merge --ff-only "$revision"

docker run --rm \
  -v "$PWD/frontend:/app" \
  -v kokoklub_node_modules:/app/node_modules \
  -w /app node:20-alpine \
  sh -c 'npm ci && npm run build'

docker compose -f docker-compose.prod.yml up -d --build --quiet-build --wait --wait-timeout 120

install -m 644 deploy/kokoklub.nginx /etc/nginx/sites-available/kokoklub
ln -sfn /etc/nginx/sites-available/kokoklub /etc/nginx/sites-enabled/kokoklub
nginx -t
systemctl reload nginx

curl_options=(--fail --silent --show-error --max-time 10 --retry 10 --retry-delay 2
  --retry-connrefused --resolve clubcoco.ru:443:127.0.0.1)
homepage=$(curl "${curl_options[@]}" https://clubcoco.ru/)
if [[ "$homepage" != "$(<frontend/dist/index.html)" ]]; then
  echo 'Nginx did not serve the expected frontend build.' >&2
  exit 1
fi
curl "${curl_options[@]}" https://clubcoco.ru/api/events/ |
  python3 -c 'import json, sys; sys.exit(0 if isinstance(json.load(sys.stdin), list) else 1)'

state_dir=/var/lib/kokoklub-deploy
install -d -m 0755 "$state_dir"
printf '%s\n' "$revision" > "$state_dir/deployed-sha.tmp"
mv "$state_dir/deployed-sha.tmp" "$state_dir/deployed-sha"
printf 'Deployed %s\n' "$revision"
