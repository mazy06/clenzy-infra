\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path TO public, pg_catalog;

DO $$
BEGIN
  IF current_database() <> 'baitly_demo' OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les consommables fictifs exigent la base isolée de démonstration';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Marqueur de démonstration absent';
  END IF;
END
$$;
SELECT pg_advisory_xact_lock(hashtext('baitly-demo-consumables'));

CREATE TEMP TABLE demo_stock_properties ON COMMIT DROP AS
SELECT p.id AS property_id, o.id AS organization_id, u.keycloak_id AS user_id,
       greatest(0, coalesce(p.max_guests, 2) - 2) / 2 AS capacity_scale,
       row_number() OVER (ORDER BY p.name)::integer AS ordinal
FROM jsonb_to_recordset(:'catalog'::jsonb) AS fixture(name text)
JOIN organizations o ON o.slug = 'portfolio-demo'
JOIN users u ON u.organization_id = o.id AND u.keycloak_id = '37d947e2-1559-4cca-94f8-335da67528ce'
JOIN properties p ON p.organization_id = o.id AND p.owner_id = u.id AND p.name = fixture.name;

DO $$
BEGIN
  IF (SELECT count(DISTINCT property_id) FROM demo_stock_properties) <> 12 THEN
    RAISE EXCEPTION 'Les douze logements fictifs sont requis';
  END IF;
END
$$;

CREATE TEMP TABLE demo_stock_catalog ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('flat-sheet', 'Drap plat', 'LINEN', 'pièces', 3, 8, 0),
  ('fitted-sheet', 'Drap-housse', 'LINEN', 'pièces', 4, 8, 0),
  ('duvet-cover', 'Housse de couette', 'LINEN', 'pièces', 4, 8, 0),
  ('pillowcase', 'Taie d’oreiller', 'LINEN', 'pièces', 6, 12, 0),
  ('bath-towel', 'Drap de bain', 'LINEN', 'pièces', 6, 12, 0),
  ('hand-towel', 'Serviette de toilette', 'LINEN', 'pièces', 4, 10, 0),
  ('bath-mat', 'Tapis de bain', 'LINEN', 'pièces', 2, 5, 0),
  ('washcloth', 'Gant de toilette', 'LINEN', 'pièces', 3, 8, 0),
  ('kitchen-towel', 'Torchon de cuisine', 'LINEN', 'pièces', 3, 6, 0),
  ('napkins', 'Serviettes de table', 'LINEN', 'pièces', 4, 12, 0),
  ('hand-soap-300', 'Savon mains 300 ml', 'TOILETRIES', 'flacons', 2, 6, 0),
  ('shower-gel-30', 'Gel douche 30 ml', 'TOILETRIES', 'flacons', 8, 24, 2),
  ('shampoo-30', 'Shampoing 30 ml', 'TOILETRIES', 'flacons', 8, 24, 2),
  ('conditioner-30', 'Après-shampoing 30 ml', 'TOILETRIES', 'flacons', 6, 18, 1),
  ('soap-bar-20', 'Savonnette 20 g', 'TOILETRIES', 'pièces', 6, 20, 1),
  ('toilet-paper', 'Papier toilette', 'TOILETRIES', 'rouleaux', 8, 24, 2),
  ('tissues', 'Mouchoirs', 'TOILETRIES', 'boîtes', 3, 8, 0),
  ('toothbrush', 'Brosse à dents', 'TOILETRIES', 'pièces', 4, 12, 0),
  ('toothpaste', 'Dentifrice', 'TOILETRIES', 'tubes', 4, 12, 0),
  ('cotton-pads', 'Disques de coton', 'TOILETRIES', 'sachets', 2, 6, 0),
  ('cotton-swabs', 'Cotons-tiges', 'TOILETRIES', 'boîtes', 2, 6, 0),
  ('shower-cap', 'Bonnet de douche', 'TOILETRIES', 'pièces', 6, 18, 0),
  ('dish-soap-500', 'Liquide vaisselle 500 ml', 'CLEANING', 'flacons', 2, 6, 0),
  ('dishwasher-tablets', 'Pastilles lave-vaisselle', 'CLEANING', 'pastilles', 10, 30, 2),
  ('laundry-detergent-1l', 'Lessive liquide 1 L', 'CLEANING', 'bidons', 2, 6, 0),
  ('stain-remover', 'Détachant textile', 'CLEANING', 'flacons', 2, 4, 0),
  ('surface-cleaner-750', 'Nettoyant multi-surfaces 750 ml', 'CLEANING', 'flacons', 2, 6, 0),
  ('glass-cleaner-750', 'Nettoyant vitres 750 ml', 'CLEANING', 'flacons', 2, 4, 0),
  ('toilet-cleaner', 'Gel WC', 'CLEANING', 'flacons', 2, 6, 0),
  ('floor-cleaner', 'Nettoyant sols', 'CLEANING', 'bidons', 2, 5, 0),
  ('disinfectant', 'Désinfectant', 'CLEANING', 'flacons', 2, 6, 0),
  ('descaler', 'Détartrant', 'CLEANING', 'flacons', 2, 4, 0),
  ('sponges', 'Éponges', 'CLEANING', 'pièces', 3, 8, 1),
  ('microfiber-cloth', 'Chiffon microfibre', 'CLEANING', 'pièces', 4, 10, 0),
  ('cleaning-gloves', 'Gants de ménage', 'CLEANING', 'paires', 2, 5, 0),
  ('bin-bags-10', 'Sacs poubelle 10 L', 'CLEANING', 'sacs', 8, 24, 1),
  ('bin-bags-30', 'Sacs poubelle 30 L', 'CLEANING', 'sacs', 10, 30, 2),
  ('mop-refill', 'Recharge de serpillière', 'CLEANING', 'pièces', 2, 5, 0),
  ('cleaning-wipes', 'Lingettes nettoyantes', 'CLEANING', 'paquets', 2, 6, 0),
  ('coffee-capsules', 'Capsules de café', 'CONSUMABLES', 'capsules', 12, 40, 4),
  ('coffee-decaf', 'Capsules de café décaféiné', 'CONSUMABLES', 'capsules', 8, 24, 2),
  ('tea-black', 'Thé noir', 'CONSUMABLES', 'sachets', 8, 24, 2),
  ('herbal-tea', 'Tisanes', 'CONSUMABLES', 'sachets', 8, 24, 2),
  ('brown-sugar', 'Sucre roux en sachets', 'CONSUMABLES', 'sachets', 12, 40, 4),
  ('water-500', 'Eau plate 50 cl', 'CONSUMABLES', 'bouteilles', 8, 24, 2),
  ('sparkling-water', 'Eau gazeuse', 'CONSUMABLES', 'bouteilles', 4, 12, 0),
  ('apple-juice', 'Jus de pomme', 'CONSUMABLES', 'bouteilles', 4, 12, 0),
  ('milk-250', 'Lait 25 cl', 'CONSUMABLES', 'briques', 4, 12, 1),
  ('jam-portions', 'Confitures individuelles', 'CONSUMABLES', 'portions', 8, 24, 2),
  ('rusks', 'Biscottes', 'CONSUMABLES', 'paquets', 2, 6, 0),
  ('granola', 'Granola', 'CONSUMABLES', 'sachets', 4, 12, 0),
  ('biscuits', 'Biscuits d’accueil', 'CONSUMABLES', 'sachets', 8, 24, 2),
  ('fruit-compote', 'Compotes individuelles', 'CONSUMABLES', 'portions', 6, 18, 0),
  ('dark-chocolate', 'Chocolat noir', 'CONSUMABLES', 'tablettes', 3, 8, 0),
  ('cereal-bars', 'Barres de céréales', 'CONSUMABLES', 'barres', 6, 18, 0),
  ('salt-pepper', 'Sel et poivre', 'CONSUMABLES', 'lots', 2, 4, 0),
  ('olive-oil', 'Huile d’olive', 'CONSUMABLES', 'bouteilles', 2, 5, 0),
  ('pasta', 'Pâtes', 'CONSUMABLES', 'paquets', 3, 8, 0),
  ('rice', 'Riz', 'CONSUMABLES', 'paquets', 3, 8, 0),
  ('kitchen-paper', 'Essuie-tout', 'CONSUMABLES', 'rouleaux', 4, 12, 1),
  ('aluminium-foil', 'Papier aluminium', 'CONSUMABLES', 'rouleaux', 2, 5, 0),
  ('cling-film', 'Film alimentaire', 'CONSUMABLES', 'rouleaux', 2, 5, 0),
  ('freezer-bags', 'Sacs congélation', 'CONSUMABLES', 'sacs', 6, 20, 0),
  ('batteries-aa', 'Piles AA', 'CONSUMABLES', 'piles', 4, 12, 0),
  ('batteries-aaa', 'Piles AAA', 'CONSUMABLES', 'piles', 4, 12, 0),
  ('coffee-tea-kit', 'Kit café et thé', 'CONSUMABLES', 'kits', 4, 12, 0)
) AS c(catalog_key, name, category, unit, threshold, reorder_quantity, usage);

CREATE TEMP TABLE demo_stock_fixtures ON COMMIT DROP AS
WITH numbered AS (
  SELECT c.*, row_number() OVER (ORDER BY catalog_key)::integer AS position
  FROM demo_stock_catalog c
), variants AS (
  SELECT p.*, c.*,
         c.threshold + p.capacity_scale AS stock_threshold,
         (p.ordinal * 3 + c.position) % 10 AS stock_pattern
  FROM demo_stock_properties p CROSS JOIN numbered c
)
SELECT v.*,
       CASE stock_pattern
         WHEN 0 THEN 0
         WHEN 1 THEN greatest(1, stock_threshold / 2)
         WHEN 2 THEN stock_threshold
         ELSE stock_threshold + reorder_quantity / 2 + (ordinal + position) % reorder_quantity
       END AS initial_stock,
       CASE category WHEN 'LINEN' THEN 'Linge & Rotations Démo'
         WHEN 'TOILETRIES' THEN 'Accueil Pro Démo'
         WHEN 'CLEANING' THEN 'Entretien Services Démo'
         ELSE 'Épicerie Réserve Démo' END AS supplier
FROM variants v;

INSERT INTO property_stock_items (
  organization_id, property_id, name, catalog_key, category, unit, quantity, reorder_threshold,
  reorder_quantity, consumption_per_stay, supplier_name, supplier_email,
  last_restocked_at, created_at, updated_at
)
SELECT f.organization_id, f.property_id, f.name, f.catalog_key, f.category, f.unit, f.initial_stock,
       f.stock_threshold, f.reorder_quantity, f.usage,
       CASE WHEN f.stock_pattern <> 1 THEN f.supplier END,
       CASE WHEN f.stock_pattern <> 1 THEN lower(f.category) || '@approvisionnement.demo.invalid' END,
       CASE WHEN f.stock_pattern >= 3 THEN now() - (f.position % 10 + 1) * interval '1 day' END,
       now() - (f.position % 26 + 28) * interval '1 day', now()
FROM demo_stock_fixtures f
WHERE NOT EXISTS (
  SELECT 1 FROM property_stock_items s WHERE s.organization_id = f.organization_id AND s.property_id = f.property_id
    AND s.catalog_key = f.catalog_key
);

-- Deux propositions et deux commandes historiques par logement. Elles illustrent
-- le workflow natif, sans exécuter une action ni modifier la quantité reçue.
WITH candidates AS (
  SELECT f.user_id, f.stock_pattern, f.ordinal, s.*,
         row_number() OVER (PARTITION BY s.property_id, f.stock_pattern ORDER BY s.name, s.id) AS position_in_bucket
  FROM demo_stock_fixtures f
  JOIN property_stock_items s ON s.organization_id = f.organization_id AND s.property_id = f.property_id
    AND s.catalog_key = f.catalog_key
  WHERE f.stock_pattern <= 2
), samples AS (
  SELECT c.*,
         CASE WHEN stock_pattern < 2 THEN 'PENDING' ELSE 'APPLIED' END AS order_status,
         CASE WHEN stock_pattern = 1 THEN 'stock_low' ELSE 'demo_stock_order' END AS order_tool
  FROM candidates c
  WHERE (stock_pattern < 2 AND position_in_bucket = 1)
     OR (stock_pattern = 2 AND position_in_bucket <= 2)
)
INSERT INTO supervision_suggestion (
  organization_id, property_id, module_key, tool_name, title, motif, action_type,
  action_params, severity, status, org_level, created_at, expires_at, applied_at, applied_by
)
SELECT s.organization_id, s.property_id, 'ops', s.order_tool,
       CASE WHEN s.order_status = 'APPLIED' THEN 'Commande démo : ' ELSE 'Stock bas : ' END || s.name,
       CASE WHEN s.order_status = 'APPLIED'
              THEN 'Bon de commande fictif archivé. Réception à confirmer lors de la prochaine rotation.'
            WHEN s.stock_pattern = 1
              THEN 'Le seuil est atteint. Ajoutez un fournisseur dans la fiche de stock pour préparer le réassort.'
            ELSE 'Article épuisé. Proposition de réassort à valider avant la prochaine arrivée.' END,
       CASE WHEN s.stock_pattern <> 1 THEN 'LINEN_STOCK_ORDER' END,
       CASE WHEN s.order_status = 'APPLIED' THEN
         jsonb_build_object('stockItemId', s.id, 'stockOrder', jsonb_build_object(
           'name', s.name, 'catalogKey', s.catalog_key, 'quantity', s.reorder_quantity,
           'unit', s.unit, 'supplierName', s.supplier_name))::text
       ELSE jsonb_build_object('stockItemId', s.id)::text END,
       CASE WHEN s.order_status = 'APPLIED' THEN 'info' ELSE 'warning' END,
       s.order_status, false,
       now() - (s.ordinal + s.position_in_bucket) * interval '5 hours',
       now() + interval '30 days',
       CASE WHEN s.order_status = 'APPLIED' THEN now() - (s.ordinal + s.position_in_bucket - 1) * interval '5 hours' END,
       CASE WHEN s.order_status = 'APPLIED' THEN 'user:' || s.user_id END
FROM samples s
WHERE NOT EXISTS (
  SELECT 1 FROM supervision_suggestion previous
  WHERE previous.organization_id = s.organization_id AND previous.property_id = s.property_id
    AND previous.tool_name = s.order_tool AND previous.action_params::jsonb ->> 'stockItemId' = s.id::text
);

COMMIT;
