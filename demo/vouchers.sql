\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les promotions fictives exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-vouchers'));

CREATE TEMP TABLE demo_voucher_issuer ON COMMIT DROP AS
SELECT o.id AS organization_id, u.id AS user_id
FROM organizations o
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
WHERE o.slug = 'portfolio-demo';

CREATE TEMP TABLE demo_voucher_properties ON COMMIT DROP AS
SELECT p.id AS property_id, f.handle
FROM jsonb_to_recordset(:'catalog'::jsonb) AS f(name text, handle text)
CROSS JOIN demo_voucher_issuer issuer
JOIN properties p ON p.organization_id = issuer.organization_id
                 AND p.owner_id = issuer.user_id AND p.name = f.name;

CREATE TEMP TABLE demo_voucher_offers ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('BIENVENUE10', 'Première réservation directe',
   '10 % sur les nuitées dès deux nuits et 180 € de séjour. Une utilisation par voyageur.',
   'PERCENTAGE', 10, DATE '2026-11-15', DATE '2027-12-19', 2, NULL::integer, 180, 120, 1, 'ALL', 'ACTIVE', NULL::text[]),
  ('RIVIERA30', 'Escapade sur la Côte d’Azur',
   '30 € de remise dès 300 € pour trois à six nuits à Nice, Menton, Antibes ou Èze.',
   'FIXED_AMOUNT', 30, DATE '2026-12-01', DATE '2027-04-04', 3, 6, 300, 45, 1, 'BOOKING_ENGINE', 'ACTIVE', ARRAY['lou','ines','nassim','gabriel']),
  ('REFUGEVIP', 'Invitation au Refuge des Cimes',
   '50 € de remise dès 420 € pour quatre nuits ou plus via un lien de réservation.',
   'FIXED_AMOUNT', 50, DATE '2026-12-01', DATE '2027-03-20', 4, NULL, 420, 20, 1, 'DIRECT_LINK', 'ACTIVE', ARRAY['malo']),
  ('DUO2027', 'Escapades à deux',
   '12,5 % pour deux à quatre nuits, via le moteur de réservation et dans les logements sélectionnés.',
   'PERCENTAGE', 12.5, DATE '2027-01-08', DATE '2027-03-31', 2, 4, 220, 30, 1, 'BOOKING_ENGINE', 'DRAFT', ARRAY['nassim','romain','gabriel']),
  ('MER60', 'Invitation bord de mer',
   '60 € dès 500 € pour cinq à dix nuits à Cassis ou Hyères, via un lien de réservation.',
   'FIXED_AMOUNT', 60, DATE '2027-02-01', DATE '2027-06-15', 5, 10, 500, 35, 1, 'DIRECT_LINK', 'PAUSED', ARRAY['elise','alex']),
  ('NOVEMBRE15', 'Offre de novembre',
   '15 % sur les nuitées à partir de deux nuits. Cette offre a pris fin en novembre.',
   'PERCENTAGE', 15, DATE '2026-11-15', DATE '2026-11-30', 2, 7, 180, 40, 1, 'BOOKING_ENGINE', 'EXPIRED', NULL),
  ('CULTURE20', 'Escapade culturelle',
   '20 € sur les nuitées dès 250 € pour deux à quatre nuits à Marseille, Aix-en-Provence ou Arles.',
   'FIXED_AMOUNT', 20, DATE '2026-11-20', DATE '2027-03-31', 2, 4, 250, 50, 2, 'ALL', 'ACTIVE', ARRAY['camille','maya','jeanne']),
  (NULL, 'Hiver dans l’arrière-pays',
   'Remise automatique de 10 % dès trois nuits à Grasse ou Vence, sur le moteur de réservation.',
   'PERCENTAGE', 10, DATE '2026-12-01', DATE '2027-02-28', 3, 8, 240, 40, 1, 'BOOKING_ENGINE', 'ACTIVE', ARRAY['salome','romain']),
  (NULL, 'Une semaine au Refuge des Cimes',
   'Une nuit offerte pour un séjour de sept à dix nuits, appliquée par le moteur de réservation.',
   'FREE_NIGHTS', 1, DATE '2026-12-01', DATE '2027-02-28', 7, 10, 620, 12, 1, 'BOOKING_ENGINE', 'ACTIVE', ARRAY['malo']),
  (NULL, 'Séjour prolongé au printemps',
   'Remise automatique de 8 % entre sept et quatorze nuits dans tous les logements.',
   'PERCENTAGE', 8, DATE '2027-03-21', DATE '2027-06-15', 7, 14, 650, 55, 1, 'BOOKING_ENGINE', 'ACTIVE', NULL),
  (NULL, 'Avant-saison sur le littoral',
   'Remise automatique de 45 € dès 450 € pour quatre à sept nuits sur le littoral.',
   'FIXED_AMOUNT', 45, DATE '2027-05-01', DATE '2027-06-30', 4, 7, 450, 25, 1, 'BOOKING_ENGINE', 'DRAFT', ARRAY['lou','ines','nassim','elise','alex','gabriel']),
  (NULL, 'Long séjour à Arles',
   'Remise automatique de 12 % pour dix à vingt nuits aux Deux Arches, dès 850 €.',
   'PERCENTAGE', 12, DATE '2027-01-08', DATE '2027-03-20', 10, 20, 850, 10, 1, 'BOOKING_ENGINE', 'PAUSED', ARRAY['jeanne'])
) AS offer(code, name, description, discount_type, discount_value, begins, ends,
           min_nights, max_nights, min_total, max_uses, uses_per_guest, channel, status, handles);

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_voucher_issuer) <> 1
     OR (SELECT count(DISTINCT property_id) FROM demo_voucher_properties) <> 12
     OR EXISTS (
       SELECT 1 FROM demo_voucher_offers offer
       CROSS JOIN LATERAL unnest(offer.handles) target(handle)
       WHERE NOT EXISTS (SELECT 1 FROM demo_voucher_properties p WHERE p.handle = target.handle)
     ) THEN
    RAISE EXCEPTION 'Le compte et les douze logements fictifs sont requis';
  END IF;
END
$$;

-- Only attach scopes to newly created fixtures, so host edits survive a rerun.
WITH inserted AS (
  INSERT INTO booking_voucher
    (organization_id, created_by_user_id, code, name, description, type, discount_type,
     discount_value, currency, valid_from, valid_until, min_stay_nights, max_stay_nights,
     min_total_amount, max_uses_total, max_uses_per_guest, channel_scope, status)
  SELECT issuer.organization_id, issuer.user_id, f.code, f.name, f.description,
         CASE WHEN f.code IS NULL THEN 'AUTO_CAMPAIGN' ELSE 'MANUAL_CODE' END,
         f.discount_type, f.discount_value, 'EUR',
         f.begins::timestamp AT TIME ZONE 'Europe/Paris',
         ((f.ends + 1)::timestamp - interval '1 second') AT TIME ZONE 'Europe/Paris',
         f.min_nights, f.max_nights, f.min_total, f.max_uses, f.uses_per_guest, f.channel,
         CASE WHEN f.status = 'ACTIVE' AND f.ends < (now() AT TIME ZONE 'Europe/Paris')::date
              THEN 'EXPIRED' ELSE f.status END
  FROM demo_voucher_offers f CROSS JOIN demo_voucher_issuer issuer
  WHERE NOT EXISTS (
    SELECT 1 FROM booking_voucher v WHERE v.organization_id = issuer.organization_id
      AND ((f.code IS NOT NULL AND upper(v.code) = f.code)
           OR (f.code IS NULL AND v.code IS NULL AND v.name = f.name))
  )
  RETURNING id, organization_id, code, name
)
INSERT INTO voucher_property_scope (voucher_id, organization_id, property_id)
SELECT v.id, v.organization_id, p.property_id
FROM inserted v
JOIN demo_voucher_offers f ON f.name = v.name AND f.code IS NOT DISTINCT FROM v.code
JOIN demo_voucher_properties p ON p.handle = ANY(f.handles);

COMMIT;
