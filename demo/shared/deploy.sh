#!/usr/bin/env bash
# Déploie l'entrée de démo sur le VPS, sans opérer le projet Compose du PMS.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
dotenv=${1:?Indiquer le fichier environnement privé de la démo}
# Empêcher Compose de prendre par défaut le fichier environnement du staging.
test -f "$dotenv"
dc=(docker compose --env-file "$dotenv" -f "$root/compose.yml")

"${dc[@]}" config --format json | python3 -B "$root/../check-capacity.py"
"${dc[@]}" run --rm --no-deps edge caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
"${dc[@]}" up -d edge launcher
# Un échec interdit toute mise en ligne. L'authentification est validée par le PMS en cours.
"${dc[@]}" exec -T launcher python -B -c '
import sys
sys.path.insert(0, "/app")
from launcher import session_cookie
try:
    session_cookie()
except Exception:
    sys.exit("Le PMS ne confirme pas la session de démonstration isolée.")
print("Session du PMS vérifiée.")
'
"${dc[@]}" up -d --no-deps tunnel
