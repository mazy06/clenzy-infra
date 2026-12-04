\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les livrets fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-welcome-guides'));

CREATE TEMP TABLE demo_welcome_guides ON COMMIT DROP AS
SELECT p.id AS property_id, o.id AS organization_id, stay.id AS reservation_id, p.name, fixture.welcome,
       fixture.tip, fixture.pois
FROM jsonb_to_recordset(:'guides'::jsonb) AS fixture(handle text, welcome text, tip text, pois jsonb)
JOIN jsonb_to_recordset(:'catalog'::jsonb) AS catalog(name text, handle text) USING (handle)
JOIN organizations o ON o.slug = 'portfolio-demo'
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.organization_id = o.id AND p.owner_id = u.id AND p.name = catalog.name
JOIN check_in_instructions c ON c.organization_id = o.id AND c.property_id = p.id
CROSS JOIN LATERAL (
  SELECT r.id
  FROM reservations r
  WHERE r.organization_id = o.id AND r.property_id = p.id
    AND r.status = 'confirmed' AND r.check_out >= (now() AT TIME ZONE 'Europe/Paris')::date
    AND (r.confirmation_code IN ('DEMO-PORTE-01', 'DEMO-PORTE-02')
         OR r.confirmation_code ~ '^DEMO-CATALOGUE-[a-z]+-(en-cours|a-venir)$'
         OR r.confirmation_code ~ '^DEMO-HIVER-[a-z]+-[0-9]{8}$')
  ORDER BY r.check_in, r.id
  LIMIT 1
) stay;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_welcome_guides) <> 12
     OR (SELECT count(DISTINCT property_id) FROM demo_welcome_guides) <> 12
     OR EXISTS (SELECT 1 FROM demo_welcome_guides WHERE jsonb_array_length(pois) IS DISTINCT FROM 2) THEN
    RAISE EXCEPTION 'Les douze logements fictifs, leurs consignes et leurs séjours sont requis';
  END IF;
END
$$;

UPDATE welcome_guides existing
SET reservation_id = g.reservation_id, updated_at = now()
FROM demo_welcome_guides g
WHERE existing.organization_id = g.organization_id AND existing.property_id = g.property_id
  AND existing.language = 'fr' AND existing.reservation_id IS NULL
  AND existing.title = 'Bienvenue · ' || g.name AND existing.host_names = 'Équipe Baitly Démo'
  AND NOT EXISTS (SELECT 1 FROM welcome_guides target WHERE target.reservation_id = g.reservation_id);

INSERT INTO welcome_guides
  (organization_id, property_id, reservation_id, language, title, welcome_message, host_names,
   sections, pois, hero_photo_ids, published, chatbot_enabled, guestbook_enabled,
   activities_enabled, upsells_enabled)
SELECT g.organization_id, g.property_id, g.reservation_id, 'fr', 'Bienvenue · ' || g.name, g.welcome, 'Équipe Baitly Démo',
       jsonb_build_array(jsonb_build_object(
         'id', 'pratique-logement', 'icon', 'house', 'title', 'Bien profiter du logement',
         'subtitle', 'Une astuce pour votre séjour', 'layout', 'text', 'body', g.tip, 'items', '[]'::jsonb)),
       (
         SELECT jsonb_agg((point - 'source') || jsonb_build_object(
           'id', 'adresse-' || position, 'featured', position = 1, 'lat', NULL, 'lng', NULL)
           ORDER BY position)
         FROM jsonb_array_elements(g.pois) WITH ORDINALITY AS places(point, position)
       ),
       coalesce((
         SELECT jsonb_agg(photo.id ORDER BY photo.sort_order, photo.id)
         FROM (
           SELECT id, sort_order FROM property_photos
           WHERE organization_id = g.organization_id AND property_id = g.property_id
           ORDER BY sort_order, id LIMIT 2
         ) photo
       ), '[]'::jsonb),
       true, false, false, false, false
FROM demo_welcome_guides g
WHERE NOT EXISTS (
  SELECT 1 FROM welcome_guides existing
  WHERE existing.reservation_id = g.reservation_id
     OR (existing.organization_id = g.organization_id AND existing.property_id = g.property_id
         AND existing.language = 'fr' AND existing.title = 'Bienvenue · ' || g.name
         AND existing.host_names = 'Équipe Baitly Démo')
);

COMMIT;
