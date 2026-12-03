# Démo portfolio sur le PMS du staging

Le site `app.clenzy.fr` et le portfolio utiliseront le même serveur et le même client Baitly. Le portfolio ouvre `https://demo.baitly.fr/demo/launch` dans le cadre plein écran déjà prévu sur sa page Baitly. Le proxy et le tunnel sont les seuls services supplémentaires envisagés.

## Organisation fictive

`seed.sql` crée une organisation `portfolio-shared-demo`, un hôte membre de cette organisation, deux logements et deux réservations. Le sujet UUID doit appartenir à l’identité de démo dédiée du fournisseur d’identité. Le script s’exécute dans une seule transaction. Une relance avec la même identité conserve le jeu de données. Le script refuse un slug ou une identité déjà pris par un autre compte.

Sur un environnement de recette isolé, le point d’entrée est `psql -X -v demo_subject=<UUID> -f demo/shared/seed.sql`. Ce script reste hors du démarrage du PMS et de ses migrations. Il n’a pas été exécuté sur le staging.

## Qualification avant publication

Le workflow de qualification utilise l’accès SSH historique de staging et interroge la capacité du VPS et le catalogue PostgreSQL en lecture seule. La résolution d’une organisation par le PMS et le rôle du compte sont deux contrôles distincts des politiques actives dans PostgreSQL.

Avant de connecter le tunnel à l’instance partagée, qualifier les points suivants.

- Vérifier l’isolation serveur pour les API et les canaux temps réel accessibles au compte de démo. Utiliser deux organisations synthétiques sur un environnement de recette pour couvrir les lectures et les écritures.
- Établir la liste des opérations locales de démonstration et bloquer côté serveur les paiements, notifications, webhooks, connexions aux canaux, actions d’agents et commandes d’équipements qui peuvent sortir de cet environnement. Vérifier également les traitements asynchrones déclenchés par une réservation.
- Consacrer une identité et une session courtes à cet espace. Valider le sujet et l’organisation avant de créer un cookie HttpOnly, Secure et partitionné. Autoriser le cadrage uniquement depuis l’origine HTTPS du portfolio.
- Relier un tunnel Cloudflare à un proxy réservé à `demo.baitly.fr`. Servir le client PMS existant en lui donnant l’API du proxy via sa configuration d’exécution. Le proxy conserve la configuration d’origine de `app.clenzy.fr`.
- Exécuter la recette du portfolio depuis un navigateur vierge, puis renseigner l’URL de lancement dans `public/baitly-demo.json` une fois la recette validée.
