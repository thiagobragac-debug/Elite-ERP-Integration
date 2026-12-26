-- Etapa 2, parte 1: limite de animais por criação (migration 20270509180000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + cenario_especies_etapa2_parte1_antes.sql + migration (os dois, se não aplicada) + este arquivo.
-- O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223. Os limites daqui são inventados para o teste.
CREATE FUNCTION pg_temp.tenta(cmd text) RETURNS text LANGUAGE plpgsql AS $t$
BEGIN EXECUTE cmd; RETURN 'aceitou'; EXCEPTION WHEN OTHERS THEN RETURN split_part(SQLERRM, '.', 1); END $t$;

DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; j jsonb; plano text; pid uuid; gado int; forn uuid; ad uuid; b uuid; e uuid; x uuid; msg text; novo text; rel text := ''; falhas int := 0;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;

  -- 1. todas as contas, antes e depois, com os dados reais (só no ensaio)
  IF to_regclass('pg_temp.zz_antes') IS NOT NULL THEN
    FOR r IN SELECT DISTINCT ON (a.id) a.*, p.id AS pessoa FROM zz_antes a LEFT JOIN public.profiles p ON p.tenant_id = a.id ORDER BY a.id, p.id LOOP
      PERFORM set_config('request.jwt.claims', '', true);
      j := public.fn_animais_vagas(r.id);
      INSERT INTO zz(n, obt, esp) VALUES ('vagas iguais: ' || r.id, (CASE WHEN j ? 'limite' THEN jsonb_build_object('limite', j->'limite', 'usados', j->'usados', 'vagas', j->'vagas') ELSE j END)::text,
        (CASE WHEN r.vagas ? 'limite' THEN r.vagas || jsonb_build_object('vagas', greatest((r.vagas->>'limite')::int + r.tol - r.usados, 0)) ELSE r.vagas END)::text);
      INSERT INTO zz(n, obt, esp) VALUES ('usados iguais: ' || r.id, public.fn_animais_na_criacao(r.id, 'bovinos')::text, r.usados::text);
      INSERT INTO zz(n, obt, esp) VALUES ('adicional de usuários igual: ' || r.id, public.fn_addon_total(r.id, 'users')::text, r.usuarios::text);
      IF r.status IS NOT NULL THEN
        PERFORM set_config('request.jwt.claims', json_build_object('sub', r.pessoa, 'role', 'authenticated')::text, true);
        INSERT INTO zz(n, obt, esp) VALUES ('sino e selo iguais: ' || r.id, (public.limite_animais_status() - 'criacoes')::text, r.status::text);
      END IF;
    END LOOP;
  END IF;

  -- 2. acesso
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  INSERT INTO zz(n, obt, esp) SELECT 'uma versão de ' || p.proname || ', visitante/usuário', count(*) || ' ' || bool_or(has_function_privilege('anon', p.oid, 'execute')) || ' ' || bool_or(has_function_privilege('authenticated', p.oid, 'execute')),
      '1 false ' || (p.proname IN ('fn_animais_vagas', 'limite_animais_status'))::text
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN ('fn_addon_total', 'fn_animais_na_criacao', 'fn_limite_da_criacao', 'fn_animais_vagas', 'limite_animais_status') GROUP BY p.proname;
  INSERT INTO zz(n, obt, esp) VALUES ('visitante não lê o limite das criações', (has_table_privilege('anon', 'public.saas_plan_limites_criacao', 'select') OR has_table_privilege('anon', 'public.criacoes_limite', 'select'))::text, 'false');
  SELECT p.name, p.id INTO plano, pid FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t;
  gado := public.fn_animais_no_rebanho(t);
  INSERT INTO zz(n, obt, esp) VALUES ('a conta de teste tem plano e gado', (pid IS NOT NULL AND gado > 0)::text, 'true');

  -- espécies de teste: duas dividem uma criação, uma fica sozinha
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(s) || jsonb_build_object('id', v.id, 'nome', v.id, 'vende_por_arroba', false, 'criacao_limite', v.c))).*
    FROM especies s, (VALUES ('zz_ovino', 'ovinos_caprinos'), ('zz_caprino', 'ovinos_caprinos'), ('zz_equino', 'tropa')) v(id, c) WHERE s.id = 'bovino';
  INSERT INTO zz(n, obt, esp) VALUES ('espécie nova tem de dizer a criação', pg_temp.tenta($q$INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(s) || '{"id":"zz_sem","nome":"ZZ","criacao_limite":null}')).* FROM especies s WHERE id = 'bovino'$q$) LIKE '%criacao_limite%', 'true');
  novo := $q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, categoria, categoria_manual, peso_inicial, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
    VALUES ('$q$ || t || $q$', '$q$ || f || $q$', %L, 'F', %L, 'ZZ', 'Zz', true, 300, 300, '$q$ || (hoje - 900) || $q$', '$q$ || hoje || $q$', %L, 'corte')$q$;

  -- 3. criação não incluída: recusa cadastro, compra e troca de espécie
  SELECT id INTO forn FROM parceiros WHERE tenant_id = t ORDER BY created_at LIMIT 1;
  INSERT INTO zz(n, obt, esp) VALUES ('cadastro em criação não incluída', pg_temp.tenta(format(novo, 'ZZE2-0', 'ATIVO', 'zz_ovino')), 'O plano ' || plano || ' não inclui a criação "Ovinos e caprinos"');
  INSERT INTO zz(n, obt, esp) VALUES ('vagas em criação não incluída', public.fn_animais_vagas(t, 'zz_ovino')->>'incluida' || '/' || (public.fn_animais_vagas(t, 'zz_ovino')->>'vagas'), 'false/0');
  BEGIN
    PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', gen_random_uuid(), 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', 1, 'peso_total_kg', 200, 'valor_total', 3000, 'especie_id', 'zz_ovino'),
      jsonb_build_array(jsonb_build_object('brinco', 'ZZE2C0', 'sexo', 'F', 'peso_inicial', 200, 'fazenda_id', f, 'valor_compra', 3000)));
    msg := 'aceitou';
  EXCEPTION WHEN OTHERS THEN msg := split_part(SQLERRM, '.', 1); END;
  INSERT INTO zz(n, obt, esp) VALUES ('compra em criação não incluída', msg, 'O seu plano não inclui a criação "Ovinos e caprinos"');
  EXECUTE format(novo, 'ZZE2-B', 'ATIVO', 'bovino'); SELECT id INTO b FROM animais WHERE tenant_id = t AND brinco = 'ZZE2-B';
  INSERT INTO zz(n, obt, esp) VALUES ('trocar para criação não incluída', pg_temp.tenta(format('UPDATE animais SET especie_id = %L WHERE id = %L', 'zz_ovino', b)), 'O plano ' || plano || ' não inclui a criação "Ovinos e caprinos"');
  PERFORM set_config('tauze.origem_reproducao', '1', true);
  INSERT INTO zz(n, obt, esp) VALUES ('nascimento passa até em criação não incluída', pg_temp.tenta(format(novo, 'ZZE2-N0', 'ATIVO', 'zz_equino')), 'aceitou');
  PERFORM set_config('tauze.origem_reproducao', '', true);
  DELETE FROM animais WHERE tenant_id = t AND brinco = 'ZZE2-N0';

  -- 4. ovinos e caprinos dividem o mesmo limite, e a tropa tem o dela
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) VALUES (pid, 'ovinos_caprinos', 2), (pid, 'tropa', 1);
  INSERT INTO zz(n, obt, esp) VALUES ('limite do gado não vai para a tabela nova', pg_temp.tenta(format('INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) VALUES (%L, ''bovinos'', 10)', pid)) LIKE '%limite_do_gado_fica_no_plano%', 'true');
  INSERT INTO zz(n, obt, esp) VALUES ('limite vazio sem marcar "sem limite"', pg_temp.tenta(format('INSERT INTO saas_plan_limites_criacao (plano_id, criacao) VALUES (%L, ''bufalos'')', pid)) LIKE '%limite_ou_sem_limite%', 'true');
  INSERT INTO zz(n, obt, esp) VALUES ('1º: ovino', pg_temp.tenta(format(novo, 'ZZE2-1', 'ATIVO', 'zz_ovino')), 'aceitou'), ('2º: caprino', pg_temp.tenta(format(novo, 'ZZE2-2', 'ATIVO', 'zz_caprino')), 'aceitou');
  INSERT INTO zz(n, obt, esp) VALUES ('3º: ovino e caprino somam', pg_temp.tenta(format(novo, 'ZZE2-3', 'ATIVO', 'zz_ovino')), 'Limite de 2 animais em "Ovinos e caprinos" atingido para o plano ' || plano);
  INSERT INTO zz(n, obt, esp) VALUES ('a chegar também respeita', pg_temp.tenta(format(novo, 'ZZE2-4', 'A_CHEGAR', 'zz_caprino')), 'Limite de 2 animais em "Ovinos e caprinos" atingido para o plano ' || plano);
  INSERT INTO zz(n, obt, esp) VALUES ('ovino virar caprino não ocupa vaga nova', pg_temp.tenta(format('UPDATE animais SET especie_id = ''zz_caprino'' WHERE tenant_id = %L AND brinco = ''ZZE2-1''', t)), 'aceitou');
  INSERT INTO zz(n, obt, esp) VALUES ('criação cheia não bloqueia o gado', pg_temp.tenta(format(novo, 'ZZE2-B2', 'ATIVO', 'bovino')), 'aceitou'), ('criação cheia não bloqueia a tropa', pg_temp.tenta(format(novo, 'ZZE2-T1', 'ATIVO', 'zz_equino')), 'aceitou');
  INSERT INTO zz(n, obt, esp) VALUES ('trocar boi para a tropa cheia', pg_temp.tenta(format('UPDATE animais SET especie_id = %L WHERE id = %L', 'zz_equino', b)), 'Limite de 1 animais em "Tropa" atingido para o plano ' || plano);
  INSERT INTO zz(n, obt, esp) VALUES ('vagas por criação', concat_ws('/', public.fn_animais_vagas(t, 'zz_ovino')->>'vagas', public.fn_animais_vagas(t, 'zz_caprino')->>'usados', public.fn_animais_vagas(t, 'zz_equino')->>'limite', (public.fn_animais_vagas(t, 'bovino') = public.fn_animais_vagas(t))::text), '0/2/1/true');
  INSERT INTO zz(n, obt, esp) VALUES ('gado conta só gado', public.fn_animais_vagas(t)->>'usados', (gado + 2)::text);
  PERFORM set_config('tauze.origem_reproducao', '1', true);
  INSERT INTO zz(n, obt, esp) VALUES ('nascimento passa com a criação cheia', pg_temp.tenta(format(novo, 'ZZE2-N1', 'ATIVO', 'zz_ovino')), 'aceitou');
  PERFORM set_config('tauze.origem_reproducao', '', true);
  j := public.limite_animais_status();
  INSERT INTO zz(n, obt, esp) SELECT 'situação por criação', string_agg(concat_ws(' ', c->>'criacao', c->>'atual', c->>'limite', c->>'acima', c->>'cadastro_bloqueado'), '; '), format('bovinos %s %s false false; tropa 1 1 false true; ovinos_caprinos 3 2 true true', gado + 2, j->>'limite') FROM jsonb_array_elements(j->'criacoes') c;
  INSERT INTO zz(n, obt, esp) VALUES ('campos de sempre são os do gado', j->>'atual', (gado + 2)::text);

  -- dois cadastros ao mesmo tempo esperam um pelo outro
  INSERT INTO zz(n, obt, esp) SELECT 'trava da conta tomada no cadastro', (count(*) > 0)::text, 'true' FROM pg_locks k WHERE k.locktype = 'advisory' AND k.pid = pg_backend_pid() AND k.classid = (hashtext('limite_animais')::bigint & 4294967295)::oid;

  -- 5. adicional: o de hoje é do gado; o marcado vale só para a criação dele
  INSERT INTO saas_addons (name, type, price, metadata) VALUES ('ZZ gado', 'animals', 1, '{"animals":7}') RETURNING id INTO ad;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, ad, 'active');
  INSERT INTO saas_addons (name, type, price, metadata) VALUES ('ZZ ovinos', 'animals', 1, '{"animals":5,"criacao":"ovinos_caprinos"}') RETURNING id INTO ad;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, ad, 'active');
  INSERT INTO zz(n, obt, esp) VALUES ('adicional sem criação soma só no gado', (public.fn_animais_vagas(t)->>'limite')::int - (j->>'limite')::int || '/' || (public.fn_animais_vagas(t, 'zz_equino')->>'limite'), '7/1'),
    ('adicional de ovinos soma só neles', public.fn_animais_vagas(t, 'zz_caprino')->>'limite', '7'), ('com o adicional o cadastro volta', pg_temp.tenta(format(novo, 'ZZE2-5', 'ATIVO', 'zz_ovino')), 'aceitou');
  DELETE FROM saas_plan_limites_criacao WHERE plano_id = pid AND criacao = 'ovinos_caprinos';
  INSERT INTO zz(n, obt, esp) VALUES ('só o adicional já inclui a criação', public.fn_animais_vagas(t, 'zz_ovino')->>'incluida' || '/' || (public.fn_animais_vagas(t, 'zz_ovino')->>'limite'), 'true/5');
  UPDATE saas_tenant_addons SET status = 'pending' WHERE tenant_id = t;

  -- 6. gado no limite: mesma mensagem de antes, tolerância igual em todo lugar, e a outra criação segue livre
  UPDATE saas_plans SET animals_limit = gado + 2, settings = coalesce(settings, '{}') || '{"tolerancia_animais":"1"}' WHERE id = pid;
  UPDATE saas_plan_limites_criacao SET limite = 3 WHERE plano_id = pid AND criacao = 'tropa';
  INSERT INTO zz(n, obt, esp) VALUES ('uma vaga pela tolerância', public.fn_animais_vagas(t)->>'vagas', '1'), ('o gado cabe na tolerância', pg_temp.tenta(format(novo, 'ZZE2-B3', 'ATIVO', 'bovino')), 'aceitou'),
    ('gado cheio: mensagem de sempre', pg_temp.tenta(format(novo, 'ZZE2-B4', 'ATIVO', 'bovino')), 'Limite de ' || (gado + 3) || ' animais no rebanho atingido para o plano ' || plano), ('gado cheio não bloqueia a tropa', pg_temp.tenta(format(novo, 'ZZE2-T2', 'ATIVO', 'zz_equino')), 'aceitou'),
    ('cavalo virar boi com o gado cheio', pg_temp.tenta(format('UPDATE animais SET especie_id = ''bovino'' WHERE tenant_id = %L AND brinco = ''ZZE2-T2''', t)), 'Limite de ' || (gado + 3) || ' animais no rebanho atingido para o plano ' || plano);
  j := public.rpc_importar_animais(t, f, jsonb_build_array(jsonb_build_object('linha', 2, 'brinco', 'ZZE2-I', 'sexo', 'M', 'raca', 'Nelore')));
  INSERT INTO zz(n, obt, esp) VALUES ('importação com o gado cheio', concat_ws('/', j->>'codigo', j->>'vagas'), 'LIMITE_PLANO/0');
  FOR r IN SELECT * FROM (VALUES ('bovino', 1, 'Limite de ' || (gado + 2) || ' animais do plano seria ultrapassado: restam 0 vaga(s) e a compra tem 1 cabeças'),
      ('zz_equino', 2, 'Limite de 3 animais do plano seria ultrapassado em "Tropa": restam 1 vaga(s) e a compra tem 2 cabeças'), ('zz_equino', 1, 'aceitou')) v(esp, q, espera) LOOP
    BEGIN
      PERFORM public.rpc_registrar_compra_animais(t, jsonb_build_object('id', gen_random_uuid(), 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', hoje - 1, 'quantidade_cabecas', r.q, 'peso_total_kg', 200 * r.q, 'valor_total', 3000 * r.q, 'especie_id', r.esp),
        (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZZE2C' || r.esp || r.q || i, 'sexo', 'F', 'peso_inicial', 200, 'fazenda_id', f, 'valor_compra', 3000)) FROM generate_series(1, r.q) i));
      msg := 'aceitou';
    EXCEPTION WHEN OTHERS THEN msg := split_part(SQLERRM, '.', 1); END;
    INSERT INTO zz(n, obt, esp) VALUES (format('compra de %s %s com o gado cheio', r.q, r.esp), msg, r.espera);
  END LOOP;

  -- 7. o que volta ao rebanho não é barrado; quem saiu não ocupa vaga nem é conferido
  UPDATE animais SET status = 'MORTO', baixa_tipo = 'MORTE', baixa_data = hoje, baixa_causa = 'ZZ' WHERE id = b;
  INSERT INTO zz(n, obt, esp) VALUES ('a morte abre uma vaga', public.fn_animais_vagas(t)->>'vagas', '1');
  INSERT INTO zz(n, obt, esp) VALUES ('a vaga é ocupada', pg_temp.tenta(format(novo, 'ZZE2-B5', 'ATIVO', 'bovino')), 'aceitou');
  j := to_jsonb(public.rpc_estornar_baixa(t, ARRAY[b], 'ZZ cenário do limite'));
  SELECT status INTO msg FROM animais WHERE id = b;
  INSERT INTO zz(n, obt, esp) VALUES ('desfazer a baixa com o gado cheio', msg, 'ATIVO');

  -- 8. sem limite
  UPDATE saas_plan_limites_criacao SET limite = NULL, sem_limite = true WHERE plano_id = pid AND criacao = 'tropa';
  INSERT INTO zz(n, obt, esp) VALUES ('criação marcada sem limite', public.fn_animais_vagas(t, 'zz_equino')->>'ilimitado', 'true');
  UPDATE saas_plans SET animals_limit = 0 WHERE id = pid;
  INSERT INTO zz(n, obt, esp) VALUES ('plano sem limite vale para o gado e para as outras', concat_ws('/', public.fn_animais_vagas(t)->>'ilimitado', public.fn_animais_vagas(t, 'zz_ovino')->>'ilimitado'), 'true/true'), ('e aceita cadastro', pg_temp.tenta(format(novo, 'ZZE2-6', 'ATIVO', 'zz_caprino')), 'aceitou');

  -- 9. ninguém lê o limite de outra conta
  SELECT id INTO x FROM tenants WHERE id <> t LIMIT 1;
  INSERT INTO zz(n, obt, esp) VALUES ('vagas de outra conta', pg_temp.tenta(format('SELECT public.fn_animais_vagas(%L)', x)), 'Acesso Negado: tenant inválido para este usuário');
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO gado FROM public.saas_plan_limites_criacao;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('usuário comum não vê a tabela de limites', gado::text, '0');

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    -- vazio também é falha: não provaria nada
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 2 PARTE 1 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
