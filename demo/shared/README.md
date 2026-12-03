# Démo portfolio sur le PMS du staging

Le site `app.clenzy.fr` et le portfolio réutilisent le même serveur et le même client Baitly. Le portfolio ouvre `https://demo.baitly.fr/demo/launch` dans le cadre plein écran déjà prévu sur sa page Baitly. Les services supplémentaires se limitent à Caddy, cloudflared et un lanceur Python.

## Organisation et identité fictives

`seed.sql` crée l’organisation `portfolio-shared-demo`, un hôte membre, deux logements et deux réservations. Le script s’exécute dans une seule transaction. Une relance avec la même identité conserve le jeu de données. Le script refuse un slug ou une identité pris par un autre compte. Sur une base de recette, utiliser `psql -X -v demo_subject=<UUID> -f demo/shared/seed.sql`. Relever l’identifiant de l’organisation créée pour la configuration suivante. Le script reste hors des migrations et du démarrage du PMS.

Provisionner dans le realm `clenzy` l’utilisateur actif `portfolio-demo@example.invalid` et le client confidentiel dédié `baitly-demo-launcher`. Le lanceur utilise un mot de passe serveur dédié et la fonction Direct Access Grants de ce client. Désactiver les flux navigateur et compte de service pour ce client. Configurer les mappers et les portées de ce client pour obtenir un access token d’au plus 900 secondes avec `azp=baitly-demo-launcher`, une audience unique `baitly-portfolio-demo` et `realm_access.roles=["HOST"]`. Vérifier ces contraintes sur le seul client de démo sans modifier les portées partagées du realm. Le lanceur transmet le jeton au PMS pour vérifier l’identité et le tenant avant de poser un cookie HttpOnly, Secure et partitionné.

## Activation du serveur

Déployer la version du serveur contenant la chaîne d’accès dédiée. Configurer les variables suivantes dans le déploiement du staging.

| Variable du PMS | Valeur |
| --- | --- |
| `BAITLY_PORTFOLIO_DEMO_ENABLED` | `true` |
| `BAITLY_PORTFOLIO_DEMO_SUBJECT` | UUID de l’identité de démo |
| `BAITLY_PORTFOLIO_DEMO_ORGANIZATION_ID` | Identifiant numérique de l’organisation de démo |
| `BAITLY_PORTFOLIO_DEMO_GATEWAY_SECRET` | Secret hexadécimal aléatoire de 64 caractères, commun au PMS et au proxy de démo |

Il faut une livraison du serveur pour activer cette chaîne. Le flag par défaut est à `false`. Le proxy Caddy utilise un en-tête serveur privé et la chaîne vérifie le sujet signé, le client, l’audience, l’état de l’utilisateur et son rattachement à l’organisation. Le décodeur habituel et les WebSockets rejettent les jetons réservés à la démo. Le planning, les voyageurs et les réservations autorisées utilisent les contrôleurs existants. Une création, un déplacement ou une annulation n’alimente ni l’outbox du calendrier ni les notifications, paiements, automatismes, webhooks ou commandes de serrure du parcours de réservation. Les paramètres et autres modules restent hors du périmètre d’action de cette démo.

## Tunnel et déploiement

Créer un tunnel Cloudflare géré à distance et réservé à la démo. Ajouter l’hôte public `demo.baitly.fr` vers `http://edge:8080`, avec le Host d’origine `demo.baitly.fr` et une règle finale 404. La route publique crée le CNAME proxifié dans la zone `baitly.fr`. Pour un tunnel et une route déjà créés, le serveur a uniquement besoin du jeton de ce tunnel. Pour automatiser la création, utiliser un jeton API temporaire avec **Account / Cloudflare Tunnel / Edit** sur le compte de la zone, **Zone / DNS / Edit** sur `baitly.fr`, ainsi que les identifiants du compte et de la zone.

Créer un fichier d’environnement privé, permissions 0600, à partir de `demo.env.example`. Y renseigner le jeton de tunnel via `DEMO_CLOUDFLARE_TUNNEL_TOKEN`, les secrets de l’identité et `DEMO_GATEWAY_SECRET`, qui doit correspondre au secret du PMS. Le dossier `demo` avec `check-capacity.py` doit être présent sur le VPS.

Exécuter `bash demo/shared/deploy.sh /chemin/prive/portfolio-demo.env`. Le script mesure la marge disponible, valide la configuration du proxy et fait confirmer la session fictive par le PMS avant de démarrer le tunnel. Les services de démo n’exposent aucun port sur l’hôte. Vérifier la connexion automatique, la création et l’annulation d’un séjour fictif et le plein écran depuis un navigateur vierge sur l’origine HTTPS du portfolio. Une fois la recette réussie, renseigner l’URL de lancement dans `public/baitly-demo.json`.
