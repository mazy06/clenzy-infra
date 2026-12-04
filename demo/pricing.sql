\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les tarifs fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-pricing'));

CREATE TEMP TABLE demo_pricing_properties ON COMMIT DROP AS
SELECT p.id AS property_id, o.id AS organization_id, fixture.price AS base_price,
       fixture.capacity, profile.market, profile.weekend_factor, profile.threshold_delta,
       profile.discount_delta, profile.increase_delta
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(name text, city text, price numeric, capacity integer)
JOIN organizations o ON o.slug = 'portfolio-demo'
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.organization_id = o.id AND p.owner_id = u.id AND p.name = fixture.name
JOIN (VALUES
  ('littoral', ARRAY['Nice','Menton','Antibes','Cassis','Hyères','Èze'], 1.14,  0, 0, 2),
  ('ville', ARRAY['Marseille','Aix-en-Provence','Arles'],              1.08,  5, 0, 0),
  ('arrière-pays', ARRAY['Grasse','Vence'],                           1.12, -5, 2, 0),
  ('montagne', ARRAY['Saint-Martin-Vésubie'],                         1.16, -5, 1, 1)
) AS profile(market, cities, weekend_factor, threshold_delta, discount_delta, increase_delta)
  ON fixture.city = ANY(profile.cities);

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_pricing_properties) <> 12
     OR (SELECT count(DISTINCT property_id) FROM demo_pricing_properties) <> 12
     OR EXISTS (SELECT 1 FROM demo_pricing_properties WHERE base_price IS NULL OR base_price <= 0
                OR capacity IS NULL OR capacity <= 0) THEN
    RAISE EXCEPTION 'Les douze logements fictifs et leurs profils tarifaires sont requis';
  END IF;
END
$$;

CREATE TEMP TABLE demo_pricing_seasons ON COMMIT DROP AS
SELECT season.code, season.label,
       greatest(DATE '2026-11-01', make_date(year, first_month, first_day)) AS start_date,
       make_date(year + end_year_offset, last_month, last_day) AS end_date,
       season.littoral, season.city, season.inland, season.mountain,
       season.min_nights, season.max_nights, season.notice
FROM generate_series(2026, greatest(2027, extract(year FROM current_date)::integer + 1)) AS years(year)
CROSS JOIN (VALUES
  ('winter',   'Hiver',                  1,  8,  3, 20, 0, .84, .90, .85, 1.16, 1, 30, 0),
  ('spring',   'Printemps',              3, 21,  6, 15, 0, 1.04, 1.08, 1.00, .88, 2, 28, 0),
  ('shoulder', 'Avant-saison',           6, 16,  7,  5, 0, 1.23, 1.10, 1.12, 1.03, 2, 28, 1),
  ('summer',   'Haute saison estivale',  7,  6,  8, 31, 0, 1.47, 1.18, 1.28, 1.27, 3, 21, 1),
  ('fall',     'Arrière-saison',         9,  1, 10, 15, 0, 1.13, 1.04, 1.09, 1.00, 2, 28, 0),
  ('quiet',    'Basse saison automnale',10, 16, 12, 19, 0, .87, .94, .88, .91, 1, 30, 0),
  ('festive',  'Fêtes de fin d’année',  12, 20,  1,  7, 1, 1.24, 1.25, 1.21, 1.44, 2, 21, 1)
) AS season(code, label, first_month, first_day, last_month, last_day, end_year_offset,
            littoral, city, inland, mountain, min_nights, max_nights, notice)
WHERE make_date(year + end_year_offset, last_month, last_day) >= DATE '2026-11-01';

CREATE TEMP TABLE demo_pricing_periods ON COMMIT DROP AS
SELECT p.property_id, p.organization_id, p.weekend_factor, season.code, season.label,
       season.start_date, season.end_date, season.max_nights, season.notice,
       p.base_price * CASE p.market
         WHEN 'littoral' THEN season.littoral
         WHEN 'ville' THEN season.city
         WHEN 'arrière-pays' THEN season.inland
         ELSE season.mountain
       END AS season_price,
       season.min_nights + CASE
         WHEN season.code = 'summer' AND p.market = 'littoral' AND p.capacity >= 4 THEN 1
         WHEN season.code IN ('winter','festive') AND p.market = 'montagne' THEN 1
         WHEN season.code = 'summer' AND p.market = 'ville' THEN -1
         ELSE 0
       END AS min_nights
FROM demo_pricing_properties p CROSS JOIN demo_pricing_seasons season;

-- Real rate types evaluated by PriceEngine: promotions and events outrank
-- weekends, which outrank seasons and the undated standard rate.
WITH plans AS (
  SELECT p.property_id, p.organization_id, 'Tarif standard · Démo' AS name, 'BASE' AS type,
         0 AS priority, p.base_price AS price, NULL::date AS start_date,
         NULL::date AS end_date, NULL::integer[] AS days_of_week
  FROM demo_pricing_properties p
  UNION ALL
  SELECT p.property_id, p.organization_id,
         format('%s %s%s · Démo', p.label, extract(year FROM p.start_date), plan.suffix),
         plan.type, plan.priority, plan.price, plan.start_date, plan.end_date, plan.days_of_week
  FROM demo_pricing_periods p
  CROSS JOIN LATERAL (
    SELECT '', 'SEASONAL', 10, p.season_price, p.start_date, p.end_date, NULL::integer[]
    UNION ALL
    SELECT ' · Week-end', 'WEEKEND', 20, p.season_price * p.weekend_factor,
           p.start_date, p.end_date, ARRAY[5, 6]
    UNION ALL
    SELECT ' · Offre de semaine', 'PROMOTIONAL', 40, p.season_price * .91,
           p.start_date, p.end_date, ARRAY[1, 2, 3, 4]
    WHERE p.code = 'quiet'
    UNION ALL
    SELECT ' · Réveillon', 'EVENT', 30, p.season_price * 1.25,
           p.start_date + 9, p.start_date + 13, NULL::integer[]
    WHERE p.code = 'festive'
  ) AS plan(suffix, type, priority, price, start_date, end_date, days_of_week)
)
INSERT INTO rate_plans
  (organization_id, property_id, name, type, priority, nightly_price, currency,
   start_date, end_date, days_of_week, is_active)
SELECT organization_id, property_id, name, type, priority, round(price), 'EUR',
       start_date, end_date, days_of_week, true
FROM plans p
WHERE NOT EXISTS (
  SELECT 1 FROM rate_plans existing
  WHERE existing.organization_id = p.organization_id
    AND existing.property_id = p.property_id AND existing.name = p.name
);

UPDATE rate_plans r SET is_active = false, updated_at = now()
FROM demo_pricing_properties p
WHERE r.organization_id = p.organization_id AND r.property_id = p.property_id
  AND r.name = 'Tarif haute saison fictif' AND r.type = 'SEASONAL' AND r.is_active;

-- The restriction engine uses the highest-priority rule matching the arrival.
-- Weekend and event rules therefore carry the full set of applicable limits.
WITH rules AS (
  SELECT p.property_id, p.organization_id, p.max_nights,
         rule.start_date, rule.end_date, rule.days_of_week, rule.priority, rule.min_nights,
         rule.gap_days, rule.notice
  FROM demo_pricing_periods p
  CROSS JOIN LATERAL (
    SELECT p.start_date, p.end_date, NULL::integer[], 10, p.min_nights, 0, p.notice
    UNION ALL
    SELECT p.start_date, p.end_date, ARRAY[5, 6], 20, least(5, p.min_nights + 1),
           CASE WHEN p.code = 'summer' THEN 1 ELSE 0 END, p.notice
    UNION ALL
    SELECT p.start_date + 9, p.start_date + 13, NULL::integer[], 30,
           p.min_nights + 1, 0, 2
    WHERE p.code = 'festive'
  ) AS rule(start_date, end_date, days_of_week, priority, min_nights, gap_days, notice)
)
INSERT INTO booking_restrictions
  (organization_id, property_id, start_date, end_date, min_stay, max_stay,
   closed_to_arrival, closed_to_departure, gap_days, advance_notice_days, days_of_week, priority)
SELECT organization_id, property_id, start_date, end_date, min_nights, max_nights,
       false, false, gap_days, notice, days_of_week, priority
FROM rules r
WHERE NOT EXISTS (
  SELECT 1 FROM booking_restrictions existing
  WHERE existing.organization_id = r.organization_id AND existing.property_id = r.property_id
    AND existing.start_date = r.start_date AND existing.end_date = r.end_date
    AND existing.days_of_week IS NOT DISTINCT FROM r.days_of_week AND existing.priority = r.priority
);

INSERT INTO yield_org_configs (organization_id, enabled, mode)
SELECT DISTINCT organization_id, true, 'SIMULATION' FROM demo_pricing_properties
ON CONFLICT (organization_id) DO NOTHING;

UPDATE properties p
SET yield_price_floor = coalesce(p.yield_price_floor, round(f.base_price * .65)),
    yield_price_ceiling = coalesce(p.yield_price_ceiling, round(f.base_price * 2.20))
FROM demo_pricing_properties f
WHERE p.organization_id = f.organization_id AND p.id = f.property_id
  AND (p.yield_price_floor IS NULL OR p.yield_price_ceiling IS NULL);

WITH strategies AS (
  SELECT p.organization_id, p.property_id, s.name, s.comparison, s.window_days,
         s.threshold + p.threshold_delta AS threshold, s.priority, s.daily_cap,
         s.adjustment + CASE WHEN s.comparison = 'BELOW'
           THEN p.discount_delta ELSE p.increase_delta END AS adjustment
  FROM demo_pricing_properties p
  CROSS JOIN (VALUES
    ('Dernière minute · Démo',           'BELOW',  5, 35, 90, 12, 10),
    ('Remplissage anticipé · Démo',      'BELOW', 21, 55, 60,  7,  7),
    ('Demande soutenue · Démo',          'ABOVE', 30, 75, 70,  8,  8),
    ('Dernières disponibilités · Démo',  'ABOVE', 14, 90, 85, 12, 10)
  ) AS s(name, comparison, window_days, threshold, priority, adjustment, daily_cap)
)
INSERT INTO yield_rules
  (organization_id, property_id, name, rule_type, trigger_condition, adjustment_type,
   adjustment_value, comparison, occupancy_threshold_pct, window_days_ahead, adjustment_pct,
   max_daily_change_pct, is_active, priority, created_at, updated_at)
SELECT organization_id, property_id, name, 'OCCUPANCY_THRESHOLD',
       jsonb_build_object(CASE WHEN comparison = 'BELOW' THEN 'occupancyBelow'
                               ELSE 'occupancyAbove' END, threshold, 'daysAhead', window_days),
       'PERCENTAGE', CASE WHEN comparison = 'BELOW' THEN -adjustment ELSE adjustment END,
       comparison, threshold, window_days, adjustment, daily_cap, true, priority, now(), now()
FROM strategies s
WHERE NOT EXISTS (
  SELECT 1 FROM yield_rules existing
  WHERE existing.organization_id = s.organization_id
    AND existing.property_id = s.property_id AND existing.name = s.name
);

COMMIT;
