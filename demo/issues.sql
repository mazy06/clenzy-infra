\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les anomalies fictives exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-issues'));

CREATE TEMP TABLE demo_issue_fixtures ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('Atelier des Docks', 'Cuisine — fuite sous l’évier', 'Plomberie', 'HIGH', 'QUALIFIED', 95.00, 4,
   'Sous l’évier, le raccord du siphon goutte lorsque l’eau s’écoule. Le fond du meuble est humide et un bac a été placé sous le raccord. L’évier est signalé comme indisponible. Contrôler le raccord, remplacer le joint si nécessaire et tester l’écoulement avant la prochaine arrivée.',
   'fuite-evier.jpg'),
  ('Terrasse du Port', 'Entrée — clé difficile à tourner', 'Serrurerie', 'HIGH', 'OPEN', 120.00, 8,
   'La clé accroche sur le dernier quart de tour et il faut parfois s’y reprendre plusieurs fois pour refermer. Le double présente le même symptôme. Vérifier le cylindre et l’alignement de la porte avant le prochain séjour.',
   'serrure-entree.jpg'),
  ('Studio du Marché', 'Cuisine — plaque de cuisson fissurée', 'Électroménager', 'CRITICAL', 'QUALIFIED', 240.00, 2,
   'Une fissure part du bord avant droit de la plaque vitrocéramique et se prolonge vers le foyer voisin. La plaque est hors service depuis le constat. Relever ses dimensions et sa référence pour chiffrer le remplacement avec le technicien.',
   'plaque-cuisson.jpg'),
  ('Le Balcon des Citrons', 'Séjour — volet roulant bloqué à mi-hauteur', 'Menuiserie', 'MEDIUM', 'OPEN', 135.00, 22,
   'Le volet de la baie vitrée est immobilisé à mi-hauteur. Une lame paraît décalée dans le rail droit. La baie s’ouvre toujours, mais le séjour ne peut plus être occulté. Faire contrôler la coulisse et le tablier sans forcer la commande.',
   'volet-roulant.jpg'),
  ('Maison des Pins', 'Salle à manger — chaise instable', 'Mobilier', 'LOW', 'OPEN', 45.00, 30,
   'Un jeu est visible entre la traverse et le pied arrière d’une chaise. La chaise a été retirée de la table et une autre a été mise à disposition. Vérifier l’assemblage et le resserrer ou le recoller selon son état.',
   'chaise-desserrer.jpg')
) AS fixture(property_name, title, category, severity, status, cost, hours_ago, description, photo);

-- psql lit les fichiers locaux. Le serveur stocke les pièces jointes dans la table native.
CREATE TEMP TABLE demo_issue_media (filename text PRIMARY KEY, payload text NOT NULL) ON COMMIT DROP;
\cd :issue_photos
\copy demo_issue_media FROM PROGRAM 'set -e; for image in ./*.jpg; do printf "%s\t" "${image#./}"; base64 < "$image" | tr -d "\n"; printf "\n"; done'

CREATE TEMP TABLE demo_issue_targets ON COMMIT DROP AS
SELECT f.*, p.id AS property_id, o.id AS organization_id, u.id AS reported_by,
       decode(m.payload, 'base64') AS photo_data
FROM demo_issue_fixtures f
JOIN demo_issue_media m ON m.filename = f.photo
JOIN organizations o ON o.slug = 'portfolio-demo'
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.organization_id = o.id AND p.owner_id = u.id AND p.name = f.property_name;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_issue_targets) <> 5
     OR (SELECT count(DISTINCT property_id) FROM demo_issue_targets) <> 5
     OR EXISTS (
       SELECT 1 FROM demo_issue_targets
       WHERE octet_length(photo_data) < 1000 OR substring(photo_data FROM 1 FOR 3) <> decode('ffd8ff', 'hex')
     ) THEN
    RAISE EXCEPTION 'Cinq logements et leurs cinq photos JPEG sont requis pour peupler les anomalies';
  END IF;
END
$$;

INSERT INTO issues (
  organization_id, property_id, reported_by, title, description, category, severity, status,
  suggested_cost, created_at, updated_at
)
SELECT f.organization_id, f.property_id, f.reported_by, f.title, f.description, f.category, f.severity, f.status,
       f.cost, now() - f.hours_ago * interval '1 hour', now() - f.hours_ago * interval '1 hour'
FROM demo_issue_targets f
WHERE NOT EXISTS (
  SELECT 1 FROM issues i WHERE i.organization_id = f.organization_id AND i.property_id = f.property_id
    AND i.reported_by = f.reported_by AND i.title = f.title
);

INSERT INTO issue_photos (issue_id, organization_id, original_filename, content_type, file_size, data, uploaded_by_id)
SELECT i.id, f.organization_id, f.photo, 'image/jpeg', octet_length(f.photo_data), f.photo_data, f.reported_by
FROM demo_issue_targets f
JOIN issues i ON i.organization_id = f.organization_id AND i.property_id = f.property_id
  AND i.reported_by = f.reported_by AND i.title = f.title
WHERE NOT EXISTS (
  SELECT 1 FROM issue_photos p WHERE p.issue_id = i.id AND p.organization_id = f.organization_id
    AND p.original_filename = f.photo
);

COMMIT;
