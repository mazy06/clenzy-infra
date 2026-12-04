\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
SET LOCAL lock_timeout TO '3s';

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les échanges fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-messaging'));

CREATE TEMP TABLE demo_inbox_org ON COMMIT DROP AS
SELECT o.id AS organization_id, u.id AS owner_id, u.keycloak_id AS owner_subject
FROM organizations o JOIN users u ON u.organization_id = o.id
WHERE o.slug = 'portfolio-demo' AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce';

CREATE TEMP TABLE demo_guest_threads ON COMMIT DROP AS
SELECT org.*, p.id AS property_id, f.name AS home, f.city, f.first_name, f.handle, g.id AS guest_id,
       r.id AS reservation_id, r.guest_name,
       CASE r.source WHEN 'airbnb' THEN 'AIRBNB' WHEN 'booking' THEN 'BOOKING' ELSE 'INTERNAL' END AS channel,
       scen.position AS kind, scen.topic, scen.messages,
       'demo-inbox:' || f.handle || ':' || scen.position AS external_id,
       (now() AT TIME ZONE 'Europe/Paris') - make_interval(hours => scen.age + f.ordinal::int) AS last_at,
       CASE WHEN scen.position = 3 THEN 'ARCHIVED' WHEN scen.position = 2 AND f.ordinal % 3 = 0 THEN 'CLOSED'
            ELSE 'OPEN' END AS status,
       scen.position = 1 AND f.ordinal % 3 <> 0 AS unread
FROM demo_inbox_org org
CROSS JOIN LATERAL (
  SELECT f.*, row_number() OVER (ORDER BY handle) AS ordinal
  FROM jsonb_to_recordset(:'catalog'::jsonb) AS f(name text, city text, handle text, first_name text)
) AS f
JOIN properties p ON p.name = f.name AND p.organization_id = org.organization_id AND p.owner_id = org.owner_id
CROSS JOIN (VALUES
  (1,  1, 'Préparer l’arrivée', ARRAY[
    'Bonjour, nous préparons notre arrivée à {home}. Si nous prenons du retard, pourrons-nous récupérer les clés en autonomie ?',
    'Bonjour ! Oui, une arrivée autonome est prévue. Le livret indique le point de remise des clés et l’accès au logement.',
    'Merci. Nous vous enverrons notre heure d’arrivée après le départ du train. Le livret indique-t-il aussi où laisser les bagages ?',
    'Le livret indique les options près du logement. Si vous arrivez avant 15 h, dites-le nous pour que l’équipe confirme ce qui est possible.',
    'Parfait. Nous partirons en direction de {city} vers 17 h et nous vous préviendrons à l’arrivée.'
  ]),
  (2, 34, 'Séjour et bonnes adresses', ARRAY[
    'Bonjour, l’installation à {home} s’est bien passée. Pourriez-vous nous rappeler où trouver le Wi-Fi et de quoi faire quelques courses ?',
    'Le réseau et le mot de passe sont à la rubrique Wi-Fi du livret. L’onglet Quartier présente aussi deux bonnes adresses autour de {city}.',
    'Nous avons trouvé le réseau, tout fonctionne. L’une des adresses nous tente pour demain matin.',
    'Très bien. Pensez à vérifier les horaires auprès du lieu avant de partir, et écrivez-nous ici si vous avez besoin d’autre chose.'
  ]),
  (3, 380, 'Départ et retour de séjour', ARRAY[
    'Bonjour, nous quittons {home} demain. Faut-il déposer les clés à un endroit précis ?',
    'Le départ se fait avant 11 h. Replacez la clé dans le boîtier indiqué dans le livret et vérifiez les fenêtres en quittant le logement.',
    'C’est fait. Nous avons aussi trié les emballages. Merci pour les bonnes adresses autour de {city}.',
    'Merci d’avoir pris le temps de nous le signaler. L’équipe a bien noté le départ. Bon retour !'
  ])
) AS scen(position, age, topic, messages)
JOIN LATERAL (
  SELECT r.id, r.source, r.guest_id, r.guest_name
  FROM reservations r
  WHERE r.organization_id = org.organization_id AND r.property_id = p.id AND r.guest_id IS NOT NULL
    AND (r.confirmation_code = 'DEMO-CATALOGUE-' || f.handle ||
           (ARRAY['-a-venir','-en-cours','-passe'])[scen.position]
         OR scen.position = 2 AND r.confirmation_code = CASE f.handle
              WHEN 'camille' THEN 'DEMO-PORTE-01' WHEN 'lou' THEN 'DEMO-PORTE-02' END)
  ORDER BY (r.confirmation_code LIKE 'DEMO-CATALOGUE-%') DESC, r.id
  LIMIT 1
) r ON true
JOIN guests g ON g.id = r.guest_id AND g.organization_id = org.organization_id;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_inbox_org) <> 1
     OR (SELECT count(*) FROM demo_guest_threads) <> 36 THEN
    RAISE EXCEPTION 'Les 36 séjours fictifs du catalogue sont requis';
  END IF;
END
$$;

INSERT INTO conversations (organization_id, property_id, reservation_id, guest_id, assigned_to_keycloak_id,
                           external_conversation_id, channel, status, subject, unread,
                           message_count, last_message_at, last_message_preview, created_at, updated_at)
SELECT f.organization_id, f.property_id, f.reservation_id, f.guest_id, f.owner_subject,
       f.external_id, f.channel, f.status, f.topic || ' · ' || f.home, f.unread,
       cardinality(f.messages), f.last_at,
       replace(replace(f.messages[cardinality(f.messages)], '{home}', f.home), '{city}', f.city),
       f.last_at - (cardinality(f.messages) - 1) * interval '22 minutes', f.last_at
FROM demo_guest_threads f
WHERE NOT EXISTS (
  SELECT 1 FROM conversations c WHERE c.organization_id = f.organization_id
    AND c.external_conversation_id = f.external_id
);

INSERT INTO conversation_messages
  (conversation_id, organization_id, external_message_id, direction, channel_source,
   sender_name, sender_identifier, content, delivery_status, sent_at, read_at)
SELECT c.id, f.organization_id, f.external_id || ':' || message.position,
       CASE WHEN message.position % 2 = 1 THEN 'INBOUND' ELSE 'OUTBOUND' END, f.channel,
       CASE WHEN message.position % 2 = 1 THEN f.guest_name ELSE 'Visiteur Démo' END,
       CASE WHEN message.position % 2 = 1 THEN f.handle || '@example.invalid' ELSE f.owner_subject END,
       replace(replace(message.body, '{home}', f.home), '{city}', f.city),
       'DELIVERED', f.last_at - (cardinality(f.messages) - message.position) * interval '22 minutes',
       CASE WHEN NOT f.unread OR message.position < cardinality(f.messages) THEN f.last_at + interval '1 minute' END
FROM demo_guest_threads f JOIN conversations c
  ON c.organization_id = f.organization_id AND c.external_conversation_id = f.external_id
CROSS JOIN LATERAL unnest(f.messages) WITH ORDINALITY AS message(body, position)
WHERE NOT EXISTS (
  SELECT 1 FROM conversation_messages m WHERE m.conversation_id = c.id
    AND m.external_message_id = f.external_id || ':' || message.position
);

CREATE TEMP TABLE demo_group_threads ON COMMIT DROP AS
WITH team_cases AS (
  SELECT * FROM (VALUES
    ('escale', 'Équipe Escale', 'Contrôle des départs et remise en état', 'Vérifier la cuisine après le départ et signaler les articles de réassort utilisés.', 'Le nettoyage et la vérification des fournitures sont terminés.', 'CLEANING'),
    ('riviera', 'Ménage Riviera', 'Rotations entre deux séjours', 'Confirmer l’ordre des ménages pour que les deux premiers logements soient prêts pour les arrivées.', 'Nous avons déplacé la vérification finale pour libérer une équipe à l’heure des arrivées.', 'CLEANING'),
    ('tech', 'Maintenance & Dépannage', 'Coordination des réparations', 'Prioriser la serrure de l’entrée et la vérification de l’évacuation. Merci de noter les pièces à prévoir.', 'Les diagnostics sont préparés. Nous préviendrons si une intervention demande un second passage.', 'MAINTENANCE'),
    ('linge', 'Linge & Réassort', 'Collecte et retour des parures', 'Préparer les lots par logement et isoler les housses tachées pour un lavage séparé.', 'Les lots sont identifiés et les quantités de parures propres sont à jour.', 'GENERAL'),
    ('accueil', 'Accueil & Astreinte', 'Arrivées autonomes en soirée', 'Relire les consignes des prochaines arrivées et confirmer à qui les voyageurs écrivent en cas de retard.', 'Le relais d’astreinte est confirmé et les consignes ont été relues.', 'GENERAL'),
    ('exterieur', 'Jardins & Terrasses', 'Préparation des extérieurs', 'Inspecter les parasols et dégager les passages avant de ranger le mobilier exposé au vent.', 'Les passages sont dégagés. Le mobilier fragile a été rentré.', 'MAINTENANCE')
  ) AS t(code, name, topic, task, note, category)
), marketplace AS (
  SELECT org.*, q.id AS ref_id, 'MARKETPLACE_QUOTE' AS ref_type, q.title AS subject, 'GENERAL' AS category,
         mp.display_name AS sender_name, mp.public_ref::text AS sender_subject,
         left(mp.display_name, 100) AS first_name, ''::text AS last_name,
         'contact-' || left(mp.public_ref::text, 12) || '@prestataires.example.invalid' AS sender_email,
         q.status <> 'SENT' AS archived, q.status = 'SENT' AND q.id % 2 = 0 AS unread,
         least(now() AT TIME ZONE 'Europe/Paris', q.updated_at + interval '15 minutes') AS last_at,
         ARRAY[q.message,
               CASE q.status WHEN 'TURNED_DOWN' THEN 'Bonjour, je ne pourrai pas assurer le créneau demandé. Merci d’avoir pensé à nous.'
                    ELSE 'Bonjour, j’ai bien reçu les détails. Je regarde le créneau et le matériel à prévoir.' END,
               CASE q.status WHEN 'WITHDRAWN' THEN 'Merci pour votre retour. Nous reportons la prestation et retirons la demande.'
                    WHEN 'TURNED_DOWN' THEN 'Merci de nous avoir prévenus. Nous conserverons votre fiche pour un prochain besoin.'
                    ELSE 'Merci. Si le déplacement ou les fournitures sont facturés séparément, pouvez-vous les préciser ?' END,
               CASE q.status WHEN 'WITHDRAWN' THEN 'D’accord, la demande est close. Vous pourrez reprendre contact au printemps.'
                    WHEN 'TURNED_DOWN' THEN 'Très bien. Nous regarderons ensemble les disponibilités à ce moment-là.'
                    ELSE 'Bien noté. Le devis n’est pas encore prêt, mais je distingue bien ces postes dans mon chiffrage.' END] AS messages
  FROM demo_inbox_org org
  JOIN marketplace_quote_requests q ON q.requester_organization_id = org.organization_id AND q.requested_by_user_id = org.owner_id
  JOIN marketplace_providers mp ON mp.id = q.marketplace_provider_id AND mp.home_organization_id = org.organization_id
  WHERE q.title IN ('Photographies de l’atelier pour l’annonce','Remise en état du balcon et des bacs',
                   'Montage d’une étagère dans le duplex','Contrôle préventif des nuisibles dans la cour',
                   'Vidéo de présentation de la Maison des Pins','Séance de yoga pour les voyageurs')
), offers AS (
  SELECT org.*, i.id AS ref_id, 'SERVICE_QUOTE_INTERVENTION' AS ref_type,
         'Devis · ' || i.title AS subject, 'GENERAL' AS category,
         q.provider_name AS sender_name, mp.public_ref::text AS sender_subject,
         left(q.provider_name, 100) AS first_name, ''::text AS last_name,
         'contact-' || left(mp.public_ref::text, 12) || '@prestataires.example.invalid' AS sender_email,
         q.status IN ('REJECTED','EXPIRED') AS archived,
         q.status = 'RECEIVED' AND q.id % 2 = 1 AS unread,
         least(now() AT TIME ZONE 'Europe/Paris', q.updated_at + interval '5 minutes') AS last_at,
         ARRAY['Bonjour, pouvez-vous confirmer le périmètre et les éléments inclus pour ' || lower(i.title) || ' ?',
               q.description || ' Montant total proposé : ' || to_char(q.amount,'FM999990D00') || ' €.',
               CASE q.status WHEN 'APPROVED' THEN 'Le chiffrage est validé. Merci de confirmer votre passage dans la fiche d’intervention.'
                    WHEN 'REJECTED' THEN 'Merci pour la proposition. Nous ne retenons pas l’offre cette fois-ci.'
                    WHEN 'EXPIRED' THEN 'Nous n’avons pas pu confirmer avant la date limite. Nous reprendrons contact si la prestation doit être reprogrammée.'
                    ELSE 'Offre reçue, merci. Je vérifie le planning du logement avant de prendre une décision.' END,
               CASE q.status WHEN 'APPROVED' THEN 'Entendu. Je reprends le détail des postes dans le dossier avant le passage.'
                    WHEN 'REJECTED' THEN 'Merci de nous avoir informés. Le dossier peut être clos.'
                    WHEN 'EXPIRED' THEN 'Bien noté. Si la demande est relancée, je reverrai les dates et le montant.'
                    ELSE 'Pas de souci, le détail des deux postes reste disponible sur le devis.' END] AS messages
  FROM demo_inbox_org org
  JOIN service_quotes q ON q.organization_id = org.organization_id AND q.marketplace_request_id IS NULL
  JOIN interventions i ON i.id = q.intervention_id AND i.organization_id = org.organization_id AND i.requestor_id = org.owner_id
  JOIN marketplace_providers mp ON mp.display_name = q.provider_name AND mp.home_organization_id = org.organization_id
  JOIN service_requests s ON s.id = q.service_request_id AND s.id = i.service_request_id AND s.user_id = org.owner_id
  WHERE i.title IN ('Nettoyage approfondi de l’atelier','Remplacement du cylindre de l’entrée',
      'Collecte et lavage du linge des Citrons','Contrôle de l’évacuation de la kitchenette',
      'Entretien d’hiver du jardin des Pins','Assistance voyageur au Refuge des Cimes',
      'Dépannage d’une prise au duplex','Ménage entre deux séjours à Vence','Vérification de l’éclairage de la cour',
      'Accueil tardif au Patio des Salins','Retouches de peinture sous les arches','Collecte de linge au Belvédère')
), operations AS (
  SELECT org.*, t.id AS ref_id, scen.ref_type, t.name || ' · ' || scen.title AS subject, c.category,
         p.first_name || ' ' || p.last_name AS sender_name, u.keycloak_id AS sender_subject,
         p.first_name, p.last_name, p.code || '@equipes.example.invalid' AS sender_email,
         scen.archived, NOT scen.archived AND c.code IN ('tech','riviera','accueil') AS unread,
         (now() AT TIME ZONE 'Europe/Paris') - make_interval(hours => scen.age + t.id::integer % 6) AS last_at,
         CASE WHEN scen.archived THEN ARRAY['Bonjour, où en est le dernier dossier de ' || lower(c.topic) || ' ?',
               c.note, 'Merci. Je clos ce suivi et on repart sur un fil distinct pour les prochaines interventions.',
               'D’accord, le compte rendu reste dans ce fil.'] ELSE ARRAY['Bonjour, point d’équipe pour les prochains passages. ' || c.task,
               'Bien reçu. Je répartis le contrôle entre les membres disponibles et je reviens vers vous.',
               'Merci. Signalez ici tout décalage de créneau qui pourrait changer les consignes d’arrivée.',
               c.note, 'Merci, je fais suivre la synthèse au planning.',
               'Le suivi est à jour. Je reste joignable ici si un passage doit être déplacé.'] END AS messages
  FROM demo_inbox_org org JOIN teams t ON t.organization_id = org.organization_id AND t.personal_user_id IS NULL
  JOIN team_cases c ON c.name = t.name
  JOIN jsonb_to_recordset(:'roster'::jsonb) AS p(code text, first_name text, last_name text, team text, team_role text)
    ON p.team = c.code AND p.team_role = 'LEADER'
  JOIN users u ON u.keycloak_id = md5('baitly-demo-staff:' || p.code)::uuid::text AND u.organization_id = org.organization_id
  CROSS JOIN LATERAL (VALUES ('DEMO_TEAM_WEEK', c.topic, false, 8),
                             ('DEMO_TEAM_HANDOVER', 'Bilan de la semaine précédente', true, 210))
    AS scen(ref_type, title, archived, age)
)
SELECT * FROM marketplace UNION ALL SELECT * FROM offers UNION ALL SELECT * FROM operations;

DO $$
BEGIN
  IF (SELECT count(*) FROM demo_group_threads) <> 30 THEN
    RAISE EXCEPTION 'Les 30 devis, missions et équipes fictifs sont requis pour la messagerie';
  END IF;
END
$$;

INSERT INTO contact_threads (organization_id, subject, category, created_by_keycloak_id, reference_type,
                             reference_id, last_message_at, created_at)
SELECT g.organization_id, g.subject, g.category, g.owner_subject, g.ref_type, g.ref_id,
       g.last_at, g.last_at - (cardinality(g.messages) - 1) * interval '27 minutes'
FROM demo_group_threads g
WHERE NOT EXISTS (
  SELECT 1 FROM contact_threads t WHERE t.organization_id = g.organization_id
    AND t.reference_type = g.ref_type AND t.reference_id = g.ref_id
)
ON CONFLICT DO NOTHING;

-- Ne complète que les fils créés par la fixture, sans ajouter des participants aux fils existants.
CREATE TEMP TABLE demo_inbox_thread_ids ON COMMIT DROP AS
SELECT t.id AS thread_id, t.created_at, g.*
FROM demo_group_threads g
JOIN contact_threads t ON t.organization_id = g.organization_id AND t.reference_type = g.ref_type
  AND t.reference_id = g.ref_id AND t.subject = g.subject AND t.created_by_keycloak_id = g.owner_subject;

INSERT INTO contact_thread_participants (thread_id, keycloak_id, first_name, last_name, email,
                                        archived, last_read_at, joined_at)
SELECT g.thread_id, actor.subject, actor.first_name, actor.last_name, actor.email,
       actor.is_owner AND g.archived, CASE WHEN actor.is_owner AND g.unread THEN g.last_at - interval '1 minute'
            ELSE g.last_at + interval '1 minute' END, g.created_at
FROM demo_inbox_thread_ids g
CROSS JOIN LATERAL (VALUES
  (g.owner_subject,'Visiteur','Démo','visiteur@example.invalid',true),
  (g.sender_subject,g.first_name,g.last_name,g.sender_email,false)
) AS actor(subject, first_name, last_name, email, is_owner)
ON CONFLICT (thread_id, keycloak_id) DO NOTHING;

INSERT INTO contact_thread_participants (thread_id, keycloak_id, first_name, last_name, email,
                                        archived, last_read_at, joined_at)
SELECT g.thread_id, u.keycloak_id, roster.first_name, roster.last_name,
       roster.code || '@equipes.example.invalid', false, g.last_at, g.created_at
FROM demo_inbox_thread_ids g
JOIN team_members m ON m.team_id = g.ref_id AND m.organization_id = g.organization_id
JOIN users u ON u.id = m.user_id AND u.organization_id = g.organization_id
JOIN jsonb_to_recordset(:'roster'::jsonb) AS roster(code text, first_name text, last_name text)
  ON u.keycloak_id = md5('baitly-demo-staff:' || roster.code)::uuid::text
WHERE g.ref_type IN ('DEMO_TEAM_WEEK', 'DEMO_TEAM_HANDOVER')
ON CONFLICT (thread_id, keycloak_id) DO NOTHING;

INSERT INTO contact_messages (organization_id, thread_id, sender_keycloak_id, sender_first_name,
                              sender_last_name, sender_email, subject, message, priority, category, status,
                              provider_message_id, created_at, updated_at)
SELECT g.organization_id, g.thread_id,
       CASE WHEN m.position % 2 = 1 THEN g.owner_subject ELSE g.sender_subject END,
       CASE WHEN m.position % 2 = 1 THEN 'Visiteur' ELSE g.first_name END,
       CASE WHEN m.position % 2 = 1 THEN 'Démo' ELSE g.last_name END,
       CASE WHEN m.position % 2 = 1 THEN 'visiteur@example.invalid' ELSE g.sender_email END,
       g.subject, m.body, 'MEDIUM', g.category, 'DELIVERED',
       'demo-internal:' || g.ref_type || ':' || g.ref_id || ':' || m.position,
       g.created_at + (m.position - 1) * interval '27 minutes',
       g.created_at + (m.position - 1) * interval '27 minutes'
FROM demo_inbox_thread_ids g
CROSS JOIN LATERAL unnest(g.messages) WITH ORDINALITY AS m(body, position)
WHERE NOT EXISTS (
  SELECT 1 FROM contact_messages existing WHERE existing.thread_id = g.thread_id
    AND existing.provider_message_id = 'demo-internal:' || g.ref_type || ':' || g.ref_id || ':' || m.position
);

COMMIT;
