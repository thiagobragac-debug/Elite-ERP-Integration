-- Etapa 7, parte 1: módulo Haras (proposta 20270515100000_haras_modulo).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais, adicional e limites daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb;
  ids uuid[] := '{}'; a uuid; boi uuid; adic uuid; ta uuid; gado int; gado2 int;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  INSERT INTO zz(n, obt, esp) VALUES
    ('visitante não separa', has_function_privilege('anon', 'public.haras_separar(jsonb)', 'execute')::text, 'false'),
    ('cliente não pergunta por outra conta', has_function_privilege('authenticated', 'public.fn_haras_ativo(uuid)', 'execute')::text, 'false'),
    ('conta sem Haras: desligado', public.haras_modulo_ativo()::text, 'false');
  INSERT INTO zz(n, obt, esp) SELECT 'nenhuma conta ganhou o Haras sozinha', count(*)::text, '0' FROM tenants k WHERE public.fn_haras_ativo(k.id);
  gado := public.fn_animais_na_criacao(t, 'bovinos');
  INSERT INTO zz(n, obt, esp) SELECT 'gado contado como antes', gado::text, count(*)::text FROM animais x
   WHERE x.tenant_id = t AND x.deleted_at IS NULL AND x.especie_id = 'bovino'
     AND upper(coalesce(x.status, 'ATIVO')) NOT IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO', 'EXCLUIDO', 'A_CHEGAR');

  -- só dentro deste teste, que é desfeito no fim
  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'tropa', 6 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 6, sem_limite = false;
  FOR r IN SELECT * FROM (VALUES ('A', 'F'), ('B', 'M'), ('C', 'F'), ('D', 'M'), ('E', 'F')) v(n, sexo) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, finalidade, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, funcao)
      VALUES (t, f, 'ZZE7-' || r.n, 'ZZE7-' || r.n, r.sexo, 'ATIVO', 'Crioulo', 'Trabalho', hoje - 2000, hoje, 'equino', 'lida', 'cavalo', 'Lida') RETURNING id INTO a;
    ids := ids || a;
  END LOOP;
  INSERT INTO zz(n, obt, esp) VALUES ('sem Haras, tudo na tropa', public.fn_animais_na_criacao(t, 'tropa') || '/' || public.fn_animais_na_criacao(t, 'haras'), '5/0');

  BEGIN PERFORM public.haras_separar(jsonb_build_array(jsonb_build_object('id', ids[1], 'uso', 'criacao'))); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('separar sem contratar é recusado', msg, 'O módulo Haras não está contratado.');

  -- contratado: três vagas de criação
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZE7 Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":3,"criacao":"haras"}') RETURNING id INTO adic;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active') RETURNING id INTO ta;
  INSERT INTO zz(n, obt, esp) VALUES ('contratou: ligado', public.haras_modulo_ativo()::text, 'true'),
    ('contratar não muda nenhum animal', public.fn_animais_na_criacao(t, 'tropa') || '/' || public.fn_animais_na_criacao(t, 'haras'), '5/0');
  SELECT x INTO j FROM jsonb_array_elements(public.limite_animais_status() -> 'criacoes') x WHERE x ->> 'criacao' = 'haras';
  INSERT INTO zz(n, obt, esp) VALUES ('o uso do Haras aparece vazio', coalesce(j ->> 'atual', '-') || ' de ' || coalesce(j ->> 'limite', '-'), '0 de 3');

  PERFORM public.haras_separar(jsonb_build_array(jsonb_build_object('id', ids[1], 'uso', 'criacao'), jsonb_build_object('id', ids[2], 'uso', 'criacao'),
    jsonb_build_object('id', ids[3], 'uso', 'criacao'), jsonb_build_object('id', ids[4], 'uso', 'lida')));
  INSERT INTO zz(n, obt, esp) VALUES ('três na criação e dois na lida', public.fn_animais_na_criacao(t, 'tropa') || '/' || public.fn_animais_na_criacao(t, 'haras'), '2/3');

  BEGIN PERFORM public.haras_separar(jsonb_build_array(jsonb_build_object('id', ids[4], 'uso', 'criacao'))); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('a quarta vaga é recusada', msg, 'Limite de 3 animais em "Haras" atingido. Escolha menos animais ou contrate um adicional.');
  PERFORM public.haras_separar(jsonb_build_array(jsonb_build_object('id', ids[4], 'uso', 'criacao'), jsonb_build_object('id', ids[1], 'uso', 'lida')));
  INSERT INTO zz(n, obt, esp) SELECT 'trocar um pelo outro com o Haras cheio passa', string_agg(haras_uso, ',' ORDER BY brinco), 'lida,criacao,criacao,criacao' FROM animais WHERE id = ANY (ids[1:4]);

  -- cadastro novo ocupa a vaga do lado certo
  BEGIN
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso)
      VALUES (t, f, 'ZZE7-X', 'ZZE7-X', 'F', 'ATIVO', 'Crioulo', hoje - 2000, hoje, 'equino', 'lida', 'cavalo', 'criacao'); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('cadastro novo com o Haras cheio é recusado', (msg LIKE 'Limite de 3 animais em "Haras" atingido%')::text, 'true');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso)
    VALUES (t, f, 'ZZE7-F', 'ZZE7-F', 'F', 'ATIVO', 'Crioulo', hoje - 2000, hoje, 'equino', 'lida', 'cavalo', 'lida') RETURNING id INTO a;
  INSERT INTO zz(n, obt, esp) VALUES ('na lida ainda cabia', public.fn_animais_na_criacao(t, 'tropa')::text, '3');
  -- editar a ficha manda a espécie de volta: não pode esbarrar no limite cheio
  UPDATE animais SET especie_id = 'equino', nome = 'ZZE7-B2' WHERE id = ids[2];
  INSERT INTO zz(n, obt, esp) SELECT 'editar com o Haras cheio passa', nome || ' ' || haras_uso, 'ZZE7-B2 criacao' FROM animais WHERE id = ids[2];

  -- nascimento nunca é recusado e fica com a mãe
  PERFORM set_config('tauze.origem_reproducao', '1', true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, mae_id)
    VALUES (t, f, 'ZZE7-CRIA', 'F', 'ATIVO', 'Crioulo', hoje, hoje, 'equino', 'lida', ids[3]);
  PERFORM set_config('tauze.origem_reproducao', '', true);
  INSERT INTO zz(n, obt, esp) SELECT 'potro nasce na criação, mesmo cheio', haras_uso || ' ' || public.fn_animais_na_criacao(t, 'haras'), 'criacao 4' FROM animais WHERE tenant_id = t AND brinco = 'ZZE7-CRIA';

  -- fora do Haras: gado, animal de outra conta e valor errado
  SELECT id INTO boi FROM animais WHERE tenant_id = t AND especie_id = 'bovino' AND deleted_at IS NULL LIMIT 1;
  BEGIN PERFORM public.haras_separar(jsonb_build_array(jsonb_build_object('id', boi, 'uso', 'criacao'))); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('boi não entra no Haras', (msg LIKE 'Algum animal não foi encontrado%')::text, 'true');
  BEGIN PERFORM public.haras_separar(jsonb_build_array(jsonb_build_object('id', ids[1], 'uso', 'passeio'))); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('só existem Lida e Criação', msg, 'Escolha Lida ou Criação para cada animal.');
  UPDATE animais SET haras_uso = 'criacao' WHERE id = boi;
  INSERT INTO zz(n, obt, esp) SELECT 'marca no gado é descartada', coalesce(haras_uso, 'vazio'), 'vazio' FROM animais WHERE id = boi;
  INSERT INTO zz(n, obt, esp) SELECT 'a lista traz a marca', haras_uso, 'criacao' FROM vw_animais_metricas_dashboard WHERE id = ids[2];

  -- aviso de cancelamento: fala da tropa, com os que voltam
  j := public.fn_saas_calcular_addon(t, adic, 'cancel') -> 'excedentes' -> 0;
  INSERT INTO zz(n, obt, esp) VALUES ('cancelar avisa sobre a tropa', concat_ws(' ', j ->> 'criacao', j ->> 'uso', 'de', j ->> 'limite'), 'tropa 7 de 6');

  -- cancelado, mas pago até o fim do mês: continua
  UPDATE saas_tenant_addons SET status = 'canceled', current_period_end = now() + interval '5 days' WHERE id = ta;
  INSERT INTO zz(n, obt, esp) VALUES ('cancelado vale até o fim do período pago', public.haras_modulo_ativo()::text, 'true');
  UPDATE saas_tenant_addons SET current_period_end = now() - interval '1 day' WHERE id = ta;
  INSERT INTO zz(n, obt, esp) VALUES ('acabou: todos voltam a contar na tropa', public.fn_animais_na_criacao(t, 'tropa') || '/' || public.fn_animais_na_criacao(t, 'haras'), '7/0');
  INSERT INTO zz(n, obt, esp) SELECT 'cancelar não apaga animal nem marca', count(*) || '/' || count(*) FILTER (WHERE haras_uso = 'criacao'), '7/4' FROM animais WHERE tenant_id = t AND brinco LIKE 'ZZE7-%' AND deleted_at IS NULL;
  UPDATE saas_tenant_addons SET status = 'active', current_period_end = NULL WHERE id = ta;
  INSERT INTO zz(n, obt, esp) VALUES ('contratou de novo: tudo como estava', public.fn_animais_na_criacao(t, 'tropa') || '/' || public.fn_animais_na_criacao(t, 'haras'), '3/4');

  gado2 := public.fn_animais_na_criacao(t, 'bovinos');
  INSERT INTO zz(n, obt, esp) VALUES ('gado continua com a mesma conta', gado2::text, gado::text);

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN
      falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': veio [' || coalesce(r.obt, 'nulo') || '], esperado [' || r.esp || ']';
    END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 PARTE 1 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
