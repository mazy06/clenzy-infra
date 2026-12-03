\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';
SET LOCAL statement_timeout TO '15s';
SELECT set_config('portfolio_demo.subject', :'demo_subject', true) IS NOT NULL AS demo_subject_set \gset
DO $$
DECLARE
  subject text := current_setting('portfolio_demo.subject')::uuid::text;
  org_id bigint;
  owner_id bigint;
  lodge_id bigint;
BEGIN
  -- Serialize provisioning of this demo. Independent staging transactions use their normal locks.
  PERFORM pg_advisory_xact_lock(hashtext('baitly-portfolio-shared-demo'));

  SELECT id INTO org_id FROM organizations WHERE slug = 'portfolio-shared-demo';
  IF FOUND THEN
    IF EXISTS (
      SELECT 1
      FROM organizations o
      JOIN users u ON u.organization_id = o.id
      JOIN organization_members m ON m.organization_id = o.id AND m.user_id = u.id
      WHERE o.id = org_id AND o.name = 'Baitly Démonstration' AND o.type = 'INDIVIDUAL'
        AND u.keycloak_id = subject AND u.email = 'portfolio-demo@example.invalid'
        AND u.role = 'HOST' AND u.status = 'ACTIVE' AND m.role_in_org = 'MANAGER'
    ) THEN
      RETURN;
    END IF;
    RAISE EXCEPTION 'Slug de démo occupé par une organisation ou une identité inattendue';
  END IF;

  IF EXISTS (SELECT 1 FROM users
             WHERE keycloak_id = subject OR lower(email) = 'portfolio-demo@example.invalid') THEN
    RAISE EXCEPTION 'Identité déjà attribuée à un autre compte';
  END IF;

  INSERT INTO organizations (name, type, slug)
  VALUES ('Baitly Démonstration', 'INDIVIDUAL', 'portfolio-shared-demo') RETURNING id INTO org_id;
  PERFORM set_config('app.current_org', org_id::text, true);

  INSERT INTO users (first_name, last_name, email, email_verified, deferred_payment, role,
                     status, keycloak_id, organization_id, created_at)
  VALUES ('Visiteur', 'Démo', 'portfolio-demo@example.invalid', true, false, 'HOST', 'ACTIVE',
          subject, org_id, now()) RETURNING id INTO owner_id;
  INSERT INTO organization_members (organization_id, user_id, role_in_org)
  VALUES (org_id, owner_id, 'MANAGER');

  INSERT INTO properties (name, address, city, country, postal_code, type, status, owner_id,
                          organization_id, bathroom_count, bedroom_count, max_guests,
                          nightly_price, booking_engine_visible, created_at)
  VALUES ('Atelier des Docks', '1 avenue fictive', 'Marseille', 'France', '13002', 'APARTMENT',
          'ACTIVE', owner_id, org_id, 1, 2, 4, 120, false, now())
  RETURNING id INTO lodge_id;
  INSERT INTO reservations (property_id, organization_id, guest_name, guest_count, check_in,
                            check_out, source, status, total_price, confirmation_code)
  VALUES (lodge_id, org_id, 'Camille Démo', 2, CURRENT_DATE, CURRENT_DATE + 3, 'direct',
          'confirmed', 360, 'PORTFOLIO-SHARED-01');

  INSERT INTO properties (name, address, city, country, postal_code, type, status, owner_id,
                          organization_id, bathroom_count, bedroom_count, max_guests,
                          nightly_price, booking_engine_visible, created_at)
  VALUES ('Terrasse du Port', '2 avenue fictive', 'Nice', 'France', '06300', 'APARTMENT',
          'ACTIVE', owner_id, org_id, 1, 2, 4, 145, false, now())
  RETURNING id INTO lodge_id;
  INSERT INTO reservations (property_id, organization_id, guest_name, guest_count, check_in,
                            check_out, source, status, total_price, confirmation_code)
  VALUES (lodge_id, org_id, 'Lou Démo', 2, CURRENT_DATE + 2, CURRENT_DATE + 5, 'direct',
          'confirmed', 435, 'PORTFOLIO-SHARED-02');
END
$$;
COMMIT;
