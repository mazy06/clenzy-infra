\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les objets fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-connected-objects'));

CREATE TEMP TABLE demo_iot_properties ON COMMIT DROP AS
SELECT p.id AS property_id, o.id AS organization_id, u.keycloak_id AS user_id,
       p.name, p.bedroom_count, p.bathroom_count,
       row_number() OVER (ORDER BY p.name)::integer AS ordinal
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(name text)
JOIN organizations o ON o.slug = 'portfolio-demo'
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.organization_id = o.id AND p.owner_id = u.id AND p.name = fixture.name;

DO $$
BEGIN
  IF (SELECT count(DISTINCT property_id) FROM demo_iot_properties) <> 12 THEN
    RAISE EXCEPTION 'Les douze logements fictifs sont requis';
  END IF;
END
$$;

CREATE TEMP TABLE demo_iot_rooms ON COMMIT DROP AS
SELECT p.*, room.kind, room.name AS room_name, room.number
FROM demo_iot_properties p
CROSS JOIN LATERAL (
  SELECT * FROM (VALUES ('entrance', 'Entrée', 1), ('living', 'Séjour', 1), ('kitchen', 'Cuisine', 1)) core(kind, name, number)
  UNION ALL
  SELECT 'bedroom', CASE WHEN p.bedroom_count = 1 THEN 'Chambre' ELSE 'Chambre ' || n END, n
  FROM generate_series(1, coalesce(p.bedroom_count, 0)) n
  UNION ALL
  SELECT 'bathroom', CASE WHEN p.bathroom_count = 1 THEN 'Salle de bain' ELSE 'Salle de bain ' || n END, n
  FROM generate_series(1, coalesce(p.bathroom_count, 0)) n
  UNION ALL
  SELECT 'outdoor', outdoor.name, 1
  FROM (VALUES ('Terrasse du Port', 'Terrasse'), ('Le Balcon des Citrons', 'Balcon'),
               ('Maison des Pins', 'Terrasse'), ('Cour des Lavandes', 'Terrasse'),
               ('Le Patio des Salins', 'Terrasse')) outdoor(home, name)
  WHERE outdoor.home = p.name
  UNION ALL
  SELECT 'hallway', 'Palier', 1
  WHERE p.name IN ('Maison des Pins', 'Refuge des Cimes', 'Duplex de la Verrerie')
) room;

-- Instantanés fictifs uniquement : aucun identifiant d'appareil ni jeton fabricant.
INSERT INTO environment_sensors (
  organization_id, user_id, property_id, room_name, name, sensor_type, brand, status,
  online, battery_level, temperature_c, humidity, co2, contact_open, motion_detected, smoke_detected,
  last_seen_at, last_event_at, created_at, updated_at
)
SELECT r.organization_id, r.user_id, r.property_id, r.room_name, d.name, d.type,
       CASE WHEN d.type = 'TEMP_HUMIDITY' AND r.ordinal % 3 = 0 THEN 'NETATMO' ELSE 'TUYA' END,
       'ACTIVE',
       NOT (r.ordinal = 7 AND r.kind = 'bedroom' AND d.type = 'CONTACT'),
       CASE WHEN r.ordinal % 6 = 0 AND r.kind = 'entrance' AND d.type = 'CONTACT' THEN 14
            ELSE 45 + (r.ordinal * 13 + r.number * 9 + length(d.name)) % 55 END,
       CASE WHEN d.type = 'TEMP_HUMIDITY' THEN
         CASE WHEN r.kind = 'outdoor' THEN 8 ELSE 17 END + (r.ordinal + r.number) % 7 + 0.4 END,
       CASE WHEN d.type = 'TEMP_HUMIDITY' THEN
         CASE WHEN r.kind IN ('bathroom', 'outdoor') THEN 56 ELSE 39 END + (r.ordinal * 3 + r.number) % 21 END,
       CASE WHEN d.type = 'TEMP_HUMIDITY' AND r.kind = 'bedroom' AND r.ordinal % 3 = 0 THEN 515 + r.ordinal * 29 END,
       CASE WHEN d.type = 'CONTACT' THEN r.ordinal % 5 = 0 AND r.kind IN ('kitchen', 'outdoor') END,
       CASE WHEN d.type = 'MOTION' THEN r.ordinal % 7 = 0 AND r.kind = 'entrance' END,
       CASE WHEN d.type = 'SMOKE' THEN false END,
       now() - CASE WHEN r.ordinal = 7 AND r.kind = 'bedroom' AND d.type = 'CONTACT'
                    THEN interval '2 hours' ELSE (r.ordinal % 9 + 1) * interval '1 minute' END,
       now() - (r.ordinal + r.number) * interval '1 hour', now(), now()
FROM demo_iot_rooms r
JOIN (VALUES
  ('entrance', 'CONTACT', 'Contact de la porte d’entrée'),
  ('entrance', 'MOTION', 'Détecteur de présence'),
  ('living', 'SMOKE', 'Détecteur de fumée'),
  ('kitchen', 'TEMP_HUMIDITY', 'Capteur température et humidité'),
  ('kitchen', 'CONTACT', 'Contact de fenêtre'),
  ('bedroom', 'TEMP_HUMIDITY', 'Capteur de confort'),
  ('bedroom', 'CONTACT', 'Contact de fenêtre'),
  ('bathroom', 'TEMP_HUMIDITY', 'Hygromètre de ventilation'),
  ('bathroom', 'MOTION', 'Détecteur de présence pour ventilation'),
  ('outdoor', 'TEMP_HUMIDITY', 'Capteur météo extérieur'),
  ('outdoor', 'CONTACT', 'Contact de la porte-fenêtre'),
  ('hallway', 'MOTION', 'Détecteur de présence du palier'),
  ('hallway', 'SMOKE', 'Détecteur de fumée du palier')
) d(kind, type, name) ON d.kind = r.kind
WHERE NOT EXISTS (
  SELECT 1 FROM environment_sensors e
  WHERE e.organization_id = r.organization_id AND e.user_id = r.user_id
    AND e.property_id = r.property_id AND e.room_name = r.room_name AND e.name = d.name
);

INSERT INTO smart_lock_devices (
  organization_id, user_id, property_id, room_name, name, brand, status, lock_state, online,
  battery_level, last_seen_at, created_at, updated_at
)
SELECT r.organization_id, r.user_id, r.property_id, r.room_name, 'Serrure de la porte d’entrée',
       CASE WHEN r.ordinal % 3 = 0 THEN 'NUKI' ELSE 'TUYA' END, 'ACTIVE',
       CASE WHEN r.ordinal IN (4, 9) THEN 'UNLOCKED' ELSE 'LOCKED' END, r.ordinal <> 11,
       CASE WHEN r.ordinal IN (3, 10) THEN 17 ELSE 50 + r.ordinal * 3 END,
       now() - CASE WHEN r.ordinal = 11 THEN interval '3 hours' ELSE interval '3 minutes' END, now(), now()
FROM demo_iot_rooms r
WHERE r.kind = 'entrance' AND NOT EXISTS (
  SELECT 1 FROM smart_lock_devices s
  WHERE s.organization_id = r.organization_id AND s.user_id = r.user_id AND s.property_id = r.property_id
    AND s.room_name = r.room_name AND s.name = 'Serrure de la porte d’entrée'
);

INSERT INTO thermostats (
  organization_id, user_id, property_id, room_name, name, brand, status,
  current_temp_c, target_temp_c, humidity, mode, preset, last_seen_at, created_at, updated_at
)
SELECT r.organization_id, r.user_id, r.property_id, r.room_name, 'Thermostat du séjour',
       CASE WHEN r.ordinal % 2 = 0 THEN 'NETATMO' ELSE 'TUYA' END, 'ACTIVE',
       18.5 + r.ordinal % 5 * 0.6, CASE WHEN r.ordinal % 4 = 0 THEN 18 ELSE 21 END, 42 + r.ordinal % 13,
       CASE WHEN r.ordinal % 4 = 0 THEN 'eco' ELSE 'heat' END, NULL, now() - interval '4 minutes', now(), now()
FROM demo_iot_rooms r
WHERE r.kind = 'living' AND NOT EXISTS (
  SELECT 1 FROM thermostats t
  WHERE t.organization_id = r.organization_id AND t.user_id = r.user_id AND t.property_id = r.property_id
    AND t.room_name = r.room_name AND t.name = 'Thermostat du séjour'
);

INSERT INTO noise_devices (
  organization_id, user_id, property_id, room_name, name, device_type,
  status, online, last_seen_at, simulation, created_at, updated_at
)
SELECT r.organization_id, r.user_id, r.property_id, r.room_name, 'Capteur de niveau sonore',
       CASE WHEN r.ordinal % 3 = 0 THEN 'TUYA' ELSE 'MINUT' END,
       'ACTIVE', r.ordinal <> 5, now() - CASE WHEN r.ordinal = 5 THEN interval '4 hours' ELSE interval '5 minutes' END,
       true, now(), now()
FROM demo_iot_rooms r
WHERE r.kind = 'living' AND NOT EXISTS (
  SELECT 1 FROM noise_devices n
  WHERE n.organization_id = r.organization_id AND n.user_id = r.user_id AND n.property_id = r.property_id
    AND n.room_name = r.room_name AND n.name = 'Capteur de niveau sonore'
);

COMMIT;
