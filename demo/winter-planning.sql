\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';
SET LOCAL statement_timeout TO '20s';
CREATE TEMP TABLE winter_catalog ON COMMIT DROP AS
SELECT name, handle, first_name
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(name text, handle text, first_name text);

DO $$
DECLARE
  org_id bigint;
  season_year integer := extract(year FROM CURRENT_DATE)::integer
                         - CASE WHEN extract(month FROM CURRENT_DATE) = 1 THEN 1 ELSE 0 END;
  season_start date := make_date(season_year, 11, 15);
  season_end date := make_date(season_year + 1, 1, 8);
  expected_days integer;
  booked_days integer;
  added_stays integer;
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Le planning fictif exige la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('baitly-demo-catalog'));
  SELECT id INTO STRICT org_id FROM organizations WHERE slug = 'portfolio-demo';
  LOCK TABLE reservations, calendar_days IN SHARE ROW EXCLUSIVE MODE;

  CREATE TEMP TABLE winter_homes ON COMMIT DROP AS
  SELECT p.id, p.nightly_price, p.max_guests, c.handle
  FROM properties p JOIN winter_catalog c ON c.name = p.name
  WHERE p.organization_id = org_id AND p.status = 'ACTIVE';

  CREATE TEMP TABLE winter_guests ON COMMIT DROP AS
  SELECT row_number() OVER (ORDER BY c.handle) - 1 AS position, g.id, c.first_name || ' Démo' AS name
  FROM winter_catalog c JOIN guests g ON g.notes = 'Fiche fictive de démo · ' || c.handle
  WHERE g.organization_id = org_id AND g.avatar_url IS NOT NULL;

  IF (SELECT count(*) FROM winter_homes) <> 12 OR (SELECT count(*) FROM winter_guests) <> 12 THEN
    RAISE EXCEPTION 'Ce peuplement exige le catalogue et les voyageurs de la démo complète';
  END IF;

  -- Plus de disponibilité en début de semaine. Les fêtes et certains samedis affichent complet.
  CREATE TEMP TABLE winter_target ON COMMIT DROP AS
  SELECT season_start + n AS night,
         CASE
           WHEN to_char(season_start + n, 'MM-DD') BETWEEN '12-24' AND '12-31'
                OR to_char(season_start + n, 'MM-DD') = '01-01' THEN 12
           WHEN extract(isodow FROM season_start + n) = 6 AND n % 2 = 0 THEN 12
           WHEN extract(isodow FROM season_start + n) >= 4 THEN 11
           ELSE 10
         END AS target
  FROM generate_series(0, season_end - season_start - 1) n;

  CREATE TEMP TABLE winter_to_book ON COMMIT DROP AS
  WITH occupancy AS (
    SELECT t.night, t.target, h.id AS property_id, h.handle,
           EXISTS (
             SELECT 1 FROM reservations r
             WHERE r.organization_id = org_id AND r.property_id = h.id
               AND r.status = 'confirmed' AND t.night >= r.check_in AND t.night < r.check_out
           ) AS occupied,
           EXISTS (
             SELECT 1 FROM reservations r
             WHERE r.organization_id = org_id AND r.property_id = h.id
               AND r.status NOT IN ('cancelled', 'canceled')
               AND t.night >= r.check_in AND t.night < r.check_out
           ) OR EXISTS (
             SELECT 1 FROM calendar_days d
             WHERE d.organization_id = org_id AND d.property_id = h.id
               AND d.date = t.night AND d.status <> 'AVAILABLE'
           ) AS unavailable
    FROM winter_target t CROSS JOIN winter_homes h
  ),
  counts AS (
    SELECT night, count(*) FILTER (WHERE occupied) AS already_booked FROM occupancy GROUP BY night
  ),
  candidates AS (
    SELECT o.*,
           row_number() OVER (PARTITION BY o.night
                              ORDER BY md5(o.handle || date_trunc('week', o.night)::date::text)) AS priority
    FROM occupancy o WHERE NOT unavailable
  )
  SELECT c.property_id, c.night
  FROM candidates c JOIN counts USING (night)
  WHERE c.priority <= c.target - counts.already_booked;

  SELECT count(*) INTO expected_days FROM winter_to_book;

  -- Les nuits consécutives forment des séjours de quatre à six nuits au maximum selon le logement.
  WITH ordered AS (
    SELECT property_id, night, night - row_number() OVER (PARTITION BY property_id ORDER BY night)::integer AS run
    FROM winter_to_book
  ),
  split AS (
    SELECT *, (row_number() OVER (PARTITION BY property_id, run ORDER BY night) - 1)
                  / (4 + property_id % 3) AS segment
    FROM ordered
  ),
  stays AS (
    SELECT property_id, min(night) AS arrival, max(night) + 1 AS departure
    FROM split GROUP BY property_id, run, segment
  )
  INSERT INTO reservations (property_id, organization_id, guest_id, guest_name, guest_count,
                            check_in, check_out, source, status, total_price,
                            confirmation_code, payment_collection, migration_automation_paused)
  SELECT s.property_id, org_id, g.id, g.name, least(h.max_guests, 1 + (s.arrival - season_start) % 4),
         s.arrival, s.departure, 'direct', 'confirmed', h.nightly_price * (s.departure - s.arrival),
         'DEMO-HIVER-' || h.handle || '-' || to_char(s.arrival, 'YYYYMMDD'), 'PMS', true
  FROM stays s JOIN winter_homes h ON h.id = s.property_id
  JOIN winter_guests g ON g.position = (s.property_id + (s.arrival - season_start)) % 12;
  GET DIAGNOSTICS added_stays = ROW_COUNT;

  INSERT INTO calendar_days (organization_id, property_id, date, status, reservation_id, nightly_price, source)
  SELECT org_id, r.property_id, n.night, 'BOOKED', r.id, h.nightly_price, 'direct'
  FROM winter_to_book n JOIN winter_homes h ON h.id = n.property_id
  JOIN reservations r ON r.organization_id = org_id AND r.property_id = n.property_id
    AND r.confirmation_code LIKE 'DEMO-HIVER-%' AND n.night >= r.check_in AND n.night < r.check_out
  ON CONFLICT ON CONSTRAINT uq_calendar_days_property_date DO UPDATE
    SET status = EXCLUDED.status, reservation_id = EXCLUDED.reservation_id,
        nightly_price = EXCLUDED.nightly_price, source = EXCLUDED.source
    WHERE calendar_days.organization_id = EXCLUDED.organization_id AND calendar_days.status = 'AVAILABLE';
  GET DIAGNOSTICS booked_days = ROW_COUNT;

  IF booked_days <> expected_days THEN
    RAISE EXCEPTION 'Le remplissage du calendrier est incomplet (% / % nuits)', booked_days, expected_days;
  END IF;
  RAISE NOTICE 'Planning du % au % inclus : % séjours ajoutés, % nuitées occupées.',
    season_start, season_end - 1, added_stays, booked_days;
END
$$;
COMMIT;
