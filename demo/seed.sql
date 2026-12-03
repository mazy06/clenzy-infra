\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
DO $$
DECLARE
  org_id bigint;
  owner_id bigint;
  lodge_id bigint;
  service_id bigint;
  invoice_id bigint;
BEGIN
  IF current_database() <> 'baitly_demo'
      OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Ce peuplement est réservé à la base de démonstration isolée';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Le marqueur du bac à sable est absent';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('baitly-isolated-portfolio'));
  IF EXISTS (SELECT 1 FROM organizations WHERE slug = 'portfolio-demo') THEN
    RETURN;
  END IF;
  SELECT id INTO owner_id
  FROM users
  WHERE keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
    AND organization_id IS NULL AND role = 'HOST' AND status = 'ACTIVE';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Le compte fictif doit être provisionné par le PMS avant le peuplement';
  END IF;
  IF EXISTS (SELECT 1 FROM organizations WHERE type <> 'SYSTEM')
      OR EXISTS (SELECT 1 FROM users WHERE id <> owner_id AND role NOT IN ('SUPER_ADMIN', 'SUPER_MANAGER')) THEN
    RAISE EXCEPTION 'La base de démonstration contient déjà des données métier';
  END IF;

  INSERT INTO organizations (name, type, slug)
  VALUES ('Baitly Démonstration', 'INDIVIDUAL', 'portfolio-demo') RETURNING id INTO org_id;

  UPDATE users SET organization_id = org_id WHERE id = owner_id;
  INSERT INTO organization_members (organization_id, user_id, role_in_org)
  VALUES (org_id, owner_id, 'OWNER');

  INSERT INTO properties (name, address, city, country, postal_code, type, status, owner_id,
                          organization_id, bathroom_count, bedroom_count, max_guests,
                          nightly_price, booking_engine_visible, maintenance_contract, created_at)
  VALUES ('Atelier des Docks', '1 avenue fictive', 'Marseille', 'France', '13002', 'APARTMENT',
          'ACTIVE', owner_id, org_id, 1, 2, 4, 120, false, false, now())
  RETURNING id INTO lodge_id;
  INSERT INTO reservations (property_id, organization_id, guest_name, guest_count, check_in,
                            check_out, source, status, total_price, confirmation_code, payment_collection)
  VALUES (lodge_id, org_id, 'Camille Démo', 2, CURRENT_DATE, CURRENT_DATE + 3, 'direct',
          'confirmed', 360, 'DEMO-PORTE-01', 'PMS');

  INSERT INTO properties (name, address, city, country, postal_code, type, status, owner_id,
                          organization_id, bathroom_count, bedroom_count, max_guests,
                          nightly_price, booking_engine_visible, maintenance_contract, created_at)
  VALUES ('Terrasse du Port', '2 avenue fictive', 'Nice', 'France', '06300', 'APARTMENT',
          'ACTIVE', owner_id, org_id, 1, 2, 4, 145, false, false, now())
  RETURNING id INTO lodge_id;
  INSERT INTO reservations (property_id, organization_id, guest_name, guest_count, check_in,
                            check_out, source, status, total_price, confirmation_code, payment_collection)
  VALUES (lodge_id, org_id, 'Lou Démo', 2, CURRENT_DATE + 2, CURRENT_DATE + 5, 'direct',
          'confirmed', 435, 'DEMO-PORTE-02', 'PMS');

  INSERT INTO calendar_days (organization_id, property_id, date, status, reservation_id, nightly_price, source)
  SELECT org_id, r.property_id, day::date, 'BOOKED', r.id, p.nightly_price, 'direct'
  FROM reservations r JOIN properties p ON p.id = r.property_id
  CROSS JOIN LATERAL generate_series(r.check_in, r.check_out - 1, interval '1 day') day
  WHERE r.organization_id = org_id;

  INSERT INTO rate_plans (organization_id, property_id, name, type, priority, nightly_price, start_date, end_date)
  SELECT org_id, id, 'Tarif haute saison fictif', 'SEASONAL', 10, nightly_price + 25,
         CURRENT_DATE + 8, CURRENT_DATE + 35
  FROM properties WHERE organization_id = org_id;

  INSERT INTO teams (organization_id, name, intervention_type, description, created_at)
  VALUES (org_id, 'Équipe Escale', 'CLEANING', 'Équipe fictive pour la remise en état des logements.', now());

  INSERT INTO service_requests (organization_id, property_id, user_id, title, description,
                                service_type, priority, status, payment_status, desired_date, created_at)
  VALUES (org_id, lodge_id, owner_id, 'Remise en état après le départ',
          'Contrôler le logement et renouveler le linge de la terrasse.',
          'CLEANING', 'NORMAL', 'ASSIGNED', 'NOT_REQUIRED', CURRENT_DATE + interval '5 days 11 hours', now())
  RETURNING id INTO service_id;

  INSERT INTO interventions (organization_id, property_id, requestor_id, service_request_id, title,
                             description, type, priority, status, payment_status, scheduled_date, created_at)
  VALUES (org_id, lodge_id, owner_id, service_id, 'Remise en état après le départ',
          'Préparer le logement avant le prochain séjour.', 'CLEANING', 'NORMAL', 'PENDING',
          'NOT_REQUIRED', CURRENT_DATE + interval '5 days 11 hours', now());

  INSERT INTO invoices (organization_id, invoice_number, invoice_date, country_code, currency,
                        total_ht, total_tax, total_ttc, status, buyer_name, seller_name, created_at)
  VALUES (org_id, 'DEMO-FACTURE-001', CURRENT_DATE, 'FR', 'EUR',
          360.00, 0.00, 360.00, 'DRAFT', 'Camille Démo', 'Hébergements Escale', now())
  RETURNING id INTO invoice_id;

  INSERT INTO invoice_lines (invoice_id, line_number, description, quantity, unit_price_ht,
                             tax_category, tax_rate, tax_amount, total_ht, total_ttc, created_at)
  VALUES (invoice_id, 1, 'Séjour fictif · Atelier des Docks', 3, 120.00,
          'ACCOMMODATION', 0, 0, 360.00, 360.00, now());

  INSERT INTO message_templates (organization_id, name, type, subject, body, language, is_active, created_at, updated_at)
  VALUES (org_id, 'Préparer une arrivée', 'WELCOME', 'Votre séjour à {propertyName}',
          'Bonjour {guestFirstName}, votre arrivée est prévue le {checkInDate}. Ce modèle est fictif.',
          'fr', true, now(), now());

  INSERT INTO automation_rules (organization_id, name, action_type, trigger_type, enabled,
                                sort_order, trigger_offset_days, created_at, updated_at)
  VALUES (org_id, 'Rappel d’arrivée fictif', 'SEND_MESSAGE', 'CHECK_IN_DAY', false, 1, 0, now(), now());

END
$$;
\ir demo-permissions.sql
COMMIT;
