\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';
CREATE TEMP TABLE demo_home_photos ON COMMIT DROP AS
SELECT name, legacy_cover, photos
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(name text, legacy_cover text, photos text[]);
SELECT set_config('baitly_demo.media_origin', :'origin', true) IS NOT NULL AS origin_set \gset

DO $$
DECLARE
  org_id bigint;
  entry record;
  asset bytea;
  asset_name text;
  asset_url text;
  legacy_url text;
  media text := current_setting('baitly_demo.media_origin') || '/demo-media/homes/';
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les photos d’illustration exigent la base de démo isolée';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('baitly-demo-catalog'));
  SELECT id INTO STRICT org_id FROM organizations WHERE slug = 'portfolio-demo';

  FOR entry IN
    SELECT p.id AS property_id, f.legacy_cover, photo.name, (photo.ordinal - 1)::int AS sort_order
    FROM demo_home_photos f
    JOIN properties p ON p.name = f.name AND p.organization_id = org_id
    CROSS JOIN LATERAL unnest(f.photos) WITH ORDINALITY AS photo(name, ordinal)
  LOOP
    IF entry.name !~ '^[a-z-]+$' THEN
      RAISE EXCEPTION 'Nom de visuel invalide';
    END IF;
    asset_name := entry.name || '.webp';
    asset := pg_read_binary_file('/demo-home-media/' || asset_name);
    asset_url := media || asset_name;

    IF EXISTS (SELECT 1 FROM property_photos p WHERE p.organization_id = org_id
               AND p.property_id = entry.property_id AND p.external_url = asset_url) THEN
      CONTINUE;
    END IF;

    legacy_url := media || CASE
         WHEN entry.sort_order = 0 THEN entry.legacy_cover
         WHEN entry.legacy_cover = 'kitchen' THEN 'living'
         ELSE 'kitchen'
      END || '.webp';
    -- Retirer seulement l’ancien visuel de fixture. Un nouvel ID évite le cache de son binaire.
    DELETE FROM property_photos p
    WHERE p.organization_id = org_id AND p.property_id = entry.property_id
      AND p.external_url = legacy_url AND p.sort_order = entry.sort_order AND p.source = 'MANUAL';

    INSERT INTO property_photos (property_id, organization_id, external_url, original_filename,
                                 content_type, file_size, data, sort_order, caption, source)
    VALUES (entry.property_id, org_id, asset_url, asset_name,
            'image/webp', octet_length(asset), asset, entry.sort_order, 'Photo d’illustration', 'MANUAL');
  END LOOP;
END
$$;
COMMIT;
