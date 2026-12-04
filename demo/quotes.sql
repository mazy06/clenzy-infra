\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les devis fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-quotes'));

CREATE TEMP TABLE demo_quote_properties ON COMMIT DROP AS
SELECT p.id AS property_id, o.id AS organization_id, u.id AS owner_id, catalog.handle
FROM organizations o
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.organization_id = o.id AND p.owner_id = u.id
JOIN jsonb_to_recordset(:'catalog'::jsonb) AS catalog(name text, handle text) ON catalog.name = p.name
WHERE o.slug = 'portfolio-demo';

CREATE TEMP TABLE demo_service_quotes ON COMMIT DROP AS
SELECT p.property_id, p.organization_id, p.owner_id, f.*, provider.display_name AS provider_name,
       f.unit_price * f.quantity + f.extra_price AS amount,
       (now() AT TIME ZONE 'Europe/Paris')::date AS today
FROM (VALUES
  ('camille', '01', 'cleaning-deep', 'DEEP_CLEANING', 'RECEIVED',  7, 10,  2,
   'Nettoyage approfondi de l’atelier', 'Dégraisser la cuisine ouverte et nettoyer les sanitaires avant la prochaine remise en service.',
   'Nettoyage approfondi, par heure', 3, 32.00, 'Produits et matériel', 18.00),
  ('lou', '08', 'locksmith-cylinder', 'OTHER', 'RECEIVED',  5,  8,  1,
   'Remplacement du cylindre de l’entrée', 'La clé accroche à la fermeture. Mesurer le cylindre et fournir trois clés avec le remplacement.',
   'Dépose, pose et réglage', 1, 84.00, 'Cylindre et trois clés', 62.00),
  ('ines', '17', 'laundry-bed-linen', 'OTHER', 'APPROVED',  6, 12,  8,
   'Collecte et lavage du linge des Citrons', 'Prévoir deux collectes, avec lavage des parures et retour du linge trié par chambre.',
   'Lavage et pliage des parures', 6, 16.00, 'Collecte et livraison', 28.00),
  ('nassim', '13', 'maintenance-plumbing', 'PLUMBING_REPAIR', 'RECEIVED',  6,  9,  3,
   'Contrôle de l’évacuation de la kitchenette', 'Vérifier la bonde et le siphon, traiter l’écoulement lent puis effectuer un essai d’étanchéité.',
   'Diagnostic et remise en état', 1, 68.00, 'Joints et consommables', 22.00),
  ('elise', '23', 'exterior-garden', 'GARDENING', 'APPROVED',  9, 12,  9,
   'Entretien d’hiver du jardin des Pins', 'Tailler les arbustes du chemin, ramasser les branches et évacuer les déchets verts.',
   'Entretien du jardin, par heure', 3, 45.00, 'Évacuation des végétaux', 35.00),
  ('malo', '07', 'concierge-guest-support', 'OTHER', 'RECEIVED', 10, 14,  5,
   'Assistance voyageur au Refuge des Cimes', 'Prévoir un accompagnement à distance à l’arrivée et un dépannage si les voyageurs ne trouvent pas le refuge.',
   'Assistance arrivée, par séjour', 2, 35.00, 'Préparation du parcours', 20.00),
  ('salome', '27', 'maintenance-electrical', 'ELECTRICAL_REPAIR', 'REJECTED', -5,  4, 17,
   'Dépannage d’une prise au duplex', 'Contrôler la prise de la mezzanine. La visite a été chiffrée avec une reprise du câblage, jugée trop large pour le besoin.',
   'Diagnostic électrique et reprise', 2, 65.00, 'Fournitures et déplacement', 42.00),
  ('romain', '31', 'cleaning-turnover', 'CLEANING', 'RECEIVED',  8, 14,  6,
   'Ménage entre deux séjours à Vence', 'Prévoir cuisine, chambre et salle de bain, avec remise en place des fournitures d’accueil.',
   'Ménage entre séjours, par heure', 3, 29.00, 'Kit de réassort', 12.00),
  ('maya', '38', 'maintenance-preventive', 'PREVENTIVE_MAINTENANCE', 'EXPIRED', -7, -3, 24,
   'Vérification de l’éclairage de la cour', 'Contrôler les appliques et proposer le remplacement des ampoules défectueuses. La période de validité a pris fin.',
   'Contrôle des points lumineux', 4, 20.00, 'Ampoules et petit matériel', 30.00),
  ('alex', '41', 'keys-checkin', 'OTHER', 'APPROVED',  8, 14, 10,
   'Accueil tardif au Patio des Salins', 'Assurer la remise des clés en soirée et expliquer les consignes du patio aux voyageurs.',
   'Accueil et remise des clés', 1, 55.00, 'Majoration de soirée', 20.00),
  ('jeanne', '48', 'renovation-painting', 'RESTORATION', 'REJECTED', -4,  6, 18,
   'Retouches de peinture sous les arches', 'Reprendre deux zones marquées et protéger les pierres. Le dossier a été clos après report des travaux.',
   'Préparation et peinture, par heure', 5, 43.00, 'Peinture et protections', 68.00),
  ('gabriel', '06', 'laundry-pickup', 'OTHER', 'EXPIRED', -8, -4, 25,
   'Collecte de linge au Belvédère', 'Collecter les housses et serviettes puis livrer les lots pliés à l’étage. Le devis n’a pas été confirmé avant sa date limite.',
   'Collecte et livraison', 2, 35.00, 'Tri de trois lots', 18.00)
) AS f(handle, provider_key, item_code, service_type, quote_status, desired_offset, valid_offset, age,
       title, description, main_label, quantity, unit_price, extra_label, extra_price)
JOIN demo_quote_properties p ON p.handle = f.handle
JOIN marketplace_providers provider ON provider.home_organization_id = p.organization_id
  AND provider.public_ref = md5('baitly-demo-provider:' || f.provider_key)::uuid
JOIN marketplace_provider_services offered ON offered.provider_id = provider.id AND offered.active
JOIN marketplace_service_items item ON item.id = offered.service_item_id AND item.code = f.item_code;

CREATE TEMP TABLE demo_market_quotes ON COMMIT DROP AS
SELECT p.property_id, p.organization_id, p.owner_id, f.*, provider.id AS provider_id, category.code AS category_code,
       (now() AT TIME ZONE 'Europe/Paris')::date AS today
FROM (VALUES
  ('camille', '04', 'photo-listing', 'SENT', 12, 2, 'Photographies de l’atelier pour l’annonce',
   'Pouvez-vous chiffrer une séance pour le séjour, la cuisine et les chambres ? Nous souhaitons douze photos et des versions web.', NULL::text),
  ('ines', '18', 'exterior-terrace', 'SENT', 8, 3, 'Remise en état du balcon et des bacs',
   'Chiffrer le nettoyage du balcon, la taille et la remise en place de trois bacs, avec évacuation des végétaux.', NULL),
  ('salome', '29', 'maintenance-furniture-assembly', 'SENT', 10, 1, 'Montage d’une étagère dans le duplex',
   'Prévoir le montage d’une étagère de 120 cm et le prix des fixations compatibles avec le mur.', NULL),
  ('maya', '39', 'pest-inspection', 'SENT', 6, 2, 'Contrôle préventif des nuisibles dans la cour',
   'J’aimerais un devis pour une inspection de la cuisine et de la cour, avec compte rendu et sans traitement lors de la visite.', NULL),
  ('elise', '24', 'photo-video', 'WITHDRAWN', -5, 18, 'Vidéo de présentation de la Maison des Pins',
   'Réaliser une courte vidéo du jardin et des pièces de vie, avec un montage vertical pour l’annonce.', 'La séance est reportée au printemps.'),
  ('romain', '35', 'wellness-yoga', 'TURNED_DOWN', -2, 12, 'Séance de yoga pour les voyageurs',
   'Confirmer un tarif pour une séance privée d’une heure à quatre personnes, avec tapis fournis.', 'Le créneau demandé ne correspond pas aux disponibilités.')
) AS f(handle, provider_key, item_code, quote_status, desired_offset, age, title, description, reason)
JOIN demo_quote_properties p ON p.handle = f.handle
JOIN marketplace_providers provider ON provider.home_organization_id = p.organization_id
  AND provider.public_ref = md5('baitly-demo-provider:' || f.provider_key)::uuid
JOIN marketplace_provider_services offered ON offered.provider_id = provider.id AND offered.active
JOIN marketplace_service_items item ON item.id = offered.service_item_id AND item.code = f.item_code
JOIN marketplace_service_categories category ON category.id = item.category_id;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_quote_properties) <> 12
     OR (SELECT count(*) FROM demo_service_quotes) <> 12
     OR (SELECT count(DISTINCT property_id) FROM demo_service_quotes) <> 12
     OR (SELECT count(*) FROM demo_market_quotes) <> 6 THEN
    RAISE EXCEPTION 'Les douze logements et les offres du catalogue fictif sont requis';
  END IF;
END
$$;

INSERT INTO service_requests
  (organization_id, property_id, user_id, title, description, service_type, priority,
   status, payment_status, estimated_cost, desired_date, created_at)
SELECT f.organization_id, f.property_id, f.owner_id, f.title, f.description, f.service_type, 'NORMAL',
       CASE f.quote_status WHEN 'APPROVED' THEN 'ASSIGNED' WHEN 'REJECTED' THEN 'REJECTED'
           WHEN 'EXPIRED' THEN 'CANCELLED' ELSE 'PENDING' END,
       'NOT_REQUIRED', CASE WHEN f.quote_status = 'APPROVED' THEN f.amount END,
       (f.today + f.desired_offset) + time '11:00', now() - f.age * interval '1 day'
FROM demo_service_quotes f
WHERE NOT EXISTS (
  SELECT 1 FROM service_requests s WHERE s.organization_id = f.organization_id
    AND s.property_id = f.property_id AND s.user_id = f.owner_id AND s.title = f.title
);

INSERT INTO interventions
  (organization_id, property_id, requestor_id, service_request_id, title, description, type,
   service_item_code, priority, status, payment_status, estimated_cost, scheduled_date, created_at)
SELECT f.organization_id, f.property_id, f.owner_id, s.id, f.title, f.description, f.service_type,
       f.item_code, 'NORMAL', CASE WHEN f.quote_status IN ('EXPIRED','REJECTED') THEN 'CANCELLED' ELSE 'PENDING' END,
       'NOT_REQUIRED', CASE WHEN f.quote_status = 'APPROVED' THEN f.amount END,
       s.desired_date, s.created_at
FROM demo_service_quotes f
JOIN service_requests s ON s.organization_id = f.organization_id AND s.property_id = f.property_id
  AND s.user_id = f.owner_id AND s.title = f.title
WHERE NOT EXISTS (
  SELECT 1 FROM interventions i WHERE i.organization_id = f.organization_id AND i.service_request_id = s.id
);

INSERT INTO service_quotes
  (organization_id, property_id, service_request_id, intervention_id, provider_name, amount,
   currency, valid_until, earliest_start_date, description, status, approved_by, approved_at, lines,
   created_at, updated_at)
SELECT f.organization_id, f.property_id, s.id, i.id, f.provider_name, f.amount, 'EUR',
       f.today + f.valid_offset, s.desired_date::date, f.description, f.quote_status,
       CASE WHEN f.quote_status = 'APPROVED' THEN 'Visiteur Démo' END,
       CASE WHEN f.quote_status = 'APPROVED' THEN now() - (f.age - 4) * interval '1 day' END,
       jsonb_build_array(
         jsonb_build_object('label', f.main_label, 'quantity', f.quantity, 'unitPrice', f.unit_price,
                            'interventionType', f.item_code),
         jsonb_build_object('label', f.extra_label, 'quantity', 1, 'unitPrice', f.extra_price)
       )::text,
       s.created_at + interval '1 day', least(now(), s.created_at + interval '4 days')
FROM demo_service_quotes f
JOIN service_requests s ON s.organization_id = f.organization_id AND s.property_id = f.property_id
  AND s.user_id = f.owner_id AND s.title = f.title
JOIN interventions i ON i.organization_id = f.organization_id AND i.service_request_id = s.id AND i.title = f.title
WHERE NOT EXISTS (
  SELECT 1 FROM service_quotes q WHERE q.organization_id = f.organization_id AND q.intervention_id = i.id
    AND (q.provider_name = f.provider_name OR f.quote_status = 'APPROVED' AND q.status = 'APPROVED')
);

INSERT INTO marketplace_quote_requests
  (marketplace_provider_id, requester_organization_id, requested_by_user_id, property_id,
   category_code, service_item_code, title, message, desired_date, status, decided_at, decision_reason,
   created_at, updated_at, discussion_published_status)
SELECT f.provider_id, f.organization_id, f.owner_id, f.property_id, f.category_code, f.item_code,
       f.title, f.description, f.today + f.desired_offset, f.quote_status,
       CASE WHEN f.quote_status <> 'SENT' THEN now() - (f.age - 4) * interval '1 day' END, f.reason,
       now() - f.age * interval '1 day',
       now() - (f.age - CASE WHEN f.quote_status <> 'SENT' THEN 4 ELSE 0 END) * interval '1 day',
       f.quote_status
FROM demo_market_quotes f
WHERE NOT EXISTS (
  SELECT 1 FROM marketplace_quote_requests r WHERE r.requester_organization_id = f.organization_id
    AND r.property_id = f.property_id AND r.marketplace_provider_id = f.provider_id
    AND r.requested_by_user_id = f.owner_id AND r.title = f.title
);

COMMIT;
