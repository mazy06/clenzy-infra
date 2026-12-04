\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
CREATE TEMP TABLE demo_catalog ON COMMIT DROP AS
SELECT row_number() OVER ()::integer AS position, *
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(
  name text, city text, postal_code text, address text, type text, price integer,
  capacity integer, description text, first_name text, handle text, review text, rating integer, photo text
);
SELECT set_config('baitly_demo.media_origin', :'origin', true) IS NOT NULL AS origin_set \gset

DO $$
DECLARE
  org_id bigint;
  target_owner bigint;
  target_property bigint;
  request_id bigint;
  historic_id bigint;
  fixture record;
  stay record;
  media text := current_setting('baitly_demo.media_origin') || '/demo-media/';
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Ce catalogue exige la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('baitly-demo-catalog'));
  SELECT o.id, u.id INTO STRICT org_id, target_owner
  FROM organizations o JOIN users u ON u.organization_id = o.id
  WHERE o.slug = 'portfolio-demo' AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce';
  IF (SELECT count(*) FROM demo_catalog) <> 12 THEN
    RAISE EXCEPTION 'Le catalogue attend exactement douze logements';
  END IF;

  FOR fixture IN SELECT * FROM demo_catalog ORDER BY position LOOP
    SELECT p.id INTO target_property FROM properties p
    WHERE p.owner_id = target_owner AND p.organization_id = org_id AND p.name = fixture.name;
    IF NOT FOUND THEN
      INSERT INTO properties (name, address, city, country, postal_code, type, status, owner_id,
                              organization_id, bathroom_count, bedroom_count, max_guests,
                              nightly_price, booking_engine_visible, maintenance_contract, description, created_at)
      VALUES (fixture.name, fixture.address, fixture.city, 'France', fixture.postal_code,
              fixture.type, 'ACTIVE', target_owner, org_id, 1, greatest(1, fixture.capacity / 2),
              fixture.capacity, fixture.price, false, false, fixture.description, now())
      RETURNING id INTO target_property;
    ELSE
      UPDATE properties p SET description = fixture.description
      WHERE p.id = target_property AND (p.description IS NULL OR btrim(p.description) = '');
    END IF;

    IF fixture.photo !~ '^[a-z-]+$' THEN
      RAISE EXCEPTION 'Nom de visuel de logement invalide';
    END IF;
    INSERT INTO property_photos (property_id, organization_id, external_url, original_filename,
                                 content_type, file_size, data, sort_order, caption, source)
    SELECT target_property, org_id, media || 'homes/' || image.name || '.webp', image.name || '.webp',
           'image/webp', octet_length(bytes.data), bytes.data, image.rank, image.label, 'MANUAL'
    FROM (VALUES (fixture.photo, 0, 'Vue principale'),
                 (CASE WHEN fixture.photo = 'kitchen' THEN 'living' ELSE 'kitchen' END, 1, 'Espace de vie'))
         AS image(name, rank, label)
    CROSS JOIN LATERAL (SELECT pg_read_binary_file('/demo-home-media/' || image.name || '.webp') AS data) bytes
    WHERE NOT EXISTS (SELECT 1 FROM property_photos photo WHERE photo.property_id = target_property
                      AND photo.external_url = media || 'homes/' || image.name || '.webp');

    UPDATE property_photos photo
    SET data = pg_read_binary_file('/demo-home-media/' || photo.original_filename)
    WHERE photo.property_id = target_property AND photo.organization_id = org_id
      AND photo.data IS NULL AND photo.original_filename ~ '^[a-z-]+[.]webp$'
      AND photo.external_url = media || 'homes/' || photo.original_filename;
    UPDATE property_photos photo SET file_size = octet_length(photo.data)
    WHERE photo.property_id = target_property AND photo.organization_id = org_id
      AND photo.file_size IS NULL AND photo.external_url = media || 'homes/' || photo.original_filename;

    FOR stay IN
      SELECT times.label, times.first_day, times.nights,
             'DEMO-CATALOGUE-' || fixture.handle || '-' || times.label AS code
      FROM (VALUES
        ('passe', CURRENT_DATE - 14 + fixture.position % 5, 3),
        ('en-cours', CURRENT_DATE - 1 + fixture.position % 4, 2 + fixture.position % 3),
        ('a-venir', CURRENT_DATE + 8 + fixture.position % 5, 2 + fixture.position % 3)
      ) AS times(label, first_day, nights)
      WHERE fixture.position > 2 OR times.label <> 'en-cours'
    LOOP
      IF EXISTS (SELECT 1 FROM reservations r WHERE r.organization_id = org_id AND r.confirmation_code = stay.code)
         OR EXISTS (SELECT 1 FROM calendar_days d WHERE d.organization_id = org_id
                  AND d.property_id = target_property AND d.date >= stay.first_day AND d.date < stay.first_day + stay.nights
                  AND d.status IN ('BOOKED', 'BLOCKED', 'MAINTENANCE')) THEN
        CONTINUE;
      END IF;
      WITH created AS (
        INSERT INTO reservations (property_id, organization_id, guest_name, guest_count,
                                  check_in, check_out, source, status, total_price,
                                  confirmation_code, payment_collection, migration_automation_paused)
        VALUES (target_property, org_id, fixture.first_name || ' Démo', least(2, fixture.capacity),
                stay.first_day, stay.first_day + stay.nights, 'direct', 'confirmed',
                fixture.price * stay.nights, stay.code, 'PMS', true)
        RETURNING id
      )
      INSERT INTO calendar_days (organization_id, property_id, date, status, reservation_id, nightly_price, source)
      SELECT org_id, target_property, (stay.first_day + n), 'BOOKED', created.id, fixture.price, 'direct'
      FROM created CROSS JOIN generate_series(0, stay.nights - 1) n
      ON CONFLICT ON CONSTRAINT uq_calendar_days_property_date DO UPDATE
        SET status = EXCLUDED.status, reservation_id = EXCLUDED.reservation_id,
            nightly_price = EXCLUDED.nightly_price, source = EXCLUDED.source
        WHERE calendar_days.organization_id = EXCLUDED.organization_id AND calendar_days.status = 'AVAILABLE';
    END LOOP;

    SELECT r.id INTO historic_id FROM reservations r
    WHERE r.organization_id = org_id AND r.confirmation_code = 'DEMO-CATALOGUE-' || fixture.handle || '-passe';
    IF historic_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM guest_reviews review WHERE review.organization_id = org_id
      AND review.external_review_id = 'DEMO-AVIS-' || fixture.handle
    ) THEN
      INSERT INTO guest_reviews (organization_id, property_id, reservation_id, rating, review_date,
                                 is_public, language, channel_name, external_review_id, guest_name,
                                 review_text, baitly_public_author_name, baitly_public_author_avatar, created_at, updated_at)
      VALUES (org_id, target_property, historic_id, fixture.rating, CURRENT_DATE - fixture.position % 5 - 1,
              true, 'fr', 'DIRECT', 'DEMO-AVIS-' || fixture.handle, fixture.first_name || ' Démo',
              fixture.review, fixture.first_name || ' Démo', media || 'guests/' || fixture.handle || '.webp', now(), now());
    END IF;

    IF NOT EXISTS (SELECT 1 FROM service_requests sr WHERE sr.organization_id = org_id
                   AND sr.property_id = target_property AND sr.title = 'Rotation · ' || fixture.name) THEN
      INSERT INTO service_requests (organization_id, property_id, user_id, title, description,
                                    service_type, priority, status, payment_status, desired_date, created_at)
      VALUES (org_id, target_property, target_owner, 'Rotation · ' || fixture.name,
              'Vérifier le logement, renouveler le linge et préparer les prochaines arrivées.',
              'CLEANING', 'NORMAL', 'ASSIGNED', 'NOT_REQUIRED',
              CURRENT_DATE + fixture.position % 8 + interval '11 hours', now())
      RETURNING id INTO request_id;
      INSERT INTO interventions (organization_id, property_id, requestor_id, service_request_id, title,
                                 description, type, priority, status, payment_status, scheduled_date, created_at)
      VALUES (org_id, target_property, target_owner, request_id, 'Rotation · ' || fixture.name,
              'Ménage et contrôle du logement après le départ des voyageurs.',
              'CLEANING', 'NORMAL', 'PENDING', 'NOT_REQUIRED',
              CURRENT_DATE + fixture.position % 8 + interval '11 hours', now());
    END IF;

    -- La vue planning hôte affiche les demandes à valider avant la création de l’intervention.
    INSERT INTO service_requests (organization_id, property_id, user_id, title, description,
                                  service_type, priority, status, payment_status, desired_date, estimated_cost, created_at)
    SELECT org_id, target_property, target_owner, 'Contrôle avant arrivée · ' || fixture.name,
           'Vérifier la remise des clés, les équipements et le linge avant l’arrivée.',
           'CLEANING', 'NORMAL', 'AWAITING_PAYMENT', 'PENDING',
           CURRENT_DATE + 2 + fixture.position % 8 + interval '15 hours', 55, now()
    WHERE NOT EXISTS (SELECT 1 FROM service_requests sr WHERE sr.organization_id = org_id
                      AND sr.property_id = target_property AND sr.title = 'Contrôle avant arrivée · ' || fixture.name);
  END LOOP;
END
$$;
COMMIT;
