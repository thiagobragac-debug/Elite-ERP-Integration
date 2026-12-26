-- Etapa 3, parte 4: listas pela criação aberta (migration 20270511100000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Espécie e animais daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; a uuid; j jsonb; tudo int; gado int; ov int; rel text := ''; falhas int := 0;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO zz(n, obt, esp) SELECT 'uma versão, sem visitante, com usuário: ' || p.proname,
      count(*) || ' ' || bool_or(has_function_privilege('anon', p.oid, 'execute')) || ' ' || bool_or(has_function_privilege('authenticated', p.oid, 'execute')), '1 false true'
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('get_tratos_resumo', 'protocolos_resumo', 'sanidade_calendario_pendencias', 'sanidade_listar_filtrado') GROUP BY p.proname;

  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(s) || '{"id":"zz_ovino","nome":"zz_ovino","vende_por_arroba":false,"situacao":"lancada"}'::jsonb)).*
    FROM especies s WHERE s.id = 'bovino';
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    VALUES (t, f, 'ZZE34-1', 'F', 'ATIVO', 'ZZ', 'Zz', true, 40, 40, hoje - 400, hoje, 'zz_ovino', 'corte') RETURNING id INTO a;
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, produto, status, data_manejo)
    VALUES (t, f, a, 'ZZE34 do ovino', 'vacina', 'ZZ', 'REALIZADO', hoje);
  INSERT INTO sanidade (tenant_id, fazenda_id, titulo, tipo, produto, status, data_manejo)
    VALUES (t, f, 'ZZE34 da fazenda', 'vacina', 'ZZ', 'REALIZADO', hoje);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  -- sanidade: o do ovino só na dele; o da fazenda inteira em todas
  FOR r IN SELECT * FROM (VALUES (NULL::text, 'ZZE34 da fazenda, ZZE34 do ovino'), ('zz_ovino', 'ZZE34 da fazenda, ZZE34 do ovino'), ('bovino', 'ZZE34 da fazenda')) v(e, esp) LOOP
    j := public.sanidade_listar_filtrado(p_tenant_id => t, p_fazenda_id => f, p_termo => 'ZZE34', p_apenas_bloqueados => false, p_status => NULL, p_tipos => NULL, p_aba_protocolos => false,
      p_data_ini => NULL, p_data_fim => NULL, p_min_carencia => 0, p_hoje => hoje, p_limit => 20, p_offset => 0, p_especie => r.e);
    INSERT INTO zz(n, obt, esp) SELECT 'manejos vistos em ' || coalesce(r.e, 'todas'), string_agg(x->>'titulo', ', ' ORDER BY x->>'titulo'), r.esp FROM jsonb_array_elements(j->'rows') x;
  END LOOP;

  -- as outras três: sem espécie é igual à soma; a espécie nova não traz nada do gado
  SELECT count(*) INTO tudo FROM public.get_tratos_resumo(p_tenant_id => t, p_fazenda_id => f, p_limit => 100000);
  SELECT count(*) INTO gado FROM public.get_tratos_resumo(p_tenant_id => t, p_fazenda_id => f, p_limit => 100000, p_especie => 'bovino');
  INSERT INTO zz(n, obt, esp) VALUES ('tratos: gado é tudo', gado::text, tudo::text), ('tratos: há o que comparar', (tudo > 0)::text, 'true');
  SELECT count(*) INTO tudo FROM public.sanidade_calendario_pendencias(3650);
  SELECT count(*) FILTER (WHERE e = 'bovino'), count(*) FILTER (WHERE e = 'zz_ovino') INTO gado, ov
    FROM (VALUES ('bovino'), ('zz_ovino')) v(e) CROSS JOIN LATERAL public.sanidade_calendario_pendencias(3650, v.e);
  INSERT INTO zz(n, obt, esp) VALUES ('calendário: as duas criações somam tudo', (gado + ov)::text, tudo::text);
  INSERT INTO zz(n, obt, esp) VALUES ('protocolos: sem espécie e só gado respondem igual', (public.protocolos_resumo(f)::text = public.protocolos_resumo(f, 'bovino')::text)::text, 'true');

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    -- vazio também é falha: não provaria nada
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 3 PARTE 4 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
