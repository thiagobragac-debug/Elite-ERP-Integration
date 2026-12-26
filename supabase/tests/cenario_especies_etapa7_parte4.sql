-- Etapa 7, parte 4: embriões, receptoras e sêmen do Haras (proposta 20270518100000_haras_embrioes_e_semen).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais, depósito e adicional daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb; antes jsonb; pre text;
  ta uuid; adic uuid; x uuid; dep uuid; sem uuid; sem2 uuid; e1 uuid; e2 uuid; e3 uuid; col uuid; gest int; cod1 text; n0 int;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  CREATE TEMP TABLE eq(nome text PRIMARY KEY, id uuid) ON COMMIT DROP;
  GRANT ALL ON zz, eq TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  INSERT INTO zz(n, obt, esp) SELECT 'visitante não chama ' || p.proname, has_function_privilege('anon', p.oid, 'execute')::text, 'false'
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('haras_coleta_salvar', 'haras_embriao_transferir', 'haras_embriao_acao', 'haras_embrioes', 'haras_semen', 'haras_semen_guardar', 'fn_haras_semen', 'fn_haras_ciclo',
                       'haras_controle_salvar', 'haras_acompanhamento', 'haras_ultrassom_salvar', 'haras_prenhezes', 'haras_reproducao_resumo', 'fn_haras_semen_para_usar');
  INSERT INTO zz(n, obt, esp) SELECT 'tabela ' || k || ': visitante não lê e cliente não grava', concat_ws(' ', has_table_privilege('anon', 'public.' || k, 'select'), has_table_privilege('authenticated', 'public.' || k, 'insert'),
      has_table_privilege('authenticated', 'public.' || k, 'update'), has_table_privilege('authenticated', 'public.' || k, 'delete')), 'f f f f' FROM unnest(ARRAY['embrioes', 'embrioes_coletas']) k;

  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'tropa', 60 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 60, sem_limite = false;
  FOR r IN SELECT * FROM (VALUES
      ('Trovão', 'M', 'garanhao', 2500), ('Vento', 'M', 'garanhao', 2500), ('Pérola', 'F', 'doadora', 2500), ('Safira', 'F', 'doadora', 2500), ('Potranca', 'F', 'doadora', 400), ('Matriz', 'F', NULL, 2500),
      ('Lua', 'F', 'receptora', 2500), ('Cigana', 'F', 'receptora', 2500), ('Neblina', 'F', 'receptora', 800), ('Sem', 'F', 'receptora', 2500), ('Vera', 'F', 'receptora', 2500)
    ) v(nome, sexo, papel, dias) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, haras_papel, haras_dono)
      VALUES (t, f, 'ZZE-' || upper(r.nome), r.nome, r.sexo, 'ATIVO', 'Quarto de Milha', hoje - r.dias, hoje - 390, 'equino', 'lida', 'cavalo', 'criacao', r.papel, CASE r.nome WHEN 'Pérola' THEN 'Haras da Serra' END) RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;
  gest := public.fn_dias_gestacao('Quarto de Milha', t, 'equino');
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, de_terceiros) VALUES (t, f, 'ZZE Botijão', 'ativo', false) RETURNING id INTO dep;
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZE Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":40,"criacao":"haras"}') RETURNING id INTO adic;

  BEGIN PERFORM public.haras_coleta_salvar('zze-0', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje, 'embrioes', 1)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('sem Haras não lança coleta', msg, 'O módulo Haras não está contratado.');
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active') RETURNING id INTO ta;
  SELECT count(*) INTO n0 FROM produtos WHERE tenant_id = t;

  SET LOCAL ROLE authenticated;
  antes := public.haras_reproducao_resumo(f);

  -- ── sêmen ──
  j := public.haras_semen_guardar('zze-s1', jsonb_build_object('garanhao_id', (SELECT id FROM eq WHERE nome = 'Trovão'), 'doses', 10, 'deposito_id', dep, 'valor_dose', 150, 'data', hoje - 20, 'partida', 'P1'));
  sem := (j ->> 'produto_id')::uuid;
  j := public.haras_semen_guardar('zze-s1', jsonb_build_object('garanhao_id', (SELECT id FROM eq WHERE nome = 'Trovão'), 'doses', 10, 'deposito_id', dep, 'valor_dose', 150));
  INSERT INTO zz(n, obt, esp) VALUES ('reenvio do sêmen não duplica', concat_ws(' ', j ->> 'duplicado', (SELECT sum(doses) FROM public.fn_haras_semen(f) WHERE produto_id = sem)), 'true 10');
  j := public.haras_semen_guardar('zze-s2', jsonb_build_object('garanhao_id', (SELECT id FROM eq WHERE nome = 'Trovão'), 'doses', 5, 'deposito_id', dep, 'valor_dose', 150));
  INSERT INTO zz(n, obt, esp) VALUES ('mesmo garanhão usa o mesmo item', concat_ws(' ', (j ->> 'produto_id')::uuid = sem, (SELECT sum(doses) FROM public.fn_haras_semen(f) WHERE produto_id = sem)), 't 15');
  j := public.haras_semen_guardar('zze-s3', jsonb_build_object('garanhao_nome', 'Raio de Fora', 'doses', 2, 'deposito_id', dep, 'valor_dose', 900, 'data', hoje - 20));
  sem2 := (j ->> 'produto_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'cadastro do sêmen', concat_ws('/', p.nome, p.unidade, p.raca_semen, p.semen_reprodutor_nome, p.semen_reprodutor_id = (SELECT id FROM eq WHERE nome = 'Trovão')), 'Sêmen Trovão/dose/Quarto de Milha/Trovão/t' FROM produtos p WHERE p.id = sem;
  FOR r IN SELECT * FROM (VALUES
      ('sem garanhão', jsonb_build_object('doses', 1, 'deposito_id', dep, 'valor_dose', 1), 'Informe de qual garanhão é o sêmen.'),
      ('sem doses', jsonb_build_object('garanhao_nome', 'Y', 'deposito_id', dep, 'valor_dose', 1), 'Informe quantas doses entraram.'),
      ('égua como garanhão', jsonb_build_object('garanhao_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'doses', 1), 'O garanhão escolhido não está disponível. Escolha outro ou escreva o nome.'),
      ('sem valor', jsonb_build_object('garanhao_nome', 'Y', 'doses', 1, 'deposito_id', dep), 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada. Entrada sem custo baixa o custo médio do produto.'),
      ('sem depósito', jsonb_build_object('garanhao_nome', 'Y', 'doses', 1, 'valor_dose', 5), 'DEPOSITO_OBRIGATORIO: informe o depósito da movimentação.')
    ) v(caso, dados, esperado) LOOP
    BEGIN PERFORM public.haras_semen_guardar('zze-r' || r.caso, r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('sêmen recusa ' || r.caso, msg, r.esperado);
  END LOOP;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) VALUES ('recusa não deixa cadastro solto', ((SELECT count(*) FROM produtos WHERE tenant_id = t) - n0)::text, '2');
  SET LOCAL ROLE authenticated;

  -- ── doadora: insemina com sêmen do estoque, ovula, coleta ──
  j := public.haras_controle_salvar('zze-c1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje - 8, 'foliculo_mm', 42, 'feito', 'inseminou', 'semen_produto_id', sem, 'semen_deposito_id', dep, 'semen_doses', 2));
  INSERT INTO zz(n, obt, esp) SELECT 'inseminação com sêmen do estoque', concat_ws('/', e.touro, e.touro_animal_id = (SELECT id FROM eq WHERE nome = 'Trovão'), e.semen_produto_id = sem, e.custo::int, (SELECT sum(doses) FROM public.fn_haras_semen(f) WHERE produto_id = sem)), 'Trovão/t/t/300/13'
    FROM eventos_reprodutivos e WHERE e.id = (j ->> 'evento_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'sêmen não vira remédio nem carência', count(*)::text, '0' FROM sanidade s WHERE s.animal_id = (SELECT id FROM eq WHERE nome = 'Pérola');
  PERFORM public.haras_controle_salvar('zze-c2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje - 7, 'ovulou', true));
  INSERT INTO zz(n, obt, esp) SELECT 'doadora coberta espera a coleta', concat_ws(' ', passo, passo_data - hoje, passo_ate - hoje, ativa), 'coletar 0 1 t' FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Pérola'));
  -- matriz coberta continua indo para o ultrassom
  PERFORM public.haras_controle_salvar('zze-c3', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Matriz'), 'data', hoje - 7, 'ovulou', true, 'feito', 'cobriu', 'garanhao_nome', 'Vento'));
  INSERT INTO zz(n, obt, esp) SELECT 'matriz coberta espera o ultrassom', concat_ws(' ', passo, passo_data - hoje, dia_zero - hoje), 'ultrassom 7 -7' FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Matriz'));

  FOR r IN SELECT * FROM (VALUES
      ('garanhão trocado', jsonb_build_object('semen_produto_id', sem, 'semen_deposito_id', dep, 'garanhao_nome', 'Vento'), 'O sêmen escolhido é de Trovão, não de Vento.'),
      ('sem depósito', jsonb_build_object('semen_produto_id', sem), 'Informe o depósito de onde sai o fármaco "Sêmen Trovão" para dar baixa no estoque.'),
      ('mais doses do que tem', jsonb_build_object('semen_produto_id', sem2, 'semen_deposito_id', dep, 'semen_doses', 3), 'NEGATIVE_STOCK_PREVENTION'),
      ('produto que não é sêmen', jsonb_build_object('semen_produto_id', gen_random_uuid()), 'O sêmen escolhido não está mais no estoque. Atualize a tela e escolha de novo.')
    ) v(caso, dados, esperado) LOOP
    BEGIN PERFORM public.haras_controle_salvar('zze-i' || r.caso, jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'data', hoje, 'feito', 'inseminou') || r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('inseminação recusa ' || r.caso, CASE WHEN msg LIKE r.esperado || '%' THEN r.esperado ELSE msg END, r.esperado);
  END LOOP;

  -- ── coleta ──
  j := public.haras_coleta_salvar('zze-k1', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje, 'embrioes', 3, 'veterinario', 'Dra. Ana', 'observacao', 'sem intercorrência'));
  col := (j ->> 'id')::uuid; cod1 := j -> 'codigos' ->> 0;
  pre := 'E-' || to_char(public.fn_haras_inicio_da_estacao(hoje), 'YY') || '-';
  SELECT id INTO e1 FROM embrioes WHERE codigo = cod1; SELECT id INTO e2 FROM embrioes WHERE codigo = j -> 'codigos' ->> 1; SELECT id INTO e3 FROM embrioes WHERE codigo = j -> 'codigos' ->> 2;
  INSERT INTO zz(n, obt, esp) VALUES ('três embriões numerados', (SELECT string_agg(replace(k, pre, ''), ',') FROM jsonb_array_elements_text(j -> 'codigos') k), '01,02,03');
  INSERT INTO zz(n, obt, esp) SELECT 'a coleta encerra o ciclo da doadora', concat_ws(' ', c.passo, c.passo_data - hoje, a.situacao_reprodutiva, k.idade_dias, k.reprodutor_nome), 'controlar 4 VAZIA 7 Trovão'
    FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Pérola')) c JOIN animais a ON a.id = c.animal_id JOIN embrioes_coletas k ON k.id = col;
  j := public.haras_coleta_salvar('zze-k1', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje, 'embrioes', 3));
  INSERT INTO zz(n, obt, esp) VALUES ('reenvio da coleta não duplica', concat_ws(' ', j ->> 'duplicado', (SELECT count(*) FROM embrioes WHERE coleta_id = col)), 'true 3');
  FOR r IN SELECT * FROM (VALUES
      ('sem quantidade', 'Safira', '{}'::jsonb, 'Informe quantos embriões vieram na coleta, de 0 a 10.'),
      ('receptora', 'Lua', '{"embrioes":1,"garanhao_nome":"X"}'::jsonb, 'Lua é receptora. Mude o papel dela na ficha para lançar coleta.'),
      ('sem garanhão', 'Safira', '{"embrioes":1}'::jsonb, 'Informe o garanhão: Safira não tem cobertura lançada neste ciclo.'),
      ('doadora nova demais', 'Potranca', '{"embrioes":1,"garanhao_nome":"X"}'::jsonb, 'CONFIRMAR: Potranca tem menos de 18 meses, a idade mínima da doadora na ABQM.')
    ) v(caso, egua, dados, esperado) LOOP
    BEGIN PERFORM public.haras_coleta_salvar('zze-kr' || r.caso, jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = r.egua), 'data', hoje) || r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('coleta recusa ' || r.caso, msg, r.esperado);
  END LOOP;
  -- sem embrião, com aviso do dia confirmado
  PERFORM public.haras_controle_salvar('zze-c4', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'data', hoje - 5, 'ovulou', true, 'feito', 'inseminou', 'garanhao_nome', 'Raio de Fora'));
  BEGIN PERFORM public.haras_coleta_salvar('zze-k2', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'data', hoje, 'embrioes', 0)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('coleta fora do dia pede confirmação', msg, 'CONFIRMAR: Safira ovulou há 5 dias; a coleta costuma ser no 7º ou no 8º dia.');
  PERFORM public.haras_coleta_salvar('zze-k2', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'data', hoje, 'embrioes', 0, 'confirmado', true));

  -- ── receptoras e transferência ──
  FOR r IN SELECT * FROM (VALUES ('Lua', 6), ('Cigana', 3), ('Neblina', 5), ('Vera', 5)) v(egua, dias) LOOP
    PERFORM public.haras_controle_salvar('zze-o' || r.egua, jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = r.egua), 'data', hoje - r.dias, 'ovulou', true));
  END LOOP;
  j := public.haras_embrioes(f);
  INSERT INTO zz(n, obt, esp) SELECT 'receptoras com o dia da ovulação', string_agg((e ->> 'nome') || '=' || coalesce((hoje - (e ->> 'ovulacao')::date)::text, '-'), ' ' ORDER BY e ->> 'nome'), 'Cigana=3 Lua=6 Neblina=5 Sem=- Vera=5'
    FROM jsonb_array_elements(j -> 'receptoras') e JOIN eq ON eq.id = (e ->> 'id')::uuid;
  FOR r IN SELECT * FROM (VALUES
      ('antes do dia', 'Cigana', 'CONFIRMAR: Cigana ovulou há 3 dias; a receptora costuma estar pronta do 4º ao 8º dia.'),
      ('nova demais', 'Neblina', 'CONFIRMAR: Neblina tem menos de 30 meses, a idade mínima da receptora na ABQM.'),
      ('sem ovulação', 'Sem', 'CONFIRMAR: Sem não tem ovulação lançada neste ciclo.'),
      ('a própria doadora', 'Pérola', 'Pérola é a própria doadora deste embrião.'),
      ('quem não é receptora', 'Safira', 'Safira não está marcada como receptora. Mude o papel dela na ficha.')
    ) v(caso, egua, esperado) LOOP
    BEGIN PERFORM public.haras_embriao_transferir('zze-tr' || r.caso, jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = r.egua), 'data', hoje)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('transferência recusa ' || r.caso, msg, r.esperado);
  END LOOP;
  BEGIN PERFORM public.haras_embriao_transferir('zze-t0', jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje - 1)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('transferência antes da coleta', msg, 'A transferência é anterior à coleta do embrião ' || cod1 || '. Confira o dia.');
  j := public.haras_embriao_transferir('zze-t1', jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje, 'veterinario', 'Dra. Ana'));
  INSERT INTO zz(n, obt, esp) SELECT 'a transferência vira evento da receptora', concat_ws('/', e.tipo_evento, e.metodo_cobertura, e.doadora_brinco, e.embriao_identificacao = cod1, e.touro, e.tecnico, e.data_parto_previsto - hoje), concat_ws('/', 'IATF/TE/ZZE-PÉROLA/t/Trovão/Dra. Ana', gest - 7)
    FROM eventos_reprodutivos e WHERE e.id = (j ->> 'evento_id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'receptora com embrião espera o ultrassom', concat_ws(' ', passo, passo_data - hoje, dia_zero - hoje), 'ultrassom 7 -7' FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Lua'));
  j := public.haras_embriao_transferir('zze-t1', jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje));
  INSERT INTO zz(n, obt, esp) VALUES ('reenvio da transferência não duplica', j ->> 'duplicado', 'true');
  BEGIN PERFORM public.haras_embriao_transferir('zze-t2', jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Vera'), 'data', hoje)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('mesmo embrião não vai duas vezes', msg, 'O embrião ' || cod1 || ' já foi transferido.');
  BEGIN PERFORM public.haras_embriao_transferir('zze-t3', jsonb_build_object('embriao_id', e2, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('receptora com embrião não recebe outro', left(msg, 46), 'Lua já recebeu embrião ou foi coberta em ' || to_char(hoje, 'DD/MM'));

  -- desfazer devolve o embrião; transferir de novo
  PERFORM public.haras_embriao_acao(e1, 'desfazer');
  INSERT INTO zz(n, obt, esp) SELECT 'desfazer devolve o embrião e a receptora', concat_ws(' ', e ->> 'situacao', (SELECT passo FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Lua')))), 'disponivel receptora'
    FROM jsonb_array_elements(public.haras_embrioes(f) -> 'embrioes') e WHERE e ->> 'id' = e1::text;
  PERFORM public.haras_embriao_transferir('zze-t4', jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje));
  -- congelar, descartar, voltar
  PERFORM public.haras_embriao_acao(e2, 'congelar'); PERFORM public.haras_embriao_acao(e3, 'congelar'); PERFORM public.haras_embriao_acao(e3, 'descartar');
  SELECT string_agg(e ->> 'situacao', ',' ORDER BY e ->> 'codigo') INTO msg FROM jsonb_array_elements(public.haras_embrioes(f) -> 'embrioes') e WHERE e ->> 'coleta_id' = col::text;
  INSERT INTO zz(n, obt, esp) VALUES ('situação de cada embrião', msg, 'aguardando,congelado,descartado');
  PERFORM public.haras_embriao_acao(e3, 'voltar');
  INSERT INTO zz(n, obt, esp) SELECT 'voltar do descarte mantém o congelado', concat_ws(' ', descartado_em IS NULL, congelado_em = hoje), 't t' FROM embrioes WHERE id = e3;
  PERFORM public.haras_embriao_acao(e3, 'voltar');
  INSERT INTO zz(n, obt, esp) SELECT 'voltar de novo descongela', (congelado_em IS NULL)::text, 'true' FROM embrioes WHERE id = e3;
  BEGIN PERFORM public.haras_embriao_acao(e1, 'descartar'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('transferido não se descarta', msg, 'O embrião ' || cod1 || ' já foi transferido.');
  BEGIN PERFORM public.haras_embriao_acao(col, 'excluir_coleta'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('coleta com embrião transferido não sai', msg, 'Um embrião desta coleta já foi transferido. Desfaça a transferência antes de excluir a coleta.');

  j := public.haras_embrioes(f) -> 'resumo';
  INSERT INTO zz(n, obt, esp) VALUES ('números dos embriões', concat_ws(' ', j ->> 'coletas', j ->> 'com_embriao', j ->> 'transferidos', j ->> 'congelados', j ->> 'examinados', j ->> 'confirmados'), '2 1 1 1 0 0');
  j := public.haras_reproducao_resumo(f);
  INSERT INTO zz(n, obt, esp) VALUES ('coleta e transferência não entram na taxa das matrizes', ((j ->> 'cobertas')::int - (antes ->> 'cobertas')::int)::text, '1');
  RESET ROLE;

  -- o tempo passa: tudo vai 30 dias para trás e o ultrassom confirma
  ALTER TABLE eventos_reprodutivos DISABLE TRIGGER USER; ALTER TABLE eguas_controles DISABLE TRIGGER USER;
  UPDATE eventos_reprodutivos SET data_evento = data_evento - 30, data_cobertura = data_cobertura - 30, data_parto_previsto = data_parto_previsto - 30, created_at = created_at - interval '30 days' WHERE animal_id IN (SELECT id FROM eq);
  UPDATE eguas_controles SET data = data - 30, created_at = created_at - interval '30 days' WHERE animal_id IN (SELECT id FROM eq);
  ALTER TABLE eventos_reprodutivos ENABLE TRIGGER USER; ALTER TABLE eguas_controles ENABLE TRIGGER USER;
  SET LOCAL ROLE authenticated;
  PERFORM public.haras_ultrassom_salvar('zze-u1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Lua'), 'data', hoje - 15, 'prenhe', true));
  INSERT INTO zz(n, obt, esp) SELECT 'a idade da prenhez conta do embrião', concat_ws(' ', e.dias_gestacao, e.data_parto_previsto - hoje), concat_ws(' ', 22, gest - 37)
    FROM eventos_reprodutivos e WHERE e.animal_id = (SELECT id FROM eq WHERE nome = 'Lua') AND e.resultado = 'Prenha' AND e.deleted_at IS NULL;
  INSERT INTO zz(n, obt, esp) SELECT 'a prenhez mostra de quem é o embrião', concat_ws('/', e ->> 'garanhao_nome', e ->> 'doadora_nome', e ->> 'embriao' = cod1), 'Trovão/Pérola/t' FROM jsonb_array_elements(public.haras_prenhezes(f)) e WHERE e ->> 'nome' = 'Lua';
  j := public.haras_embrioes(f);
  INSERT INTO zz(n, obt, esp) SELECT 'embrião confirmado', concat_ws(' ', e ->> 'situacao', (e ->> 'parto_previsto')::date - hoje), concat_ws(' ', 'confirmada', gest - 37) FROM jsonb_array_elements(j -> 'embrioes') e WHERE e ->> 'id' = e1::text;
  INSERT INTO zz(n, obt, esp) VALUES ('taxa da transferência', concat_ws(' de ', j -> 'resumo' ->> 'confirmados', j -> 'resumo' ->> 'examinados'), '1 de 1');
  BEGIN PERFORM public.haras_embriao_acao(e1, 'desfazer'); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('não desfaz com ultrassom depois', msg, 'A receptora já tem lançamento depois da transferência. Exclua o mais novo antes de desfazer.');
  INSERT INTO zz(n, obt, esp) SELECT 'rendimento do sêmen', concat_ws(' ', e ->> 'garanhao_nome', e ->> 'doses', e ->> 'usos', e ->> 'com_resultado', e ->> 'acertos'), 'Trovão 13 1 1 1' FROM jsonb_array_elements(public.haras_semen(f)) e WHERE e ->> 'id' = sem::text;
  -- congelado vai para a segunda receptora, dias depois
  PERFORM public.haras_controle_salvar('zze-o9', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Vera'), 'data', hoje - 6, 'ovulou', true));
  PERFORM public.haras_embriao_transferir('zze-t9', jsonb_build_object('embriao_id', e2, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Vera'), 'data', hoje));
  RESET ROLE;

  -- o parto: a mãe do potro é a doadora, quem pariu é a receptora
  ALTER TABLE eventos_reprodutivos DISABLE TRIGGER USER;
  UPDATE eventos_reprodutivos SET data_evento = data_evento - 310, data_cobertura = data_cobertura - 310, created_at = created_at - interval '310 days' WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Lua');
  ALTER TABLE eventos_reprodutivos ENABLE TRIGGER USER;
  SET LOCAL ROLE authenticated;
  PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento', 'Parto', 'data_evento', hoje, 'status', 'completed', 'resultado', 'Normal', 'crias', jsonb_build_array(jsonb_build_object('brinco', 'ZZE-POTRO', 'sexo', 'M', 'peso_nascimento', 45, 'vivo', true))),
    (SELECT id FROM eq WHERE nome = 'Lua'), 'Normal', '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f), NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'potro de embrião: mãe, receptora, pai, dono e uso', concat_ws('/', m.nome, a.receptora_brinco, a.pai_brinco, a.tipo_concepcao, a.haras_dono, a.haras_uso), 'Pérola/ZZE-LUA/ZZE-TROVÃO/TE/Haras da Serra/criacao'
    FROM animais a LEFT JOIN animais m ON m.id = a.mae_id WHERE a.brinco = 'ZZE-POTRO' AND a.tenant_id = t;
  INSERT INTO zz(n, obt, esp) SELECT 'embrião que nasceu', e ->> 'situacao', 'nasceu' FROM jsonb_array_elements(public.haras_embrioes(f) -> 'embrioes') e WHERE e ->> 'id' = e1::text;

  -- excluir a cobertura pelo controle devolve as doses
  SELECT c.id INTO x FROM eguas_controles c WHERE c.animal_id = (SELECT id FROM eq WHERE nome = 'Pérola') AND c.feito = 'inseminou';
  PERFORM public.haras_controle_excluir(x);
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a inseminação devolve as doses', sum(doses)::text, '15' FROM public.fn_haras_semen(f) WHERE produto_id = sem;
  -- coleta sem embrião transferido sai, e pela tela de eventos também
  SELECT k.id INTO x FROM embrioes_coletas k WHERE k.doadora_id = (SELECT id FROM eq WHERE nome = 'Safira');
  PERFORM public.haras_embriao_acao(x, 'excluir_coleta');
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a coleta reabre o ciclo', concat_ws(' ', (SELECT deleted_at IS NOT NULL FROM embrioes_coletas WHERE id = x), cobertura_data IS NOT NULL), 't t' FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Safira'));
  RESET ROLE;

  -- cancelou: nada é apagado, mas não entra nada novo
  UPDATE saas_tenant_addons SET status = 'canceled', current_period_end = now() - interval '1 day' WHERE id = ta;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM public.haras_coleta_salvar('zze-z1', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'data', hoje, 'embrioes', 1, 'garanhao_nome', 'X')); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'cancelado: guarda e não aceita novo', count(*) || ' ' || msg, '3 O módulo Haras não está contratado.' FROM embrioes m WHERE m.coleta_id = col AND m.deleted_at IS NULL;
  RESET ROLE;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN
      falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': veio [' || coalesce(r.obt, 'nulo') || '], esperado [' || r.esp || ']';
    END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 PARTE 4 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
