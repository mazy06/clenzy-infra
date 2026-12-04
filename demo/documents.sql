\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les documents fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-documents'));

CREATE TEMP TABLE demo_document_owner ON COMMIT DROP AS
SELECT o.id AS organization_id, u.id AS owner_id, u.keycloak_id AS subject
FROM organizations o JOIN users u ON u.organization_id = o.id
WHERE o.slug = 'portfolio-demo' AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce';

CREATE TEMP TABLE demo_document_homes ON COMMIT DROP AS
SELECT p.id AS property_id, o.organization_id, o.owner_id, f.handle
FROM demo_document_owner o
JOIN properties p ON p.organization_id = o.organization_id AND p.owner_id = o.owner_id
JOIN jsonb_to_recordset(:'catalog'::jsonb) AS f(name text, handle text) ON f.name = p.name;

CREATE TEMP TABLE demo_document_assets ON COMMIT DROP AS
SELECT f.* FROM jsonb_to_recordset(:'documents'::jsonb) AS f(
  code text, kind text, source_key text, filename text, file_size integer, sha256 text, amount numeric
);

CREATE TEMP TABLE demo_document_links ON COMMIT DROP AS
WITH targets AS (
  SELECT d.code, p.organization_id, p.property_id AS reference_id,
         'PROPERTY' AS reference_type, 'MANDAT_GESTION' AS document_type,
         now() - interval '20 days' AS created_at
  FROM demo_document_assets d JOIN demo_document_homes p ON p.handle = d.source_key
  WHERE d.kind = 'mandate'
  UNION ALL
  SELECT d.code, r.organization_id, r.id, 'RESERVATION', 'BON_INTERVENTION',
         least(now(), (CASE d.kind WHEN 'arrival' THEN r.check_in ELSE r.check_out END) + time '11:00')
  FROM demo_document_assets d JOIN reservations r ON r.confirmation_code = d.source_key
  JOIN demo_document_homes p ON p.property_id = r.property_id AND p.organization_id = r.organization_id
  WHERE d.kind IN ('arrival','departure')
  UNION ALL
  SELECT d.code, i.organization_id, i.id, 'INTERVENTION', 'BON_INTERVENTION',
         least(now(), coalesce(i.completed_at, i.scheduled_date, i.created_at))
  FROM demo_document_assets d JOIN invoices bill ON bill.invoice_number = d.source_key
  JOIN interventions i ON i.id = bill.intervention_id AND i.organization_id = bill.organization_id
  JOIN demo_document_homes p ON p.property_id = i.property_id AND p.organization_id = i.organization_id
    AND p.owner_id = i.requestor_id
  WHERE d.kind = 'mission' AND bill.status <> 'CREDIT_NOTE'
  UNION ALL
  SELECT d.code, t.organization_id, t.source_id, t.source_type,
         CASE d.kind WHEN 'receipt' THEN 'JUSTIFICATIF_PAIEMENT' ELSE 'JUSTIFICATIF_REMBOURSEMENT' END,
         t.created_at
  FROM demo_document_assets d JOIN payment_transactions t ON t.transaction_ref = d.source_key
  JOIN demo_document_owner o ON o.organization_id = t.organization_id
  LEFT JOIN reservations r ON t.source_type = 'RESERVATION' AND r.id = t.source_id AND r.organization_id = t.organization_id
  LEFT JOIN interventions i ON t.source_type = 'INTERVENTION' AND i.id = t.source_id
    AND i.organization_id = t.organization_id AND i.requestor_id = o.owner_id
  JOIN demo_document_homes p ON p.property_id = coalesce(r.property_id, i.property_id)
    AND p.organization_id = o.organization_id
  WHERE d.kind IN ('receipt','refund') AND t.status = 'COMPLETED' AND t.currency = 'EUR'
    AND t.payment_type = CASE d.kind WHEN 'receipt' THEN 'CAPTURE' ELSE 'REFUND' END
    AND t.amount = d.amount AND t.metadata->>'demo' = 'true'
)
SELECT t.*, a.filename, a.file_size, a.sha256
FROM targets t JOIN demo_document_assets a USING (code)
WHERE a.code ~ '^DEMO-(CONTRAT|EDL|BON|JUST)-[A-Z0-9-]+$'
  AND a.filename = lower(a.code) || '.pdf'
  AND a.file_size > 1000 AND a.sha256 ~ '^[0-9a-f]{64}$';

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_document_owner) <> 1
     OR (SELECT count(*) FROM demo_document_homes) <> 12
     OR (SELECT count(*) FROM demo_document_assets) <> 56
     OR (SELECT count(DISTINCT code) FROM demo_document_links) <> 56
     OR (SELECT count(*) FROM demo_document_links) <> 56 THEN
    RAISE EXCEPTION 'Les 56 documents doivent correspondre à un dossier fictif unique';
  END IF;
END
$$;

-- Les références préfixées DEMO servent au repérage dans l'historique.
-- Elles n'utilisent ni le compteur légal du PMS ni son flux d'envoi.
INSERT INTO document_generations
  (organization_id, document_type, reference_type, reference_id, user_id, user_email,
   file_path, file_name, file_size, status, email_to, email_status, legal_number,
   document_hash, locked, created_at)
SELECT d.organization_id, d.document_type, d.reference_type, d.reference_id, o.subject,
       'visiteur@example.invalid', 'demo-fixtures/' || d.filename, d.filename, d.file_size,
       'COMPLETED', 'visiteur@example.invalid', 'SKIPPED', d.code, d.sha256, false, d.created_at
FROM demo_document_links d JOIN demo_document_owner o USING (organization_id)
WHERE NOT EXISTS (
  SELECT 1 FROM document_generations existing WHERE existing.organization_id = d.organization_id
    AND existing.legal_number = d.code
);

COMMIT;
