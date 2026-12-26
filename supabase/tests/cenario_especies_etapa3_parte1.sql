-- Etapa 3, parte 1: o que cada fazenda cria (migration 20270510100000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Espécies e limites daqui são inventados para o teste.
CREATE FUNCTION pg_temp.tenta(cmd text) RETURNS text LANGUAGE plpgsql AS $t$
BEGIN EXECUTE cmd; RETURN 'aceitou'; EXCEPTION WHEN OTHERS THEN RETURN split_part(SQLERRM, '.', 1); END $t$;

DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  f2 uuid := '787a5ea9-09ff-4602-91f2-a4868dba898e';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  eu text := json_build_object('sub', u, 'role', 'authenticated')::text;
  hoje date := public.fn_hoje(); r record; j jsonb; js json; pid uuid; b uuid; forn uuid; n int; ms numeric; msg text; novo text; marca text; tem text; rel text := ''; falhas int := 0;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  marca := 'UPDATE fazendas SET especies = %L WHERE id = ' || quote_literal(f);
  tem := 'SELECT array_to_string(especies, '','') FROM fazendas WHERE id = $1';

  -- 1. quem já é cliente fica como bovinos, e o que ele vê no limite não muda
  INSERT INTO zz(n, obt, esp) SELECT 'toda fazenda cria só bovinos', count(*) FILTER (WHERE especies <> ARRAY['bovino'])::text || '/' || (count(*) > 0), '0/true' FROM fazendas;
  INSERT INTO zz(n, obt, esp) SELECT 'só bovinos está lançado', string_agg(id || ' ' || situacao, ', '), 'bovino lancada' FROM especies;
  INSERT INTO zz(n, obt, esp) SELECT 'nenhuma conta de teste marcada', count(*)::text, '0' FROM especies_contas_de_teste;
  PERFORM set_config('request.jwt.claims', eu, true);
  INSERT INTO zz(n, obt, esp) SELECT 'a pergunta teria uma opção só', string_agg(concat_ws(' ', x->>'id', x->>'criacao', x->>'em_teste', x->>'incluida'), '; '), 'bovino bovinos false true' FROM jsonb_array_elements(public.especies_para_escolher()) x;

  -- 2. acesso
  INSERT INTO zz(n, obt, esp) SELECT 'versões, visitante e usuário: ' || p.proname, count(*) || ' ' || bool_or(has_function_privilege('anon', p.oid, 'execute')) || ' ' || bool_or(has_function_privilege('authenticated', p.oid, 'execute')),
      '1 false ' || (p.proname IN ('especies_para_escolher', 'create_initial_tenant_and_farm'))::text
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('especies_para_escolher', 'create_initial_tenant_and_farm', 'fn_especie_disponivel', 'fn_animal_ocupa_fazenda',
      'trg_fazenda_especies', 'trg_animais_marcam_fazenda', 'trg_animal_marca_fazenda') GROUP BY p.proname;
  INSERT INTO zz(n, obt, esp) VALUES ('usuário só alcança a coluna situação', concat_ws('/', has_column_privilege('authenticated', 'public.especies', 'situacao', 'update'), has_column_privilege('authenticated', 'public.especies', 'nome', 'update'),
      has_table_privilege('authenticated', 'public.especies', 'insert'), has_table_privilege('anon', 'public.especies_contas_de_teste', 'select')), 't/f/f/f');

  -- espécies de teste: nascem guardadas
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(s) || jsonb_build_object('id', v.id, 'nome', v.id, 'vende_por_arroba', false, 'criacao_limite', v.c, 'situacao', 'guardada'))).*
    FROM especies s, (VALUES ('zz_ovino', 'ovinos_caprinos'), ('zz_equino', 'tropa')) v(id, c) WHERE s.id = 'bovino';
  SELECT p.id INTO pid FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t;
  UPDATE saas_plans SET animals_limit = 100000 WHERE id = pid;
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) VALUES (pid, 'tropa', 50), (pid, 'ovinos_caprinos', 50);
  novo := $q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    VALUES ('$q$ || t || $q$', '$q$ || f || $q$', %L, 'F', %L, 'ZZ', 'Zz', true, 300, 300, '$q$ || (hoje - 900) || $q$', '$q$ || hoje || $q$', %L, 'corte')$q$;

  -- 3. guardada: ninguém escolhe, nem por fora da tela
  INSERT INTO zz(n, obt, esp) VALUES ('marcar espécie guardada', pg_temp.tenta(format(marca, '{bovino,zz_equino}')), 'A criação "zz_equino" ainda não está disponível para esta conta'),
    ('animal de espécie guardada', pg_temp.tenta(format(novo, 'ZZE3-0', 'ATIVO', 'zz_equino')), 'A criação "zz_equino" ainda não está disponível para esta conta'),
    ('marcar espécie que não existe', pg_temp.tenta(format(marca, '{bovino,zz_nada}')), 'Criação desconhecida: zz_nada'),
    ('marcar espécie vazia', pg_temp.tenta(format(marca, '{bovino,NULL}')), 'Criação desconhecida: vazia'),
    ('fazenda sem criação', pg_temp.tenta(format(marca, '{}')), 'Marque pelo menos uma criação para a fazenda ZZ FAZENDA ANALISE 1223'),
    ('lista nula', pg_temp.tenta(format(marca, NULL)), 'Marque pelo menos uma criação para a fazenda ZZ FAZENDA ANALISE 1223'),
    ('bovinos não pode ser guardado', pg_temp.tenta('UPDATE especies SET situacao = ''guardada'' WHERE id = ''bovino''') LIKE '%especies_bovino_sempre_lancado%', 'true'),
    ('situação inventada', pg_temp.tenta('UPDATE especies SET situacao = ''aberta'' WHERE id = ''zz_ovino''') LIKE '%especies_situacao_valida%', 'true');

  -- 4. em teste: só a conta marcada enxerga
  UPDATE especies SET situacao = 'em_teste' WHERE id = 'zz_equino';
  INSERT INTO zz(n, obt, esp) VALUES ('em teste, conta comum', pg_temp.tenta(format(marca, '{bovino,zz_equino}')), 'A criação "zz_equino" ainda não está disponível para esta conta');
  INSERT INTO especies_contas_de_teste (tenant_id) VALUES (t);
  INSERT INTO zz(n, obt, esp) SELECT 'em teste, conta marcada: opções', string_agg((x->>'id') || ' ' || (x->>'em_teste') || ' ' || (x->>'incluida'), '; '), 'bovino false true; zz_equino true true' FROM jsonb_array_elements(public.especies_para_escolher()) x;

  -- 5. o animal marca a fazenda sozinho
  INSERT INTO zz(n, obt, esp) VALUES ('cavalo entra em fazenda só de gado', pg_temp.tenta(format(novo, 'ZZE3-1', 'ATIVO', 'zz_equino')), 'aceitou');
  EXECUTE tem INTO msg USING f; INSERT INTO zz(n, obt, esp) VALUES ('e a fazenda passa a ter tropa', msg, 'bovino,zz_equino');
  EXECUTE tem INTO msg USING f2; INSERT INTO zz(n, obt, esp) VALUES ('a outra fazenda da conta não muda', msg, 'bovino');
  INSERT INTO zz(n, obt, esp) VALUES ('desmarcar com animal', pg_temp.tenta(format(marca, '{bovino}')), 'Não dá para desmarcar "zz_equino": a fazenda ZZ FAZENDA ANALISE 1223 ainda tem 1 animal no rebanho ou a chegar'),
    ('desmarcar bovinos com gado', pg_temp.tenta(format(marca, '{zz_equino}')) LIKE 'Não dá para desmarcar "Bovinos": % animais no rebanho ou a chegar', 'true'),
    ('repetida e fora de ordem é aceita', pg_temp.tenta(format(marca, '{zz_equino,bovino,zz_equino}')), 'aceitou');
  EXECUTE tem INTO msg USING f; INSERT INTO zz(n, obt, esp) VALUES ('e fica sem repetição, na ordem', msg, 'bovino,zz_equino');

  -- 6. quem saiu não segura a criação; quem volta marca de novo
  SELECT id INTO b FROM animais WHERE tenant_id = t AND brinco = 'ZZE3-1';
  UPDATE animais SET status = 'MORTO', baixa_tipo = 'MORTE', baixa_data = hoje, baixa_causa = 'ZZ' WHERE id = b;
  INSERT INTO zz(n, obt, esp) VALUES ('desmarcar depois da morte', pg_temp.tenta(format(marca, '{bovino}')), 'aceitou');
  PERFORM public.rpc_estornar_baixa(t, ARRAY[b], 'ZZ cenário das criações');
  EXECUTE tem INTO msg USING f; INSERT INTO zz(n, obt, esp) VALUES ('desfazer a baixa marca de novo', msg, 'bovino,zz_equino');

  -- 7. lançada: a conta não precisa estar em teste; compra a chegar e troca de fazenda também marcam
  UPDATE especies SET situacao = 'lancada' WHERE id = 'zz_ovino';
  DELETE FROM especies_contas_de_teste WHERE tenant_id = t;
  INSERT INTO zz(n, obt, esp) VALUES ('ovino comprado, a chegar', pg_temp.tenta(format(novo, 'ZZE3-2', 'A_CHEGAR', 'zz_ovino')), 'aceitou');
  EXECUTE tem INTO msg USING f; INSERT INTO zz(n, obt, esp) VALUES ('a compra já marca', msg, 'bovino,zz_equino,zz_ovino');
  -- pelo caminho real da compra, na outra fazenda, que ainda só tem gado
  SELECT id INTO forn FROM parceiros WHERE tenant_id = t ORDER BY created_at LIMIT 1;
  PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', gen_random_uuid(), 'fazenda_id', f2, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', 1, 'peso_total_kg', 40, 'valor_total', 500, 'especie_id', 'zz_ovino'),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZE3C', 'sexo', 'F', 'peso_inicial', 40, 'fazenda_id', f2, 'valor_compra', 500)));
  EXECUTE tem INTO msg USING f2; INSERT INTO zz(n, obt, esp) VALUES ('a compra registrada marca a fazenda dela', msg, 'bovino,zz_ovino');
  INSERT INTO zz(n, obt, esp) VALUES ('desmarcar com compra a chegar ou no rebanho', pg_temp.tenta(format('UPDATE fazendas SET especies = ''{bovino}'' WHERE id = %L', f2)) LIKE 'Não dá para desmarcar "zz_ovino": % ainda tem 1 animal no rebanho ou a chegar', 'true');
  UPDATE animais SET status = 'MORTO', baixa_tipo = 'MORTE', baixa_data = hoje, baixa_causa = 'ZZ' WHERE tenant_id = t AND brinco = 'ZZE3C';
  INSERT INTO zz(n, obt, esp) VALUES ('e depois dela sair', pg_temp.tenta(format('UPDATE fazendas SET especies = ''{bovino}'' WHERE id = %L', f2)), 'aceitou');
  DELETE FROM saas_plan_limites_criacao WHERE plano_id = pid AND criacao = 'ovinos_caprinos';
  INSERT INTO zz(n, obt, esp) SELECT 'lançada fora do plano aparece como não incluída', string_agg((x->>'id') || ' ' || (x->>'incluida'), '; '), 'bovino true; zz_ovino false' FROM jsonb_array_elements(public.especies_para_escolher()) x;
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) VALUES (pid, 'ovinos_caprinos', 50);
  INSERT INTO zz(n, obt, esp) VALUES ('fora do teste, a fazenda que já tem continua', pg_temp.tenta(format(novo, 'ZZE3-3', 'ATIVO', 'zz_equino')), 'aceitou');
  SELECT id INTO b FROM animais WHERE tenant_id = t AND brinco = 'ZZE3-2';
  PERFORM set_config('request.jwt.claims', '', true); -- a troca de fazenda pela tela só sai pelo romaneio; aqui interessa o gatilho
  INSERT INTO zz(n, obt, esp) VALUES ('troca de fazenda', pg_temp.tenta(format('UPDATE animais SET fazenda_id = %L WHERE id = %L', f2, b)), 'aceitou');
  EXECUTE tem INTO msg USING f2; INSERT INTO zz(n, obt, esp) VALUES ('o destino passa a ter ovinos', msg, 'bovino,zz_ovino');
  INSERT INTO zz(n, obt, esp) VALUES ('quem ocupa a fazenda', concat_ws('/', fn_animal_ocupa_fazenda('ATIVO', NULL), fn_animal_ocupa_fazenda(NULL, NULL), fn_animal_ocupa_fazenda('A_CHEGAR', NULL), fn_animal_ocupa_fazenda('EM_TRANSITO', NULL),
      fn_animal_ocupa_fazenda('VENDIDO', NULL), fn_animal_ocupa_fazenda('morto', NULL), fn_animal_ocupa_fazenda('ATIVO', now())), 't/t/t/t/f/f/f');

  -- 8. custo numa importação grande e numa atualização de peso
  EXECUTE format($q$explain (analyze, format json) INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    SELECT %L, %L, 'ZZE3-L' || i, 'F', 'ATIVO', 'ZZ', 'Zz', true, 300, 300, %L::date, %L::date, 'bovino', 'corte' FROM generate_series(1, 200) i$q$, t, f, hoje - 900, hoje) INTO js;
  SELECT (x->>'Time')::numeric, (x->>'Calls')::int INTO ms, n FROM json_array_elements(js->0->'Triggers') x WHERE x->>'Trigger Name' = 'zz_animais_marcam_fazenda';
  INSERT INTO zz(n, obt, esp) VALUES ('200 animais: uma conferência só', n::text, '1'), ('200 animais: menos de 50 ms', (ms < 50)::text, 'true');
  EXECUTE format('explain (analyze, format json) UPDATE animais SET peso_atual = 301 WHERE tenant_id = %L AND brinco LIKE ''ZZE3-L%%''', t) INTO js;
  SELECT count(*) INTO n FROM json_array_elements(js->0->'Triggers') x WHERE x->>'Trigger Name' = 'zz_animal_marca_fazenda';
  INSERT INTO zz(n, obt, esp) VALUES ('mudar o peso não confere a fazenda', n::text, '0');
  rel := format(E'\n(gatilho de entrada em 200 animais: %s ms)', round(ms, 2));
  EXECUTE format('explain (analyze, format json) UPDATE animais SET status = ''MORTO'', baixa_tipo = ''MORTE'', baixa_data = %L, baixa_causa = ''ZZ'' WHERE tenant_id = %L AND brinco LIKE ''ZZE3-L%%''', hoje, t) INTO js;
  SELECT (x->>'Time')::numeric INTO ms FROM json_array_elements(js->0->'Triggers') x WHERE x->>'Trigger Name' = 'zz_animal_marca_fazenda';
  INSERT INTO zz(n, obt, esp) VALUES ('baixa de 200 animais: menos de 50 ms', (ms < 50)::text, 'true');
  rel := rel || format(E'\n(gatilho de mudança na baixa de 200 animais: %s ms)', round(ms, 2));

  -- 9. usuário comum: não lança espécie, não se põe em teste, não mexe em outra conta; muda a dele
  PERFORM set_config('request.jwt.claims', eu, true);
  SET LOCAL ROLE authenticated;
  UPDATE especies SET situacao = 'lancada' WHERE id = 'zz_equino'; GET DIAGNOSTICS n = ROW_COUNT;
  BEGIN INSERT INTO especies_contas_de_teste (tenant_id) VALUES (t); msg := 'aceitou'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusou'; END;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('usuário não lança espécie', n::text, '0'), ('usuário não se põe em teste', msg, 'recusou');
  SET LOCAL ROLE authenticated;
  UPDATE fazendas SET especies = ARRAY['bovino', 'zz_ovino'] WHERE tenant_id <> t; GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('usuário não muda a fazenda de outra conta', n::text, '0');
  SET LOCAL ROLE authenticated;
  UPDATE fazendas SET especies = ARRAY['zz_ovino', 'bovino'] WHERE id = f2; GET DIAGNOSTICS n = ROW_COUNT;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('usuário responde pela fazenda dele', n::text, '1');

  -- 10. primeiro acesso, com e sem a resposta (por último: muda a empresa do usuário de teste)
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);
  j := public.create_initial_tenant_and_farm(p_user_id => u, p_cpf_cnpj => NULL, p_razao_social => 'ZZ E3 A', p_nome_fantasia => 'ZZ E3 A', p_telefone => '62999990000', p_farm_name => 'ZZ E3 A', p_tamanho_hectares => 10);
  EXECUTE tem INTO msg USING (j->>'farm_id')::uuid; INSERT INTO zz(n, obt, esp) VALUES ('tela de hoje, sem a resposta', msg, 'bovino');
  j := public.create_initial_tenant_and_farm(p_user_id => u, p_cpf_cnpj => NULL, p_razao_social => 'ZZ E3 B', p_nome_fantasia => 'ZZ E3 B', p_telefone => '62999990000', p_farm_name => 'ZZ E3 B', p_tamanho_hectares => 10, p_especies => ARRAY['zz_ovino']);
  EXECUTE tem INTO msg USING (j->>'farm_id')::uuid; INSERT INTO zz(n, obt, esp) VALUES ('quem só cria ovinos não fica com gado', msg, 'zz_ovino');
  INSERT INTO zz(n, obt, esp) VALUES ('primeiro acesso com espécie em teste', pg_temp.tenta(format('SELECT public.create_initial_tenant_and_farm(%L, NULL, ''ZZ'', ''ZZ'', ''62999990000'', ''ZZ'', 10, ARRAY[''zz_equino''])', u)),
    'Falha ao processar o onboarding: A criação "zz_equino" ainda não está disponível para esta conta');

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    -- vazio também é falha: não provaria nada
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 3 PARTE 1 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
