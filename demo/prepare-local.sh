#!/usr/bin/env bash
# Prépare les paramètres d'une démo limitée à la machine locale.
set -euo pipefail

dist=${1:?Indiquer le répertoire dist du client Baitly compilé}
dist=$(cd -- "$dist" && pwd)
[[ -f "$dist/index.html" && -d "$dist/assets" ]] || {
    echo 'Le répertoire ne contient pas un build Vite du client Baitly.' >&2
    exit 1
}
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"
runtime=demo-runtime
install -d -m 700 "$runtime"
umask 077
envfile="$runtime/local.env"
if [[ ! -f "$envfile" ]]; then
    {
        printf '%s\n' 'DEMO_APP_HOST=localhost' 'DEMO_APP_ORIGIN=http://localhost:4390' \
          'DEMO_PORTFOLIO_ORIGIN=http://127.0.0.1:4201' 'DEMO_FORWARDED_PROTO=http' \
          'DEMO_FORWARDED_PORT=4390' 'DEMO_SERVER_IMAGE=clenzy-infra-pms-server:latest' \
          'DEMO_CLIENT_IMAGE=clenzy-infra-pms-client:latest' 'DEMO_POSTGRES_IMAGE=baitly-postgres:15-spatial' \
          'DEMO_CLOUDFLARE_TUNNEL_TOKEN=unused-in-local-mode'
        for var in DEMO_DB_PASSWORD DEMO_KEYCLOAK_ADMIN_PASSWORD DEMO_BACKEND_CLIENT_SECRET \
          DEMO_LAUNCHER_SECRET DEMO_GUEST_PASSWORD DEMO_JWT_SECRET DEMO_JASYPT_PASSWORD; do
            printf '%s=%s\n' "$var" "$(openssl rand -hex 32)"
        done
        printf 'DEMO_KAFKA_CLUSTER_ID=%s\n' "$(python3 -c 'from uuid import uuid4; from base64 import urlsafe_b64encode; print(urlsafe_b64encode(uuid4().bytes).decode().rstrip("="))')"
    } > "$envfile"
fi
set -a
source "$envfile"
set +a
if [[ ! -s "$runtime/realm.json" ]]; then
    python3 -B demo/render-realm.py
    chmod 644 "$runtime/realm.json"
fi

install -d -m 755 "$runtime/client"
cp -R "$dist/." "$runtime/client/"
python3 - <<'CONFIG'
import json
import os
from pathlib import Path

origin = os.environ["DEMO_APP_ORIGIN"]
config = {
    "VITE_API_BASE_URL": origin,
    "VITE_API_BASE_PATH": "/api",
    "VITE_KEYCLOAK_URL": origin,
    "VITE_KEYCLOAK_REALM": "baitly-demo",
    "VITE_KEYCLOAK_CLIENT_ID": "clenzy-web",
    "VITE_APP_NAME": "Baitly",
    "VITE_APP_URL": origin,
    "VITE_ENV": "portfolio-demo",
    "VITE_BAITLY_CAPTCHA_ENABLED": "false",
    "VITE_MAP_TILES_URL": "/maps/v1/baitly.pmtiles",
    "VITE_MAP_WORLD_TILES_URL": "/maps/v1/world.pmtiles",
    "VITE_MAP_TERRAIN_URL": "/maps/v1/terrain.pmtiles",
    "VITE_MAP_ASSETS_URL": "/maps/v1/assets",
}
Path("demo-runtime/client/baitly-config.js").write_text("window.__baitlyConfig = " + json.dumps(config) + ";\n")
CONFIG
chmod a+r "$runtime/client/baitly-config.js"

printf 'Configuration locale générée dans %s/%s\n' "$root" "$envfile"
