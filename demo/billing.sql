\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les factures fictives exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-billing'));

CREATE TEMP TABLE demo_billing_properties ON COMMIT DROP AS
SELECT o.id AS organization_id, u.id AS owner_id, p.id AS property_id, f.name, f.handle,
       (now() AT TIME ZONE 'Europe/Paris')::date AS today
FROM jsonb_to_recordset(:'catalog'::jsonb) AS f(name text, handle text)
JOIN organizations o ON o.slug = 'portfolio-demo'
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.name = f.name AND p.organization_id = o.id AND p.owner_id = u.id;

-- Complète les trois prestations déjà approuvées avec cinq dossiers historiques.
CREATE TEMP TABLE demo_billing_services ON COMMIT DROP AS
SELECT p.*, f.*
FROM (VALUES
  ('camille', 'SOIN', 'Détartrage et entretien de la cuisine', 'Entretien du robinet et du mousseur, nettoyage, remontage et contrôle de l’écoulement.',
   'PREVENTIVE_MAINTENANCE', 'maintenance-descaling', 96.00, 13, 'COMPLETED', 'PAID', 'PAID', 'RETRY', 'Régie des Docks'),
  ('lou', 'MENU', 'Réglage des menuiseries de la terrasse', 'Reprise de deux réglages, vérification des jeux et lubrification des rails.',
   'PREVENTIVE_MAINTENANCE', 'maintenance-preventive', 132.00, 18, 'COMPLETED', 'REFUNDED', 'PAID', 'REFUND_FULL', 'Atelier Technique Riviera'),
  ('nassim', 'VITR', 'Nettoyage des vitrages du studio', 'Nettoyage intérieur des vitrages et essuyage des huisseries entre deux séjours.',
   'WINDOW_CLEANING', 'cleaning-deep', 72.00, 17, 'AWAITING_PAYMENT', 'PENDING', 'OVERDUE', 'FAILED', 'Service Vitrage Démo'),
  ('salome', 'ELCT', 'Contrôle des prises de la mezzanine', 'Inspection des connexions, contrôle du tableau et essai de l’installation après intervention.',
   'ELECTRICAL_REPAIR', 'maintenance-electrical', 108.00, 6, 'AWAITING_PAYMENT', 'FAILED', 'SENT', 'FAILED', 'Courant des Parfums'),
  ('gabriel', 'SALA', 'Nettoyage du salon extérieur du Belvédère', 'Entretien des surfaces, rinçage du mobilier et rangement avant le mauvais temps.',
   'EXTERIOR_CLEANING', 'exterior-terrace', 90.00, 3, 'CANCELLED', 'CANCELLED', 'CANCELLED', 'CANCELLED', 'Jardin des Restanques')
) AS f(home_handle, code, title, description, service_type, item_code, gross, age,
       mission_status, payment_status, invoice_status, scenario, seller)
JOIN demo_billing_properties p ON p.handle = f.home_handle;

INSERT INTO service_requests
  (organization_id, property_id, user_id, title, description, service_type, priority,
   status, payment_status, estimated_cost, desired_date, created_at)
SELECT s.organization_id, s.property_id, s.owner_id, s.title, s.description, s.service_type, 'NORMAL',
       CASE WHEN s.mission_status = 'AWAITING_PAYMENT' THEN 'ASSIGNED' ELSE s.mission_status END,
       s.payment_status, s.gross, s.today - s.age + time '11:00', s.today - s.age - 4 + time '09:00'
FROM demo_billing_services s
WHERE NOT EXISTS (
  SELECT 1 FROM service_requests r WHERE r.organization_id = s.organization_id
    AND r.property_id = s.property_id AND r.user_id = s.owner_id AND r.title = s.title
);

INSERT INTO interventions
  (organization_id, property_id, requestor_id, service_request_id, title, description, type,
   service_item_code, priority, status, payment_status, estimated_cost, actual_cost, scheduled_date,
   completed_at, created_at)
SELECT s.organization_id, s.property_id, s.owner_id, r.id, s.title, s.description, s.service_type,
       s.item_code, 'NORMAL', s.mission_status, s.payment_status, s.gross,
       CASE WHEN s.mission_status IN ('COMPLETED','AWAITING_PAYMENT') THEN s.gross END,
       r.desired_date,
       CASE WHEN s.mission_status IN ('COMPLETED','AWAITING_PAYMENT') THEN r.desired_date + interval '2 hours' END,
       r.created_at
FROM demo_billing_services s
JOIN service_requests r ON r.organization_id = s.organization_id AND r.property_id = s.property_id
  AND r.user_id = s.owner_id AND r.title = s.title
WHERE NOT EXISTS (
  SELECT 1 FROM interventions i WHERE i.organization_id = s.organization_id AND i.service_request_id = r.id
);

CREATE TEMP TABLE demo_billing_plan ON COMMIT DROP AS
WITH booking_rows AS (
  SELECT p.*, r.id AS reservation_id, r.guest_name, r.total_price, r.check_in, r.check_out,
         r.payment_collection, period,
         CASE
           WHEN period = 'P' AND p.handle = 'jeanne' AND r.payment_collection = 'PMS' THEN 'REFUND_PART'
           WHEN period = 'P' THEN 'SINGLE'
           WHEN period = 'C' AND p.handle = 'camille' THEN 'RETRY'
           WHEN period = 'C' AND p.handle = 'nassim' THEN 'DEPOSIT'
           WHEN period = 'C' AND p.handle = 'salome' THEN 'FAILED'
           WHEN period = 'C' AND p.handle = 'alex' THEN 'PROCESSING'
           WHEN period = 'C' AND p.handle = 'lou' THEN 'UNPAID'
           WHEN period = 'C' THEN 'SINGLE'
           WHEN p.handle = 'alex' THEN 'SPLIT'
           WHEN p.handle = 'ines' THEN 'DEPOSIT'
           WHEN p.handle = 'elise' THEN 'CANCELLED'
           ELSE 'UNPAID'
         END AS scenario
  FROM demo_billing_properties p
  CROSS JOIN (VALUES ('P','-passe'),('C','-en-cours'),('A','-a-venir')) stage(period, suffix)
  JOIN LATERAL (
    SELECT r.* FROM reservations r
    WHERE r.organization_id = p.organization_id AND r.property_id = p.property_id
      AND r.migration_automation_paused AND r.status = 'confirmed' AND r.currency = 'EUR'
      AND r.total_price > 0
      AND (r.confirmation_code = 'DEMO-CATALOGUE-' || p.handle || stage.suffix
           OR stage.period = 'C' AND r.confirmation_code = CASE p.handle
              WHEN 'camille' THEN 'DEMO-PORTE-01' WHEN 'lou' THEN 'DEMO-PORTE-02' END)
    ORDER BY (r.confirmation_code LIKE 'DEMO-CATALOGUE-%') DESC, r.id LIMIT 1
  ) r ON true
), approved_services AS (
  SELECT p.*, q.provider_name, q.amount, i.id AS intervention_id, f.code, f.title, f.age, f.invoice_status, f.scenario
  FROM (VALUES
    ('LING', 'Collecte et lavage du linge des Citrons', 5, 'SENT', 'DEPOSIT'),
    ('JARD', 'Entretien d’hiver du jardin des Pins', 6, 'ISSUED', 'UNPAID'),
    ('ACCU', 'Accueil tardif au Patio des Salins', 2, 'DRAFT', 'UNPAID')
  ) AS f(code, title, age, invoice_status, scenario)
  JOIN interventions i ON i.title = f.title
  JOIN demo_billing_properties p ON p.organization_id = i.organization_id AND p.property_id = i.property_id
    AND p.owner_id = i.requestor_id
  JOIN service_quotes q ON q.organization_id = p.organization_id AND q.intervention_id = i.id
    AND q.status = 'APPROVED' AND q.currency = 'EUR'
)
SELECT b.organization_id, b.reservation_id, NULL::bigint AS intervention_id,
       'DEMO-F-' || upper(b.handle) || '-' || b.period AS number,
       b.total_price AS gross, .10::numeric AS rate, 'ACCOMMODATION' AS tax_category,
       format('Hébergement · %s · %s nuit(s) · du %s au %s', b.name, b.check_out - b.check_in,
              to_char(b.check_in, 'DD/MM/YYYY'), to_char(b.check_out, 'DD/MM/YYYY')) AS description,
       'Hébergements Escale Démo' AS seller, b.guest_name AS buyer,
       CASE b.scenario
         WHEN 'UNPAID' THEN CASE WHEN b.period = 'C' OR b.handle = 'gabriel' THEN 'OVERDUE'
                                WHEN b.handle IN ('camille','maya','malo','romain') THEN 'DRAFT' ELSE 'ISSUED' END
         WHEN 'CANCELLED' THEN 'CANCELLED'
         WHEN 'DEPOSIT' THEN 'SENT' WHEN 'FAILED' THEN 'SENT' WHEN 'PROCESSING' THEN 'ISSUED'
         ELSE 'PAID'
       END AS invoice_status,
       CASE b.scenario
         WHEN 'REFUND_PART' THEN 'PARTIALLY_REFUNDED' WHEN 'DEPOSIT' THEN 'PARTIALLY_PAID'
         WHEN 'PROCESSING' THEN 'PROCESSING' WHEN 'FAILED' THEN 'FAILED'
         WHEN 'UNPAID' THEN 'PENDING' WHEN 'CANCELLED' THEN 'PENDING' ELSE 'PAID'
       END AS payment_status,
       b.payment_collection = 'CHANNEL' AS ota,
       b.scenario, b.today,
       least(CASE WHEN b.scenario = 'UNPAID' AND
                    (b.period = 'C' OR b.handle = 'gabriel') THEN b.today - 8 ELSE b.today - 1 END,
             b.check_in - CASE WHEN b.period = 'A' THEN 14 ELSE 4 END) AS issued_on,
       CASE WHEN b.period = 'P' THEN b.check_in
            WHEN b.handle = 'lou' AND b.period = 'C' OR b.handle = 'gabriel' AND b.period = 'A' THEN b.today - 3
            ELSE greatest(b.today + 2, b.check_in - 1) END AS due_on
FROM booking_rows b
UNION ALL
SELECT s.organization_id, NULL, i.id, 'DEMO-F-SVC-' || s.code, s.gross, .20, 'STANDARD',
       s.title, s.seller, 'Hébergements Escale Démo', s.invoice_status, s.payment_status,
       false, s.scenario, s.today, s.today - s.age,
       s.today - s.age + CASE WHEN s.invoice_status = 'OVERDUE' THEN 7 ELSE 15 END
FROM demo_billing_services s
JOIN interventions i ON i.organization_id = s.organization_id AND i.property_id = s.property_id
  AND i.requestor_id = s.owner_id AND i.title = s.title
UNION ALL
SELECT s.organization_id, NULL, s.intervention_id, 'DEMO-F-SVC-' || s.code,
       s.amount, .20, 'STANDARD', s.title, s.provider_name, 'Hébergements Escale Démo',
       s.invoice_status, CASE WHEN s.scenario = 'DEPOSIT' THEN 'PARTIALLY_PAID' ELSE 'PENDING' END,
       false, s.scenario, s.today, s.today - s.age, s.today + 7
FROM approved_services s;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_billing_properties) <> 12
     OR (SELECT count(*) FROM demo_billing_plan WHERE reservation_id IS NOT NULL) <> 36
     OR (SELECT count(*) FROM demo_billing_plan WHERE intervention_id IS NOT NULL) <> 8 THEN
    RAISE EXCEPTION 'Les réservations et prestations fictives requises sont incomplètes';
  END IF;
END
$$;

-- Ne change pas le statut ou la comptabilité d'un dossier déjà pris en main.
CREATE TEMP TABLE demo_new_billing ON COMMIT DROP AS
SELECT f.* FROM demo_billing_plan f
WHERE NOT EXISTS (
  SELECT 1 FROM invoices i
  WHERE i.organization_id = f.organization_id
    AND (i.invoice_number = f.number OR
         (i.status NOT IN ('CANCELLED','CREDIT_NOTE') AND i.duplicate_of_id IS NULL
          AND (i.intervention_id = f.intervention_id OR i.reservation_id = f.reservation_id AND i.invoice_type = 'GUEST')))
);

CREATE TEMP TABLE demo_billing_events ON COMMIT DROP AS
SELECT f.organization_id, f.number, coalesce(f.reservation_id, f.intervention_id) AS source_id,
       CASE WHEN f.reservation_id IS NOT NULL THEN 'RESERVATION' ELSE 'INTERVENTION' END AS source_type,
       f.number || '-' || e.key AS ref, e.payment_type, e.status, e.amount, e.label,
       least(e.at, now() AT TIME ZONE 'Europe/Paris') AS at
FROM demo_new_billing f
CROSS JOIN LATERAL (
  SELECT 'tentative', 'CHECKOUT', CASE f.scenario WHEN 'CANCELLED' THEN 'CANCELLED'
       WHEN 'PROCESSING' THEN 'PROCESSING' ELSE 'FAILED' END,
       f.gross, 'Tentative de règlement fictive', least(f.today, f.issued_on + 1) + time '10:00'
  WHERE f.scenario IN ('RETRY','FAILED','PROCESSING','CANCELLED')
  UNION ALL
  SELECT 'acompte', 'CAPTURE', 'COMPLETED', round(f.gross * .30, 2),
         'Acompte fictif à la réservation', least(f.today, f.issued_on + 1) + time '11:00'
  WHERE f.scenario IN ('DEPOSIT','SPLIT')
  UNION ALL
  SELECT 'reglement', 'CAPTURE', 'COMPLETED',
         f.gross - CASE WHEN f.scenario = 'SPLIT' THEN round(f.gross * .30, 2) ELSE 0 END,
         CASE WHEN f.scenario = 'SPLIT' THEN 'Solde fictif après acompte' ELSE 'Règlement fictif' END,
         least(f.today, f.issued_on + CASE WHEN f.scenario = 'SPLIT' THEN 3 ELSE 2 END) + time '12:00'
  WHERE f.scenario IN ('SINGLE','RETRY','SPLIT','REFUND_PART','REFUND_FULL')
  UNION ALL
  SELECT 'remboursement', 'REFUND', 'COMPLETED',
         CASE WHEN f.scenario = 'REFUND_FULL' THEN f.gross ELSE round(f.gross * .25, 2) END,
         CASE WHEN f.scenario = 'REFUND_FULL' THEN 'Remboursement intégral fictif'
              ELSE 'Geste commercial fictif sur le séjour' END,
         least(f.today, f.issued_on + 6) + time '15:00'
  WHERE f.scenario IN ('REFUND_PART','REFUND_FULL')
) AS e(key, payment_type, status, amount, label, at)
WHERE NOT f.ota;

INSERT INTO payment_transactions
  (organization_id, source_id, source_type, amount, currency, status, payment_type,
   provider_type, transaction_ref, idempotency_key, metadata, error_message, created_at, updated_at)
SELECT e.organization_id, e.source_id, e.source_type, e.amount, 'EUR', e.status, e.payment_type,
       'STRIPE', e.ref, e.ref,
       jsonb_build_object('demo', true, 'label', e.label, 'invoice', e.number) ||
         CASE WHEN e.payment_type = 'REFUND'
              THEN jsonb_build_object('originalTransactionRef', e.number || '-reglement') ELSE '{}'::jsonb END,
       CASE WHEN e.status = 'FAILED' THEN 'Paiement refusé dans le scénario de démonstration' END,
       e.at, e.at
FROM demo_billing_events e
WHERE NOT EXISTS (SELECT 1 FROM payment_transactions t WHERE t.organization_id = e.organization_id AND t.transaction_ref = e.ref)
ON CONFLICT DO NOTHING;

INSERT INTO invoices
  (organization_id, invoice_number, invoice_date, due_date, country_code, currency,
   total_ht, total_tax, total_ttc, status, invoice_type, reservation_id, intervention_id,
   seller_name, buyer_name, legal_mentions, payment_method, paid_at, payment_transaction_id,
   created_at, updated_at)
SELECT f.organization_id, f.number, f.issued_on, f.due_on, 'FR', 'EUR',
       round(f.gross / (1 + f.rate), 2), f.gross - round(f.gross / (1 + f.rate), 2), f.gross,
       f.invoice_status, 'GUEST', f.reservation_id, f.intervention_id, f.seller, f.buyer,
       'Facture fictive de démonstration, sans valeur comptable.',
       CASE WHEN f.ota AND f.invoice_status = 'PAID' THEN 'Canal · Démo'
            WHEN tx.id IS NOT NULL THEN 'Carte simulée · Démo' END,
       CASE WHEN f.invoice_status = 'PAID' THEN coalesce(tx.created_at, f.issued_on + time '12:00') END,
       tx.id, f.issued_on + time '09:00', coalesce(tx.created_at, f.issued_on + time '09:00')
FROM demo_new_billing f
LEFT JOIN payment_transactions tx ON tx.organization_id = f.organization_id AND tx.transaction_ref =
  f.number || CASE WHEN f.scenario = 'DEPOSIT' THEN '-acompte' ELSE '-reglement' END;

UPDATE reservations r
SET payment_status = f.payment_status,
    paid_at = i.paid_at,
    channel_payment_collect = CASE WHEN f.ota AND f.payment_status = 'PAID' THEN 'ota' ELSE r.channel_payment_collect END,
    channel_payment_observed_at = CASE WHEN f.ota AND f.payment_status = 'PAID' THEN i.paid_at
                                      ELSE r.channel_payment_observed_at END
FROM demo_new_billing f JOIN invoices i ON i.organization_id = f.organization_id AND i.invoice_number = f.number
WHERE r.organization_id = f.organization_id AND r.id = f.reservation_id;

UPDATE interventions i
SET payment_status = f.payment_status, paid_at = bill.paid_at
FROM demo_new_billing f JOIN invoices bill ON bill.organization_id = f.organization_id AND bill.invoice_number = f.number
WHERE i.organization_id = f.organization_id AND i.id = f.intervention_id;

UPDATE service_quotes q
SET deposit_percent = 30, deposit_amount = tx.amount,
    deposit_paid_at = tx.created_at, deposit_transaction_ref = tx.transaction_ref
FROM demo_new_billing f
JOIN payment_transactions tx ON tx.organization_id = f.organization_id AND tx.transaction_ref = f.number || '-acompte'
WHERE f.scenario = 'DEPOSIT' AND q.organization_id = f.organization_id
  AND q.intervention_id = f.intervention_id AND q.status = 'APPROVED' AND q.deposit_paid_at IS NULL;

INSERT INTO invoices
  (organization_id, invoice_number, invoice_date, country_code, currency, total_ht, total_tax,
   total_ttc, status, invoice_type, reservation_id, intervention_id, seller_name, buyer_name,
   legal_mentions, payment_method, original_invoice_id, refund_transaction_id, created_at, updated_at)
SELECT f.organization_id, f.number || '-AV', t.created_at::date, 'FR', i.currency,
       -round(t.amount / (1 + f.rate), 2), round(t.amount / (1 + f.rate), 2) - t.amount,
       -t.amount, 'CREDIT_NOTE', i.invoice_type, i.reservation_id, i.intervention_id, i.seller_name, i.buyer_name,
       'Avoir fictif de démonstration, sans valeur comptable.', 'Remboursement simulé · Démo', i.id, t.id,
       t.created_at, t.created_at
FROM demo_billing_plan f
JOIN invoices i ON i.organization_id = f.organization_id AND i.invoice_number = f.number
JOIN payment_transactions t ON t.organization_id = f.organization_id AND t.transaction_ref = f.number || '-remboursement'
WHERE NOT EXISTS (SELECT 1 FROM invoices credit WHERE credit.refund_transaction_id = t.id);

INSERT INTO invoice_lines
  (invoice_id, line_number, description, quantity, unit_price_ht, tax_category, tax_rate,
   tax_amount, total_ht, total_ttc, created_at)
SELECT i.id, 1, CASE WHEN i.status = 'CREDIT_NOTE' THEN 'Remboursement · ' ELSE '' END || f.description,
       1, i.total_ht, f.tax_category, f.rate, i.total_tax, i.total_ht, i.total_ttc, i.created_at
FROM demo_billing_plan f
JOIN invoices i ON i.organization_id = f.organization_id AND i.invoice_number IN (f.number, f.number || '-AV')
WHERE NOT EXISTS (SELECT 1 FROM invoice_lines line WHERE line.invoice_id = i.id);

COMMIT;
