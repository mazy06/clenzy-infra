\set ON_ERROR_STOP on
\getenv demo_jasypt DEMO_JASYPT_PASSWORD
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les équipes fictives exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-teams'));

CREATE TEMP TABLE demo_team_org ON COMMIT DROP AS
SELECT o.id AS organization_id, u.id AS owner_id
FROM organizations o JOIN users u ON u.organization_id = o.id
WHERE o.slug = 'portfolio-demo' AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce';

CREATE TEMP TABLE demo_teams ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('escale', 'Équipe Escale', 'CLEANING', 'Ménage et contrôles de départ dans les Bouches-du-Rhône.',
   ARRAY['cleaning-turnover','cleaning-deep'], ARRAY['camille','elise','maya','jeanne']),
  ('riviera', 'Ménage Riviera', 'CLEANING', 'Remises en état entre les séjours sur la Côte d’Azur et dans l’arrière-pays.',
   ARRAY['cleaning-turnover','cleaning-deep'], ARRAY['lou','ines','nassim','salome','romain','gabriel']),
  ('tech', 'Maintenance & Dépannage', 'MAINTENANCE', 'Planning technique, plomberie, électricité et maintenance préventive.',
   ARRAY['maintenance-plumbing','maintenance-electrical','maintenance-preventive'], ARRAY['camille','lou','nassim','salome','maya','jeanne']),
  ('linge', 'Linge & Réassort', 'OTHER', 'Collecte du linge, préparation des parures et livraison des lots propres.',
   ARRAY['laundry-bed-linen','laundry-pickup'], ARRAY['lou','ines','nassim','salome','romain','gabriel']),
  ('accueil', 'Accueil & Astreinte', 'OTHER', 'Arrivées autonomes, remises de clés et accueil tardif.',
   ARRAY['keys-checkin','keys-emergency-handover','concierge-guest-support'], ARRAY['camille','elise','malo','maya','alex','jeanne']),
  ('exterieur', 'Jardins & Terrasses', 'MAINTENANCE', 'Entretien des jardins et terrasses, avec préparation du mobilier extérieur.',
   ARRAY['exterior-garden','exterior-terrace'], ARRAY['ines','elise','malo','romain','alex','gabriel'])
) AS t(code, name, intervention_type, description, services, homes);

CREATE TEMP TABLE demo_team_people ON COMMIT DROP AS
SELECT seed.*, md5('baitly-demo-staff:' || seed.code)::uuid::text AS subject,
       seed.code || '@equipes.example.invalid' AS email
FROM jsonb_to_recordset(:'roster'::jsonb) AS seed(
  code text, first_name text, last_name text, user_role text, team text, team_role text
);

-- The demo users have no Keycloak account. Encode their fictitious fields in
-- the same salt + IV + ciphertext format as the PMS's legacy Jasypt writer.
CREATE FUNCTION pg_temp.demo_team_field(value text, password text)
RETURNS text LANGUAGE plpgsql STRICT VOLATILE AS $$
DECLARE
  salt bytea := gen_random_bytes(16);
  iv bytea := gen_random_bytes(16);
  password_bytes bytea := convert_to(password, 'UTF8');
  block bytea := hmac(salt || decode('00000001', 'hex'), password_bytes, 'sha512');
  key bytea := substring(block FOR 32);
  i integer;
  j integer;
BEGIN
  FOR i IN 2..1000 LOOP
    block := hmac(block, password_bytes, 'sha512');
    FOR j IN 0..31 LOOP
      key := set_byte(key, j, get_byte(key, j) # get_byte(block, j));
    END LOOP;
  END LOOP;
  RETURN replace(encode(salt || iv || encrypt_iv(convert_to(value, 'UTF8'), key, iv, 'aes-cbc/pad:pkcs'), 'base64'), E'\n', '');
END
$$;

INSERT INTO users
  (organization_id, keycloak_id, first_name, last_name, email, role, status,
   deferred_payment, email_verified, newsletter_opt_in, created_at)
SELECT o.organization_id, p.subject, pg_temp.demo_team_field(p.first_name, :'demo_jasypt'),
       pg_temp.demo_team_field(p.last_name, :'demo_jasypt'), pg_temp.demo_team_field(p.email, :'demo_jasypt'),
       p.user_role, 'ACTIVE', false, false, false, now()
FROM demo_team_people p CROSS JOIN demo_team_org o
WHERE NOT EXISTS (SELECT 1 FROM users u WHERE u.keycloak_id = p.subject);
DROP FUNCTION pg_temp.demo_team_field(text, text);

INSERT INTO teams (organization_id, name, intervention_type, description, created_at)
SELECT o.organization_id, f.name, f.intervention_type, f.description, now()
FROM demo_teams f CROSS JOIN demo_team_org o
WHERE NOT EXISTS (
  SELECT 1 FROM teams t WHERE t.organization_id = o.organization_id AND t.name = f.name AND t.personal_user_id IS NULL
);

CREATE TEMP TABLE demo_team_groups ON COMMIT DROP AS
SELECT t.id AS team_id, t.organization_id, f.code, f.services, f.homes
FROM demo_teams f CROSS JOIN demo_team_org o
JOIN teams t ON t.organization_id = o.organization_id AND t.name = f.name AND t.personal_user_id IS NULL;

CREATE TEMP TABLE demo_team_homes ON COMMIT DROP AS
SELECT t.team_id, p.id AS property_id, t.organization_id, c.city, left(c.postal_code, 2) AS department
FROM demo_team_groups t
JOIN jsonb_to_recordset(:'catalog'::jsonb) AS c(name text, handle text, city text, postal_code text)
  ON c.handle = ANY(t.homes)
JOIN demo_team_org o ON o.organization_id = t.organization_id
JOIN properties p ON p.name = c.name AND p.organization_id = t.organization_id AND p.owner_id = o.owner_id;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_team_org) <> 1
     OR (SELECT count(*) FROM demo_team_groups) <> 6
     OR (SELECT count(DISTINCT property_id) FROM demo_team_homes) <> 12
     OR EXISTS (
       SELECT 1 FROM demo_team_groups t CROSS JOIN LATERAL unnest(t.services) c(code)
       WHERE NOT EXISTS (SELECT 1 FROM marketplace_service_items i WHERE i.code = c.code AND i.active)
     ) THEN
    RAISE EXCEPTION 'Les six équipes, les douze logements et le catalogue des prestations fictives sont requis';
  END IF;
END
$$;

INSERT INTO team_members (organization_id, team_id, user_id, role, created_at)
SELECT t.organization_id, t.team_id, u.id, p.team_role, now()
FROM demo_team_people p JOIN demo_team_groups t ON t.code = p.team
JOIN users u ON u.keycloak_id = p.subject AND u.organization_id = t.organization_id
WHERE NOT EXISTS (SELECT 1 FROM team_members m WHERE m.team_id = t.team_id AND m.user_id = u.id);

INSERT INTO team_service_capabilities (team_id, service_item_code)
SELECT t.team_id, c.code FROM demo_team_groups t CROSS JOIN LATERAL unnest(t.services) c(code)
ON CONFLICT DO NOTHING;

INSERT INTO team_coverage_zones (organization_id, team_id, country, department, city)
SELECT DISTINCT h.organization_id, h.team_id, 'FR', h.department, h.city
FROM demo_team_homes h
WHERE NOT EXISTS (
  SELECT 1 FROM team_coverage_zones z WHERE z.team_id = h.team_id AND z.city = h.city AND z.country = 'FR'
);

INSERT INTO property_teams (organization_id, team_id, property_id, service_item_code, priority, active, notes)
SELECT h.organization_id, h.team_id, h.property_id, c.code, 100, true, 'Affectation fictive de démonstration'
FROM demo_team_homes h JOIN demo_team_groups t USING (team_id)
CROSS JOIN LATERAL unnest(t.services) c(code)
ON CONFLICT DO NOTHING;

COMMIT;
