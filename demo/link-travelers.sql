\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
CREATE TEMP TABLE demo_profiles ON COMMIT DROP AS
SELECT handle FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(handle text);
SELECT set_config('baitly_demo.media_origin', :'origin', true) IS NOT NULL AS origin_set \gset

DO $$
DECLARE
  org_id bigint;
  linked integer;
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les profils fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('baitly-demo-catalog'));
  SELECT id INTO STRICT org_id FROM organizations WHERE slug = 'portfolio-demo';

  UPDATE guests g
  SET avatar_url = current_setting('baitly_demo.media_origin') || '/demo-media/guests/' || profile.handle || '.webp'
  FROM demo_profiles profile
  WHERE g.organization_id = org_id AND g.notes = 'Fiche fictive de démo · ' || profile.handle;
  GET DIAGNOSTICS linked = ROW_COUNT;
  IF linked <> (SELECT count(*) FROM demo_profiles) THEN
    RAISE EXCEPTION 'Les voyageurs fictifs n’ont pas tous été provisionnés';
  END IF;

  UPDATE reservations r SET guest_id = g.id
  FROM guests g JOIN demo_profiles profile ON g.notes = 'Fiche fictive de démo · ' || profile.handle
  WHERE r.organization_id = org_id AND g.organization_id = org_id AND r.guest_id IS NULL
    AND (r.confirmation_code IN ('DEMO-CATALOGUE-' || profile.handle || '-passe',
                                'DEMO-CATALOGUE-' || profile.handle || '-en-cours',
                                'DEMO-CATALOGUE-' || profile.handle || '-a-venir')
         OR (profile.handle = 'camille' AND r.confirmation_code = 'DEMO-PORTE-01')
         OR (profile.handle = 'lou' AND r.confirmation_code = 'DEMO-PORTE-02'));
END
$$;
COMMIT;
