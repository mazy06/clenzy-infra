\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
DECLARE
  org_id bigint;
  channels text[] := ARRAY['booking','airbnb','direct','booking','vrbo','expedia',
                           'airbnb','direct','agoda','booking','direct','airbnb'];
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les canaux fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('baitly-demo-catalog'));
  SELECT id INTO STRICT org_id FROM organizations WHERE slug = 'portfolio-demo';

  WITH fictional AS (
    SELECT r.id, channels[1 + get_byte(decode(md5(r.confirmation_code), 'hex'), 0) % cardinality(channels)] AS channel
    FROM reservations r
    WHERE r.organization_id = org_id
      AND (r.confirmation_code IN ('DEMO-PORTE-01', 'DEMO-PORTE-02')
           OR r.confirmation_code ~ '^DEMO-CATALOGUE-[a-z]+-(passe|en-cours|a-venir)$'
           OR r.confirmation_code ~ '^DEMO-HIVER-[a-z]+-[0-9]{8}$')
  ),
  labels AS (
    SELECT f.id, f.channel, v.label, v.collection
    FROM fictional f JOIN (VALUES
      ('booking', 'Booking.com', 'CHANNEL'),
      ('airbnb', 'Airbnb', 'CHANNEL'),
      ('vrbo', 'Vrbo', 'CHANNEL'),
      ('expedia', 'Expedia', 'CHANNEL'),
      ('agoda', 'Agoda', 'CHANNEL'),
      ('direct', 'Direct', 'PMS')
    ) v(channel, label, collection) ON v.channel = f.channel
  ),
  updated AS (
    UPDATE reservations r
    SET source = l.channel, source_name = l.label, payment_collection = l.collection,
        migration_automation_paused = true
    FROM labels l
    WHERE r.id = l.id AND r.organization_id = org_id
      AND (r.source, r.source_name, r.payment_collection, r.migration_automation_paused)
          IS DISTINCT FROM (l.channel, l.label, l.collection, true)
    RETURNING r.id, r.source
  )
  UPDATE calendar_days d SET source = r.source
  FROM updated r
  WHERE d.organization_id = org_id AND d.reservation_id = r.id AND d.status = 'BOOKED'
    AND d.source IS DISTINCT FROM r.source;
END
$$;
COMMIT;
