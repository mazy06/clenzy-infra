#!/usr/bin/env bash
# Déploiement de la cible indépendante baitly-portfolio-demo.
set -euo pipefail

[[ $# -ge 2 && $# -le 3 && "${3:-}" =~ ^(--check-only)?$ ]] || {
  echo 'Paramètres attendus : hôte de la démo, origine du portfolio et éventuellement --check-only.' >&2
  exit 2
}
[[ -f .env && ! -L .env ]] || { echo 'Configurer le fichier .env dédié à la démo.' >&2; exit 1; }
set -a
source ./.env
set +a

if [[ ${DEMO_TARGET:-} != 'portfolio-demo' || ${DEMO_APP_HOST:-} != 'demo.baitly.fr' ||
      ${DEMO_APP_HOST:-} != "$1" || ${DEMO_PORTFOLIO_ORIGIN:-} != "$2" ]]; then
  echo 'La configuration du VPS ne correspond pas à la cible de démo demandée.' >&2
  exit 1
fi
[[ "$DEMO_PORTFOLIO_ORIGIN" =~ ^https://[a-z0-9][a-z0-9.-]+\.[a-z]+(:[0-9]+)?$ ]] || exit 2

# La cible dédiée consomme les mêmes images Baitly, identifiées par digest.
for pair in "ghcr.io/mazy06/clenzy-client|${DEMO_CLIENT_IMAGE:-}" "ghcr.io/mazy06/clenzy-server|${DEMO_SERVER_IMAGE:-}"; do
  repository=${pair%%|*}
  image=${pair#*|}
  if [[ "$image" != "$repository"@sha256:* || ! ${image##*@sha256:} =~ ^[0-9a-f]{64}$ ]]; then
    echo "Renseigner le digest déployé de $repository." >&2
    exit 1
  fi
done
export DEMO_APP_ORIGIN="https://$DEMO_APP_HOST"

compose=(docker compose --project-name baitly-portfolio-demo --env-file .env -f demo/compose.yml)
check_capacity() {
  "${compose[@]}" config --format json | python3 demo/check-capacity.py
}
check_capacity
if [[ "${3:-}" == --check-only ]]; then
  exit 0
fi
chmod 600 .env
docker image inspect baitly-demo-postgres:15 >/dev/null
install -d -m 700 demo-runtime
if [[ ! -s demo-runtime/realm.json ]]; then
  (umask 077; python3 demo/render-realm.py)
  # Keycloak tourne avec un UID différent sur le VPS. Le répertoire hôte reste privé.
  chmod 644 demo-runtime/realm.json
fi

docker pull "$DEMO_CLIENT_IMAGE"
docker pull "$DEMO_SERVER_IMAGE"
"${compose[@]}" pull edge tunnel redis kafka keycloak gotenberg launcher
check_capacity
"${compose[@]}" up -d --no-build --pull never --wait --wait-timeout 600
"${compose[@]}" ps
