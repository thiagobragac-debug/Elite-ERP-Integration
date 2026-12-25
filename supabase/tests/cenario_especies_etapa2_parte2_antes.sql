-- Foto das respostas de cobrança de TODAS as contas antes da migration 20270509190000. Só serve no ensaio, com ela ainda não aplicada:
-- BEGIN; + este arquivo + migration + cenario_especies_etapa2_parte2.sql. Precisa da desfeita do fim: mexe e devolve um plano dentro da transação.
CREATE FUNCTION pg_temp.cancelar_gado() RETURNS jsonb LANGUAGE plpgsql AS $c$
DECLARE t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a'; a uuid := '0e2a0000-0000-4000-8000-000000000001'; j jsonb; p record; novos uuid[];
BEGIN
  -- pacote de gado e usuários contratado, com o plano apertado: cancelar deixa os dois acima do limite
  SELECT s.id, s.animals_limit, s.users_limit INTO p FROM saas_plans s JOIN tenants k ON k.plano = s.name WHERE k.id = t;
  INSERT INTO saas_addons (id, name, type, price, metadata) VALUES (a, 'ZZ2 gado', 'animals', 10, '{"animals":100,"users":100}');
  INSERT INTO saas_tenant_addons (id, tenant_id, addon_id, status) VALUES (a, t, a, 'active');
  UPDATE saas_plans SET animals_limit = 1, users_limit = 1 WHERE id = p.id;
  SELECT array_agg(y.id) INTO novos FROM (SELECT x.id FROM profiles x WHERE NOT EXISTS (SELECT 1 FROM tenant_membros m WHERE m.tenant_id = t AND m.user_id = x.id) ORDER BY x.id LIMIT 2) y;
  INSERT INTO tenant_membros (tenant_id, user_id, role) SELECT t, n, 'USER' FROM unnest(novos) n;
  j := public.fn_saas_calcular_addon(t, a, 'cancel');
  UPDATE saas_plans SET animals_limit = p.animals_limit, users_limit = p.users_limit WHERE id = p.id;
  DELETE FROM tenant_membros WHERE tenant_id = t AND user_id = ANY (novos);
  DELETE FROM saas_tenant_addons WHERE id = a; DELETE FROM saas_addons WHERE id = a;
  RETURN j;
END $c$;
CREATE TEMP TABLE zz2_antes ON COMMIT DROP AS SELECT t.id conta, p.id plano, public.fn_saas_calcular_troca_plano(t.id, p.id) troca FROM public.tenants t CROSS JOIN public.saas_plans p;
CREATE TEMP TABLE zz2_cancela ON COMMIT DROP AS SELECT pg_temp.cancelar_gado() j;
SELECT set_config('request.jwt.claims', (SELECT json_build_object('sub', p.id, 'role', 'authenticated', 'aal', 'aal2')::text FROM public.profiles p WHERE p.role = 'SAAS_ADMIN' ORDER BY p.id LIMIT 1), true);
CREATE TEMP TABLE zz2_uso ON COMMIT DROP AS SELECT * FROM public.saas_tenants_uso();
SELECT set_config('request.jwt.claims', '', true);
