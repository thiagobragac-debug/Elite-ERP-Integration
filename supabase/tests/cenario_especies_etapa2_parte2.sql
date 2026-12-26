-- Etapa 2, parte 2: avisos de cobrança por criação (migration 20270509190000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + cenario_especies_etapa2_parte2_antes.sql + migration (os dois, se não aplicada) + este arquivo.
-- O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223. Os limites daqui são inventados para o teste.
CREATE FUNCTION pg_temp.tenta(cmd text) RETURNS text LANGUAGE plpgsql AS $t$
BEGIN EXECUTE cmd; RETURN 'aceitou'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $t$;

DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; adm uuid; gado int; atual uuid; aperta uuid; fora uuid; livre uuid; ag uuid; av uuid; ao uuid; j jsonb; n1 int; n2 int; n3 int; rel text := ''; falhas int := 0;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  SELECT p.id INTO adm FROM profiles p WHERE p.role = 'SAAS_ADMIN' ORDER BY p.id LIMIT 1;

  -- 1. respostas de antes, campo por campo, com os dados reais (só no ensaio)
  IF to_regclass('pg_temp.zz2_antes') IS NOT NULL THEN
    INSERT INTO zz(n, obt, esp) SELECT 'troca de plano igual nas contas de hoje', count(*) FILTER (WHERE public.fn_saas_calcular_troca_plano(a.conta, a.plano) = a.troca)::text, count(*)::text FROM zz2_antes a;
    INSERT INTO zz(n, obt, esp) SELECT 'há contas e planos para comparar', (count(*) > 100)::text, 'true' FROM zz2_antes;
    INSERT INTO zz(n, obt, esp) SELECT 'cancelar pacote de gado: resposta igual', pg_temp.cancelar_gado()::text, c.j::text FROM zz2_cancela c;
    INSERT INTO zz(n, obt, esp) SELECT 'e ela avisa gado e usuários', (SELECT string_agg(e->>'recurso', ',') FROM jsonb_array_elements(c.j->'excedentes') e), 'animais,usuarios' FROM zz2_cancela c;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
    INSERT INTO zz(n, obt, esp) SELECT 'uso por cliente igual', count(*) FILTER (WHERE d.usuarios = a.usuarios AND d.animais = a.animais)::text, count(*)::text FROM zz2_uso a JOIN public.saas_tenants_uso() d ON d.tenant_id = a.tenant_id;
    PERFORM set_config('request.jwt.claims', '', true);
  END IF;

  -- 2. acesso
  INSERT INTO zz(n, obt, esp) SELECT 'uma versão de ' || p.proname || ', visitante/usuário', count(*) || ' ' || bool_or(has_function_privilege('anon', p.oid, 'execute')) || ' ' || bool_or(has_function_privilege('authenticated', p.oid, 'execute')),
      '1 false ' || (p.proname = 'saas_tenants_uso')::text
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('fn_limite_da_criacao', 'fn_saas_calcular_addon', 'saas_tenants_uso') GROUP BY p.proname;
  INSERT INTO zz(n, obt, esp) VALUES ('visitante não lê o catálogo de adicionais', has_table_privilege('anon', 'public.saas_addons', 'select')::text, 'false');
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ2 à venda', 'service', 10, '{}', true);
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ2 guardado', 'service', 10, '{}', false);
  INSERT INTO saas_addons (name, type, price, metadata, is_active) VALUES ('ZZ2 antigo contratado', 'service', 10, '{}', false) RETURNING id INTO ag;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, ag, 'active');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) FILTER (WHERE name = 'ZZ2 à venda'), count(*) FILTER (WHERE name = 'ZZ2 guardado'), count(*) FILTER (WHERE name = 'ZZ2 antigo contratado') INTO n1, n2, n3 FROM saas_addons;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('usuário vê: à venda / guardado / contratado', concat_ws('/', n1, n2, n3), '1/0/1');
  INSERT INTO zz(n, obt, esp) VALUES ('usuário comum não vê o uso dos clientes', (pg_temp.tenta('SELECT * FROM public.saas_tenants_uso()') = 'aceitou')::text, 'false');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO n1 FROM saas_addons WHERE name LIKE 'ZZ2 %';
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('administrador vê os três', n1::text, '3');
  DELETE FROM saas_tenant_addons WHERE tenant_id = t;

  -- 3. criação escrita errada
  INSERT INTO zz(n, obt, esp) VALUES ('adicional de criação que não existe', (pg_temp.tenta($q$INSERT INTO saas_addons (name, type, price, metadata) VALUES ('ZZ2 erro', 'animals', 1, '{"animals":5,"criacao":"ovelhas"}')$q$) LIKE '%foreign key%')::text, 'true');

  -- 4. três cavalos e uma ovelha na conta; planos: o atual cabe, um aperta, um não inclui, um sem limite
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(s) || jsonb_build_object('id', v.id, 'nome', v.id, 'vende_por_arroba', false, 'criacao_limite', v.c))).*
    FROM especies s, (VALUES ('zz_ovino', 'ovinos_caprinos'), ('zz_equino', 'tropa')) v(id, c) WHERE s.id = 'bovino';
  SELECT s.id INTO atual FROM saas_plans s JOIN tenants k ON k.plano = s.name WHERE k.id = t;
  gado := public.fn_animais_no_rebanho(t);
  INSERT INTO saas_plans (name, price, storage_gb, animals_limit, users_limit, farms_limit) VALUES ('ZZ2 aperta', 1, 1, gado, 0, 0) RETURNING id INTO aperta;
  INSERT INTO saas_plans (name, price, storage_gb, animals_limit, users_limit, farms_limit) VALUES ('ZZ2 fora', 1, 1, gado, 0, 0) RETURNING id INTO fora;
  INSERT INTO saas_plans (name, price, storage_gb, animals_limit, users_limit, farms_limit) VALUES ('ZZ2 livre', 1, 1, gado, 0, 0) RETURNING id INTO livre;
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite, sem_limite) VALUES (atual, 'tropa', 5, false), (aperta, 'tropa', 1, false), (aperta, 'ovinos_caprinos', 9, false), (livre, 'tropa', NULL, true), (livre, 'ovinos_caprinos', NULL, true);
  INSERT INTO saas_addons (name, type, price, metadata) VALUES ('ZZ2 ovinos', 'animals', 10, '{"animals":5,"criacao":"ovinos_caprinos"}') RETURNING id INTO ao;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, ao, 'active');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    SELECT t, f, 'ZZ2P' || i, 'F', 'ATIVO', 'ZZ', 'Zz', true, 300, 300, hoje - 900, hoje, CASE i WHEN 4 THEN 'zz_ovino' ELSE 'zz_equino' END, 'corte' FROM generate_series(1, 4) i;

  INSERT INTO zz(n, obt, esp) VALUES
    ('troca que aperta a tropa: só ela é avisada', public.fn_saas_calcular_troca_plano(t, aperta)->>'excedentes', '[{"uso": 3, "nome": "Tropa", "limite": 1, "criacao": "tropa", "recurso": "animais"}]'),
    ('plano que não inclui a tropa: limite zero', public.fn_saas_calcular_troca_plano(t, fora)->>'excedentes', '[{"uso": 3, "nome": "Tropa", "limite": 0, "criacao": "tropa", "recurso": "animais"}]'),
    ('plano com a criação sem limite', public.fn_saas_calcular_troca_plano(t, livre)->>'excedentes', '[]');
  UPDATE saas_plans SET animals_limit = gado - 1 WHERE id = aperta;
  INSERT INTO zz(n, obt, esp) SELECT 'gado e tropa acima: um aviso para cada', string_agg(coalesce(e->>'nome', 'gado') || ' ' || (e->>'uso') || '/' || (e->>'limite'), ', '), format('gado %s/%s, Tropa 3/1', gado, gado - 1) FROM jsonb_array_elements(public.fn_saas_calcular_troca_plano(t, aperta)->'excedentes') e;
  UPDATE saas_plans SET animals_limit = 0 WHERE id = fora;
  INSERT INTO zz(n, obt, esp) VALUES ('plano sem limite de gado não limita nenhuma', public.fn_saas_calcular_troca_plano(t, fora)->>'excedentes', '[]');

  -- 5. cancelar adicional avisa só a criação dele
  INSERT INTO zz(n, obt, esp) VALUES ('cancelar o de ovinos', public.fn_saas_calcular_addon(t, ao, 'cancel')->>'excedentes', '[{"uso": 1, "nome": "Ovinos e caprinos", "limite": 0, "criacao": "ovinos_caprinos", "recurso": "animais"}]');
  INSERT INTO saas_addons (name, type, price, metadata) VALUES ('ZZ2 só gado', 'animals', 10, '{"animals":100}') RETURNING id INTO av;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, av, 'active');
  UPDATE saas_plans SET animals_limit = gado WHERE id = atual;
  INSERT INTO zz(n, obt, esp) VALUES ('cancelar o de gado não conta cavalo nem ovelha', public.fn_saas_calcular_addon(t, av, 'cancel')->>'excedentes', '[]');
  UPDATE saas_plans SET animals_limit = gado - 1 WHERE id = atual;
  INSERT INTO zz(n, obt, esp) VALUES ('cancelar o de gado avisa o gado, no formato de sempre', public.fn_saas_calcular_addon(t, av, 'cancel')->>'excedentes', jsonb_build_array(jsonb_build_object('recurso', 'animais', 'uso', gado, 'limite', gado - 1))::text);

  -- 6. uso por cliente no painel do administrador
  SELECT to_jsonb(x) INTO j FROM public.saas_tenants_uso() x WHERE x.tenant_id = t;
  INSERT INTO zz(n, obt, esp) VALUES ('uso por criação', j->>'criacoes', jsonb_build_object('bovinos', gado, 'tropa', 3, 'ovinos_caprinos', 1)::text), ('total continua somando tudo', j->>'animais', (gado + 4)::text);

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    -- vazio também é falha: não provaria nada
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 400) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 400); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 2 PARTE 2 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
