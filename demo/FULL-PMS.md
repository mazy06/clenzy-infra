# Démonstration du PMS Baitly dans le portfolio

Cette cible embarque le client et le serveur Baitly complets avec le rôle habituel d’un hôte. Elle utilise des images Baitly, PostgreSQL, Keycloak, Redis, Kafka et Gotenberg dédiés. Elle ne se connecte à aucun réseau Docker de `app.clenzy.fr`. Les services métier n’ont pas de route réseau sortante. La passerelle relaie les lectures de `/maps/` vers le stockage cartographique public de Baitly. Le connecteur Cloudflare utilise également le réseau sortant en mode public.

L’environnement contient douze logements avec descriptions et photos, trente-six séjours, les jours bloqués correspondants, treize interventions, douze demandes de prestation visibles dans le planning hôte, des tarifs saisonniers, des avis voyageurs, une équipe, une facture brouillon, un modèle d’e-mail et une règle d’automatisation désactivée. Le compte de démonstration et les douze fiches voyageurs sont créés via l’API native afin de conserver le chiffrement habituel. Les scripts SQL exigent le marqueur de la base isolée. Les dates initiales s’appuient sur le jour du peuplement. Les volumes métier sont temporaires. Cette démo partage les données fictives entre visiteurs de sa propre instance.

Le peuplement ajoute des séjours d’hiver du 15 novembre au 7 janvier inclus. Il vise entre dix et douze logements réservés sur douze par nuit, en fonction du jour de la semaine et des fêtes. Il conserve les séjours existants et respecte les indisponibilités du calendrier. Les séjours fictifs se répartissent entre Direct, Airbnb, Booking.com, Agoda, Expedia et Vrbo. Les séjours attribués aux plateformes affichent le mode d’encaissement correspondant à leur canal.

Chaque logement a une couverture et une seconde photographie réelle, avec des visuels différents d’une fiche à l’autre. Les photos illustrent les annonces fictives. Les sources et la licence figurent dans [les crédits des médias](media/CREDITS.md). Les portraits de `demo/media/guests/` ont été générés avec ImageGen à partir d’une planche de douze adultes fictifs photographiés en lumière naturelle, puis exportés en WebP. Caddy sert les médias depuis la même origine que le PMS.

Les logements fictifs sont repérés par des coordonnées indicatives dans leurs communes. Les tuiles, le relief et les ressources de style sont servis depuis la même origine que le PMS. La lecture des archives PMTiles utilise des requêtes HTTP par plage.

Cinq anomalies terrain illustrées apparaissent dans la vue Anomalies. Les descriptions précisent le constat et le suivi envisagé. Chaque fiche porte une catégorie, une gravité, un statut et un coût estimé. Les photos fictives de `demo/issue-photos/` proviennent d’ImageGen. Le PMS les stocke comme pièces jointes de signalement et les sert par son API authentifiée.

L’écran Objets connectés contient 180 appareils fictifs dans 78 pièces des 12 logements. Le jeu couvre les serrures, les thermostats, les capteurs de bruit, de température et d’humidité, d’ouverture, de mouvement et de fumée. Les lectures, niveaux de batterie et états de connexion sont simulés en base.

L’écran Consommables contient 66 références par logement réparties entre linge, hygiène, entretien et produits d’accueil. Les stocks ont des quantités et des seuils variés. Chaque logement dispose de deux propositions de réassort et de deux commandes fictives archivées, avec les visuels du catalogue Baitly.

L’écran Prix dynamiques contient une grille fictive par logement depuis novembre 2026 jusqu’aux fêtes de l’année suivante au minimum. Les tarifs distinguent quatre profils géographiques, les saisons, les nuits du vendredi et du samedi, les promotions de semaine en automne et le réveillon. Chaque logement dispose de bornes tarifaires et de quatre stratégies d’occupation simulées. Les durées de séjour, le préavis et les nuits entre réservations varient selon le logement, la période et le jour d’arrivée.

L’écran Promos & Vouchers contient sept codes et cinq campagnes automatiques fictives, avec des remises en pourcentage, des montants fixes et une nuit offerte. Les offres combinent périodes de validité, sélection de logements, canaux, conditions de séjour et plafonds d’utilisation.

L’écran Livret d’accueil contient un livret en français pour chacun des douze logements. Les photos proviennent du catalogue de la démo. Le PMS enregistre et chiffre les identifiants fictifs d’accès et de Wi-Fi via son API. Les deux bonnes adresses de chaque livret correspondent à des lieux réels documentés dans `welcome-guides.json`.

L’écran Devis contient douze offres détaillées liées aux interventions et six demandes adressées aux prestataires fictifs du catalogue. Les dossiers illustrent l’attente de réponse, la décision, l’acceptation, le refus, l’expiration et le retrait. Le chargement ne crée ni paiement ni notification.

La messagerie contient 66 fils fictifs et 288 messages. Les 36 fils voyageurs sont rattachés aux réservations des douze logements. Les 12 fils d’organisation réunissent le propriétaire et les équipes, tandis que les 18 fils prestataires sont accessibles depuis les dossiers de devis. Des fils lus, non lus et archivés illustrent les différents états. L’annuaire contient six équipes et quinze profils fictifs sans compte de connexion. Les équipes ont des rôles, des zones, des spécialités et des affectations par logement. La lecture de l’annuaire par le propriétaire dans la démo est bornée aux équipes affectées à ses logements et ne donne aucun droit de gestion.

La facturation contient 36 factures de séjour, huit factures de prestation et deux avoirs rattachés à leur facture d’origine. Les écritures fictives illustrent les acomptes, soldes, tentatives refusées ou annulées et remboursements. Les encaissements fictifs par canal apparaissent séparément dans l’historique des paiements. Les pièces ne constituent pas des justificatifs comptables et le chargement ne contacte aucun prestataire de paiement.

L’historique des documents contient 56 PDF fictifs. Les douze mandats sont rattachés aux logements. Les 24 états des lieux d’entrée et de sortie dépendent des réservations. Huit bons sont liés aux interventions et douze justificatifs permettent de retrouver les règlements et remboursements simulés. Le répertoire des PDF de démonstration est monté en lecture seule dans le serveur. Le PMS utilise son API authentifiée pour servir les fichiers.

Le catalogue des prestataires contient 50 fiches fictives réparties dans 10 communes. Chaque fiche a un portrait, une zone d’intervention, deux offres tarifées et un emploi du temps hebdomadaire. Cinq fiches utilisent un rayon, quarante et une couvrent une ou plusieurs communes et quatre couvrent deux arrondissements de Marseille. Les offres utilisent le référentiel du PMS et les fiches sont rattachées au catalogue interne de l’organisation de démonstration.

Les utilisateurs disposent de la navigation du PMS complet avec les droits de leur rôle. Les intégrations distantes sont déconnectées du bac à sable. Les paiements, transmissions OTA, envois réels et commandes d’appareils ne sont donc pas des scénarios exécutables. Aucun jeton ni compte client de staging n’est copié.

## Recette locale

`bash demo/prepare-local.sh /chemin/vers/clenzy/client/dist` prépare le vrai build client, les secrets locaux et le realm de démonstration. La configuration `demo/compose.yml` avec `demo/compose.local.yml` utilise le projet Compose `baitly-portfolio-local`. Caddy sert le build du client Baitly avec la configuration du PMS local. Seules les images serveur et PostgreSQL propres à la démo sont requises à l’avance. Le seul port publié est `127.0.0.1:4390`, et le tunnel est exclu. La page `http://127.0.0.1:4201/projets/baitly` interroge `http://localhost:4390/demo/status` avant d’afficher le cadre. Le panneau peut rester fermé avant le démarrage autorisé du PMS.

Une fois la cible locale démarrée, ouvrir le cadre depuis le portfolio avec un navigateur vierge. Vérifier la connexion automatique, le planning et les pages Logements, Voyageurs, Interventions, Facturation, Documents et Automatisations depuis la navigation Baitly. Modifier un élément fictif et confirmer qu’aucun lien avec le staging n’est configuré.

## Publication

La configuration publique demande 7 136 Mio de RAM et 4,15 vCPU disponibles, marge incluse. `demo/deploy.sh demo.baitly.fr https://<portfolio> --check-only` contrôle la capacité sur l’hôte de démo à partir de la configuration Compose.

`demo/deploy.sh` accepte les références par digest des images Baitly dans `DEMO_CLIENT_IMAGE` et `DEMO_SERVER_IMAGE`, sans inspection ni modification des conteneurs du staging. `demo/demo.env.example` décrit les valeurs à placer dans un fichier privé sur la cible. Configurer le tunnel dédié pour `demo.baitly.fr` vers `http://edge:8080`, avec `demo.baitly.fr` comme en-tête Host. Renseigner le jeton du tunnel dans `DEMO_CLOUDFLARE_TUNNEL_TOKEN` et l’origine HTTPS du portfolio dans `DEMO_PORTFOLIO_ORIGIN`.

Installer Playwright et Chromium pour la recette. Avant d’activer l’URL, exécuter `PORTFOLIO_ORIGIN=https://<portfolio> node demo/check-public-browser.mjs --probe`. Le test ouvre le vrai PMS dans une iframe à l’origine du portfolio et vérifie le planning, la session de démonstration et les données de plusieurs modules.

Renseigner ensuite `https://demo.baitly.fr/demo/launch` dans le champ `url` de `public/baitly-demo.json` et publier le portfolio. Relancer le même test sans `--probe` pour ouvrir la page publique et vérifier aussi le plein écran.
