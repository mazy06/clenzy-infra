\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les prestataires fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM organizations WHERE slug = 'portfolio-demo') THEN
    RAISE EXCEPTION 'Organisation de démonstration absente';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-providers'));

CREATE TEMP TABLE demo_provider_fixtures ON COMMIT DROP AS
WITH input AS (
  SELECT :'providers'::jsonb AS data
), locations AS (
  SELECT DISTINCT city, postal_code, latitude, longitude
  FROM jsonb_to_recordset(:'catalog'::jsonb) AS location(
    city text, postal_code text, latitude numeric, longitude numeric
  )
)
SELECT p.key, p.name, p.trade, p.city, l.postal_code,
       CASE WHEN p.coverage = 'district' THEN '13202' END AS arrondissement,
       p.additional_district,
       p.additional_city, additional.postal_code AS additional_postal_code,
       md5('baitly-demo-provider:' || p.key)::uuid AS public_ref,
       l.latitude + ((p.key::integer - 1) % 5 - 2) * 0.006 AS latitude,
       l.longitude + ((p.key::integer - 1) % 5 - 2) * 0.004 AS longitude,
       CASE
         WHEN p.coverage IN ('city', 'district') THEN NULL
         WHEN p.trade = 'chauffeur' THEN 52 + (p.key::integer % 4) * 4
         WHEN p.city = 'Nice' AND p.trade = 'serrure' THEN 52
         ELSE 16 + (p.key::integer % 6) * 4
       END AS radius,
       trade_data.details,
       (details ->> 'opens')::time + (p.key::integer % 3) * interval '30 minutes' AS opens,
       (details ->> 'closes')::time - (p.key::integer % 3) * interval '30 minutes' AS closes,
       (SELECT string_agg(
          (ARRAY['lundi','mardi','mercredi','jeudi','vendredi','samedi','dimanche'])[day.value::int],
          ', ' ORDER BY day.value::int)
        FROM jsonb_array_elements_text(trade_data.details -> 'days') AS day(value)) AS days
FROM input
CROSS JOIN LATERAL jsonb_to_recordset(input.data -> 'providers') AS p(
  key text, name text, trade text, city text, coverage text, additional_district text,
  additional_city text
)
CROSS JOIN LATERAL (SELECT (input.data -> 'trades') -> p.trade AS details) trade_data
JOIN locations l ON l.city = p.city
LEFT JOIN locations additional ON additional.city = p.additional_city;

CREATE TEMP TABLE demo_provider_offers ON COMMIT DROP AS
SELECT fixture.public_ref, item.id AS service_item_id, item.category_id,
       offer.label, offer.description, offer.pricing, offer.unit, offer.duration,
       round(offer.amount * (0.90 + (fixture.key::integer % 9) * 0.025), 2) AS amount
FROM demo_provider_fixtures fixture
CROSS JOIN LATERAL jsonb_to_recordset(fixture.details -> 'offers') AS offer(
  code text, label text, description text, pricing text, amount numeric, unit text, duration integer
)
JOIN marketplace_service_items item ON item.code = offer.code AND item.active
JOIN marketplace_service_categories category ON category.id = item.category_id AND category.active;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_provider_fixtures) <> 50
     OR (SELECT count(DISTINCT key) FROM demo_provider_fixtures WHERE key ~ '^(0[1-9]|[1-4][0-9]|50)$') <> 50
     OR (SELECT count(*) FROM demo_provider_offers) <> 100
     OR (SELECT count(*) FROM demo_provider_fixtures WHERE radius IS NOT NULL) <> 5
     OR EXISTS (
       SELECT 1 FROM demo_provider_fixtures
       WHERE latitude IS NULL OR longitude IS NULL OR details IS NULL
          OR days IS NULL OR opens IS NULL OR closes IS NULL OR opens >= closes
          OR (additional_city IS NOT NULL AND (additional_postal_code IS NULL OR additional_city = city))
     ) THEN
    RAISE EXCEPTION 'Catalogue de démonstration incomplet (50 prestataires, 100 offres attendues)';
  END IF;
END
$$;

INSERT INTO marketplace_providers (
  public_ref, display_name, email, headline, bio, avatar_url,
  base_city, base_postal_code, base_country_code, latitude, longitude, travel_radius_km,
  languages, status, engagement_mode, source, home_organization_id, currency, travel_fee,
  accepts_urgent, lead_time_hours, cancellation_notice_hours, activated_at
)
SELECT fixture.public_ref, name, 'anon_prestataire-' || fixture.key || '@demo.invalid',
       details ->> 'headline',
       concat(details ->> 'bio', ' Base à ', city, '. ',
              CASE
                WHEN additional_district = '13201' THEN 'Interventions dans les 1er et 2e arrondissements.'
                WHEN arrondissement IS NOT NULL THEN concat('Interventions dans les 2e et ', right(additional_district, 2)::int, 'e arrondissements.')
                WHEN radius IS NOT NULL THEN concat('Interventions dans un rayon de ', radius, ' km.')
                WHEN additional_city IS NOT NULL THEN concat('Communes d’intervention : ', city, ' et ', additional_city, '.')
                ELSE concat('Interventions sur la commune de ', city, '.')
              END,
              ' Horaires habituels ', days, ' de ', left(opens::text, 5), ' à ', left(closes::text, 5),
              '. Profil fictif de démonstration.'),
       :'origin' || '/demo-media/providers/' || fixture.key || '.webp',
       city, postal_code, 'FR', latitude, longitude, radius,
       CASE fixture.key::integer % 5 WHEN 0 THEN 'fr,en' WHEN 1 THEN 'fr,it' ELSE 'fr' END,
       'ACTIVE', 'EXCLUSIVE', 'ADMIN', org.id, 'EUR', (fixture.key::integer % 4) * 5,
       trade IN ('accueil', 'plomberie', 'serrure') AND fixture.key::integer % 2 = 0,
       12 * (1 + fixture.key::integer % 4), 24, now()
FROM demo_provider_fixtures fixture
CROSS JOIN (SELECT id FROM organizations WHERE slug = 'portfolio-demo') org
ON CONFLICT (public_ref) DO UPDATE
SET home_organization_id = EXCLUDED.home_organization_id, engagement_mode = EXCLUDED.engagement_mode,
    travel_radius_km = EXCLUDED.travel_radius_km, bio = EXCLUDED.bio
WHERE marketplace_providers.user_id IS NULL
  AND marketplace_providers.email = EXCLUDED.email
  AND (marketplace_providers.home_organization_id IS NULL
       OR marketplace_providers.home_organization_id = EXCLUDED.home_organization_id)
  AND (marketplace_providers.home_organization_id, marketplace_providers.engagement_mode,
       marketplace_providers.travel_radius_km, marketplace_providers.bio)
      IS DISTINCT FROM
      (EXCLUDED.home_organization_id, EXCLUDED.engagement_mode, EXCLUDED.travel_radius_km, EXCLUDED.bio);

UPDATE marketplace_provider_zones z SET radius_km = f.radius, arrondissement = f.arrondissement
FROM demo_provider_fixtures f JOIN marketplace_providers p USING (public_ref)
WHERE z.provider_id = p.id AND z.city = f.city AND z.is_primary
  AND (z.radius_km, z.arrondissement) IS DISTINCT FROM (f.radius, f.arrondissement);

INSERT INTO marketplace_provider_zones (provider_id, country_code, department, city, postal_code, radius_km, arrondissement, is_primary)
SELECT p.id, 'FR', left(f.postal_code, 2), f.city, f.postal_code, f.radius, f.arrondissement, true
FROM demo_provider_fixtures f JOIN marketplace_providers p USING (public_ref)
WHERE p.user_id IS NULL AND NOT EXISTS (
  SELECT 1 FROM marketplace_provider_zones z WHERE z.provider_id = p.id AND z.city = f.city AND z.is_primary
);

INSERT INTO marketplace_provider_zones (provider_id, country_code, department, city, postal_code, arrondissement, is_primary)
SELECT p.id, 'FR', '13', f.city, '130' || right(f.additional_district, 2), f.additional_district, false
FROM demo_provider_fixtures f JOIN marketplace_providers p USING (public_ref)
WHERE p.user_id IS NULL AND f.additional_district IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM marketplace_provider_zones z WHERE z.provider_id = p.id AND z.arrondissement = f.additional_district
);

INSERT INTO marketplace_provider_zones (provider_id, country_code, department, city, postal_code, is_primary)
SELECT p.id, 'FR', left(f.additional_postal_code, 2), f.additional_city, f.additional_postal_code, false
FROM demo_provider_fixtures f JOIN marketplace_providers p USING (public_ref)
WHERE p.user_id IS NULL AND f.additional_city IS NOT NULL AND NOT EXISTS (
  SELECT 1 FROM marketplace_provider_zones z WHERE z.provider_id = p.id AND z.city = f.additional_city
);

INSERT INTO marketplace_provider_services (
  provider_id, service_item_id, category_id, label, description,
  pricing_model, amount, unit_label, min_duration_minutes, currency, active
)
SELECT p.id, offer.service_item_id, offer.category_id, offer.label, offer.description,
       offer.pricing, offer.amount, offer.unit, offer.duration, 'EUR', true
FROM demo_provider_offers offer JOIN marketplace_providers p USING (public_ref)
WHERE NOT EXISTS (
  SELECT 1 FROM marketplace_provider_services o
  WHERE o.provider_id = p.id AND o.service_item_id = offer.service_item_id
);

INSERT INTO marketplace_provider_availability (provider_id, day_of_week, start_time, end_time)
SELECT p.id, day.value::smallint, f.opens, f.closes
FROM demo_provider_fixtures f JOIN marketplace_providers p USING (public_ref)
CROSS JOIN LATERAL jsonb_array_elements_text(f.details -> 'days') AS day(value)
WHERE p.user_id IS NULL AND NOT EXISTS (
  SELECT 1 FROM marketplace_provider_availability a
  WHERE a.provider_id = p.id AND a.day_of_week = day.value::smallint
);

COMMIT;
