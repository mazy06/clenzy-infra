DO $$
BEGIN
  IF current_database() <> 'baitly_demo'
      OR to_regclass('baitly_demo_bootstrap.environment') IS NULL THEN
    RAISE EXCEPTION 'Les permissions de recette exigent la base de démo isolée';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM baitly_demo_bootstrap.environment WHERE name = 'isolated-portfolio') THEN
    RAISE EXCEPTION 'Le marqueur du bac à sable est absent';
  END IF;

  INSERT INTO role_permissions (role_id, permission_id, is_active, is_default)
  SELECT r.id, p.id, true, false
  FROM roles r CROSS JOIN permissions p
  WHERE r.name = 'HOST'
    AND p.name IN ('documents:view', 'interventions:view', 'reports:view',
                   'settings:view', 'tarification:view', 'teams:view')
  ON CONFLICT (role_id, permission_id)
    DO UPDATE SET is_active = true
    WHERE role_permissions.is_active IS DISTINCT FROM true;
END
$$;
