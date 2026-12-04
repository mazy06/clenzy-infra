\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les coordonnées fictives exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;

-- Points indicatifs dans les communes du catalogue. Les adresses de la démo sont fictives.
UPDATE properties p
SET latitude = coalesce(p.latitude, fixture.latitude), longitude = coalesce(p.longitude, fixture.longitude),
    department = coalesce(p.department, left(fixture.postal_code, 2)),
    arrondissement = coalesce(p.arrondissement, fixture.arrondissement)
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(
       name text, city text, postal_code text, arrondissement text, latitude double precision, longitude double precision
     ),
     organizations o,
     users u
WHERE o.slug = 'portfolio-demo'
  AND u.organization_id = o.id
  AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
  AND p.organization_id = o.id
  AND p.owner_id = u.id
  AND p.name = fixture.name
  AND p.city = fixture.city
  AND fixture.latitude BETWEEN -90 AND 90
  AND fixture.longitude BETWEEN -180 AND 180
  AND (p.latitude IS NULL OR p.longitude IS NULL OR p.department IS NULL
       OR (p.arrondissement IS NULL AND fixture.arrondissement IS NOT NULL));

COMMIT;
