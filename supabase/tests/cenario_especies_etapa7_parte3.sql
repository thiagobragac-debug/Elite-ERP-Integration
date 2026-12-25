-- Etapa 7, parte 3: acompanhamento, ultrassom, prenhezes e estação do Haras (proposta 20270517100000_haras_reproducao_e_campo).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais e adicional daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb; antes jsonb;
  ta uuid; adic uuid; vaca uuid; outro uuid; ctl uuid; gest int;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  CREATE TEMP TABLE eq(nome text PRIMARY KEY, id uuid) ON COMMIT DROP;
  GRANT ALL ON zz, eq TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  INSERT INTO zz(n, obt, esp) SELECT 'visitante não chama ' || p.proname, has_function_privilege('anon', p.oid, 'execute')::text, 'false'
    FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
     AND p.proname IN ('haras_controle_salvar', 'haras_controle_excluir', 'haras_ultrassom_salvar', 'haras_acompanhamento', 'haras_prenhezes', 'haras_reproducao_resumo', 'fn_haras_ciclo');
  INSERT INTO zz(n, obt, esp) VALUES
    ('visitante não lê os controles', has_table_privilege('anon', 'public.eguas_controles', 'select')::text, 'false'),
    ('cliente não grava controle direto na tabela', has_table_privilege('authenticated', 'public.eguas_controles', 'insert')::text, 'false'),
    ('cliente não altera controle direto na tabela', has_table_privilege('authenticated', 'public.eguas_controles', 'update')::text, 'false');

  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'tropa', 60 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 60, sem_limite = false;
  FOR r IN SELECT * FROM (VALUES
      ('Trovão', 'M', 'cavalo', 'criacao', NULL), ('Barão', 'M', 'jumento', 'criacao', NULL), ('Aurora', 'F', 'cavalo', 'criacao', NULL), ('Brisa', 'F', 'cavalo', 'criacao', NULL),
      ('Canela', 'F', 'cavalo', 'criacao', NULL), ('Dama', 'F', 'cavalo', 'criacao', NULL), ('Estrela', 'F', 'cavalo', 'criacao', NULL), ('Flor', 'F', 'cavalo', 'criacao', NULL),
      ('Gaita', 'F', 'cavalo', 'criacao', NULL), ('Hera', 'F', 'cavalo', 'criacao', NULL), ('Nova', 'F', 'cavalo', 'criacao', NULL), ('Rita', 'F', 'cavalo', 'criacao', 'receptora'),
      ('Rosa', 'F', 'cavalo', 'criacao', 'receptora'), ('Rute', 'F', 'cavalo', 'criacao', 'receptora'), ('Mula', 'F', 'muar', NULL, NULL), ('Lida', 'F', 'cavalo', NULL, NULL)
    ) v(nome, sexo, tipo, uso, papel) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, haras_papel)
      VALUES (t, f, 'ZZR-' || upper(r.nome), r.nome, r.sexo, 'ATIVO', 'Quarto de Milha', hoje - 2500, hoje - 400, 'equino', 'lida', r.tipo, r.uso, r.papel) RETURNING id INTO ctl;
    INSERT INTO eq VALUES (r.nome, ctl);
  END LOOP;
  gest := public.fn_dias_gestacao('Quarto de Milha', t, 'equino');
  SELECT id INTO vaca FROM animais WHERE tenant_id = t AND especie_id = 'bovino' AND sexo = 'F' AND status = 'ATIVO' AND deleted_at IS NULL AND data_nascimento < hoje - 900 LIMIT 1;
  SELECT id INTO outro FROM animais WHERE tenant_id <> t AND deleted_at IS NULL LIMIT 1;

  BEGIN PERFORM public.haras_controle_salvar('zzr-0', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Aurora'), 'data', hoje, 'foliculo_mm', 30)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('sem Haras não lança controle', msg, 'O módulo Haras não está contratado.');
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZR Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":40,"criacao":"haras"}') RETURNING id INTO adic;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active') RETURNING id INTO ta;

  -- daqui em diante como o usuário logado, com as travas de leitura e gravação valendo
  SET LOCAL ROLE authenticated;
  antes := public.haras_reproducao_resumo(f);
  FOR r IN SELECT * FROM (VALUES
      ('c1', 'Aurora', 1, 41, 'forte', false, 'nada', NULL), ('c2', 'Brisa', 1, 38, 'leve', false, 'nada', NULL), ('c3', 'Canela', 1, 30, NULL, false, 'nada', 'Barão'),
      ('c4', 'Dama', 1, 20, 'nao', false, 'nada', NULL), ('c5', 'Estrela', 14, 40, 'forte', false, 'inseminou', 'Trovão'), ('c6', 'Estrela', 13, NULL, NULL, true, 'nada', NULL),
      ('c7', 'Flor', 20, NULL, NULL, true, 'nada', NULL), ('c8', 'Flor', 1, 26, 'nao', false, 'nada', NULL),
      ('c9', 'Hera', 16, NULL, 'forte', false, 'cobriu', 'Barão'), ('c10', 'Hera', 15, NULL, NULL, true, 'nada', NULL),
      ('c11', 'Rita', 6, NULL, NULL, true, 'nada', NULL), ('c12', 'Rosa', 3, NULL, NULL, true, 'nada', NULL), ('c13', 'Rute', 10, NULL, NULL, true, 'nada', NULL)
    ) v(chave, egua, dias, mm, edema, ovulou, feito, garanhao) LOOP
    PERFORM public.haras_controle_salvar('zzr-' || r.chave, jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = r.egua), 'data', hoje - r.dias, 'foliculo_mm', r.mm,
      'edema', r.edema, 'ovulou', r.ovulou, 'feito', r.feito, 'garanhao_id', (SELECT id FROM eq WHERE nome = r.garanhao)));
  END LOOP;
  -- cobertura lançada pelo formulário de sempre, sem controle nenhum
  PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento', 'Monta', 'data_evento', hoje - 10, 'status', 'completed', 'touro', 'Raio, de fora'),
    (SELECT id FROM eq WHERE nome = 'Gaita'), NULL, '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f), NULL);

  -- o próximo passo de cada uma: passo, dias a contar de hoje, até quando
  FOR r IN SELECT * FROM (VALUES
      ('Aurora', 'inseminar 0 -'), ('Brisa', 'controlar 0 -'), ('Canela', 'controlar 1 -'), ('Dama', 'controlar 2 -'), ('Estrela', 'ultrassom 1 -'),
      ('Flor', 'controlar 1 -'), ('Gaita', 'ultrassom 6 -'), ('Hera', 'ultrassom -1 -'), ('Nova', '- - -'),
      ('Rita', 'receptora -2 2'), ('Rosa', 'receptora 1 5'), ('Rute', 'controlar 6 -')
    ) v(egua, esperado) LOOP
    INSERT INTO zz(n, obt, esp) SELECT 'próximo passo de ' || r.egua,
        concat_ws(' ', coalesce(c.passo, '-'), coalesce((c.passo_data - hoje)::text, '-'), coalesce((c.passo_ate - hoje)::text, '-')), r.esperado
      FROM eq LEFT JOIN public.fn_haras_ciclo(f, eq.id) c ON c.animal_id = eq.id WHERE eq.nome = r.egua;
  END LOOP;

  j := public.haras_acompanhamento(f);
  INSERT INTO zz(n, obt, esp) VALUES
    ('a lista traz só as éguas da criação', jsonb_array_length(j -> 'eguas')::text, '12'),
    ('a mais urgente vem primeiro', j -> 'eguas' -> 0 ->> 'nome', 'Rita'),
    ('garanhões para escolher', (SELECT string_agg(g ->> 'nome', ',') FROM jsonb_array_elements(j -> 'garanhoes') g), 'Barão,Trovão');
  INSERT INTO zz(n, obt, esp) SELECT 'garanhão de cada uma', string_agg(e ->> 'nome' || '=' || (e ->> 'garanhao_nome') || CASE WHEN (e ->> 'cria_muar')::boolean THEN '(muar)' ELSE '' END, ' ' ORDER BY e ->> 'nome'),
      'Canela=Barão(muar) Estrela=Trovão Gaita=Raio, de fora Hera=Barão(muar)'
    FROM jsonb_array_elements(j -> 'eguas') e WHERE e ->> 'garanhao_nome' IS NOT NULL;
  INSERT INTO zz(n, obt, esp) SELECT 'sem controle fica fora do acompanhamento', string_agg(e ->> 'nome', ','), 'Nova' FROM jsonb_array_elements(j -> 'eguas') e WHERE NOT (e ->> 'ativa')::boolean;
  INSERT INTO zz(n, obt, esp) SELECT 'a cobertura do controle vira evento', concat_ws('/', e.tipo_evento, e.metodo_cobertura, e.touro, e.data_evento - hoje, e.data_parto_previsto - e.data_evento), concat_ws('/', 'IATF/IA/Trovão/-14', gest)
    FROM eventos_reprodutivos e WHERE e.animal_id = (SELECT id FROM eq WHERE nome = 'Estrela') AND e.deleted_at IS NULL;

  -- mesma chave: a fila do celular reenviou
  j := public.haras_controle_salvar('zzr-c5', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Estrela'), 'data', hoje - 14, 'feito', 'inseminou', 'garanhao_nome', 'Trovão'));
  INSERT INTO zz(n, obt, esp) SELECT 'reenvio não duplica', concat_ws(' ', j ->> 'duplicado', (SELECT count(*) FROM eguas_controles c WHERE c.animal_id = eq.id), (SELECT count(*) FROM eventos_reprodutivos e WHERE e.animal_id = eq.id)), 'true 2 1' FROM eq WHERE nome = 'Estrela';

  -- recusas
  FOR r IN SELECT * FROM (VALUES
      ('mula', 'Mula', jsonb_build_object('foliculo_mm', 30), 'Mula não reproduz: Mula não entra em reprodução.'),
      ('égua da Lida', 'Lida', jsonb_build_object('foliculo_mm', 30), 'Lida está na Lida. Passe para a Criação antes de acompanhar.'),
      ('macho', 'Trovão', jsonb_build_object('foliculo_mm', 30), 'Trovão não é fêmea.'),
      ('nada informado', 'Nova', '{}'::jsonb, 'Informe o folículo, o útero, a ovulação ou o que foi feito.'),
      ('folículo absurdo', 'Nova', jsonb_build_object('foliculo_mm', 400), 'Folículo de 400 mm: confira a medida (5 a 80 mm).'),
      ('cobertura sem garanhão', 'Nova', jsonb_build_object('feito', 'cobriu'), 'Informe o garanhão da cobertura.'),
      ('égua como garanhão', 'Nova', jsonb_build_object('feito', 'cobriu', 'garanhao_id', (SELECT id FROM eq WHERE nome = 'Aurora')), 'O garanhão escolhido não está disponível. Escolha outro ou escreva o nome.'),
      ('dia futuro', 'Nova', jsonb_build_object('foliculo_mm', 30, 'data', hoje + 1), 'Confira o dia: a data não pode ficar vazia nem ser futura.')
    ) v(n, egua, dados, esperado) LOOP
    BEGIN PERFORM public.haras_controle_salvar('zzr-x-' || r.n, jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = r.egua), 'data', hoje) || r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('recusa: ' || r.n, msg, r.esperado);
  END LOOP;
  BEGIN PERFORM public.haras_controle_salvar('zzr-y1', jsonb_build_object('animal_id', coalesce(outro, gen_random_uuid()), 'data', hoje, 'foliculo_mm', 30)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('recusa: animal de outra conta', msg, 'Égua não encontrada. Atualize a tela e tente de novo.');
  INSERT INTO zz(n, obt, esp) SELECT 'recusa não deixa nada gravado', count(*)::text, '0' FROM eguas_controles WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Nova');

  -- ultrassom
  BEGIN PERFORM public.haras_ultrassom_salvar('zzr-u1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Estrela'), 'data', hoje, 'prenhe', true)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('com 13 dias ainda não', substring(msg FROM '^Toque prenha com \d+ dias|o mínimo para este método é \d+') , 'Toque prenha com 13 dias'),
    ('o mínimo da égua é 14', substring(msg FROM 'método é (\d+) dias'), '14');
  BEGIN PERFORM public.haras_ultrassom_salvar('zzr-u2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Nova'), 'data', hoje, 'prenhe', true)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('sem cobertura pede os dias', msg, 'Sem ovulação nem cobertura lançada: informe os dias de prenhez vistos no ultrassom.');
  j := public.haras_ultrassom_salvar('zzr-u3', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Hera'), 'data', hoje, 'prenhe', true, 'gemeos', true));
  INSERT INTO zz(n, obt, esp) VALUES ('os dias contam da ovulação', j ->> 'dias', '15');
  PERFORM public.haras_ultrassom_salvar('zzr-u4', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Nova'), 'data', hoje, 'prenhe', true, 'dias', 45));
  PERFORM public.haras_ultrassom_salvar('zzr-u5', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Gaita'), 'data', hoje, 'prenhe', false));
  INSERT INTO zz(n, obt, esp) SELECT 'situação depois do ultrassom', string_agg(a.situacao_reprodutiva, ',' ORDER BY eq.nome), 'VAZIA,PRENHA,PRENHA' FROM eq JOIN animais a ON a.id = eq.id WHERE eq.nome IN ('Gaita', 'Hera', 'Nova');
  INSERT INTO zz(n, obt, esp) SELECT 'vazia volta a ser controlada amanhã', c.passo || ' ' || (c.passo_data - hoje) || coalesce(c.garanhao_nome, ''), 'controlar 1' FROM public.fn_haras_ciclo(f, (SELECT id FROM eq WHERE nome = 'Gaita')) c;
  j := public.haras_prenhezes(f);
  INSERT INTO zz(n, obt, esp) SELECT 'prenhezes: próximo exame e parto', string_agg(concat_ws(' ', p ->> 'nome', p ->> 'passo', (p ->> 'passo_data')::date - hoje, (p ->> 'parto_previsto')::date - hoje, coalesce(p ->> 'garanhao_nome', '-'), p ->> 'gemeos'), ' | ' ORDER BY p ->> 'nome'),
      format('Hera ultrassom 13 %s Barão true | Nova ultrassom 15 %s - false', gest - 15, gest - 45) FROM jsonb_array_elements(j) p;
  INSERT INTO zz(n, obt, esp) VALUES ('prenhe sai do acompanhamento', jsonb_array_length(public.haras_acompanhamento(f) -> 'eguas')::text, '10');
  BEGIN PERFORM public.haras_controle_salvar('zzr-y2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Hera'), 'data', hoje, 'foliculo_mm', 30)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('prenhe não recebe controle novo', msg, 'Hera está prenhe. Se perdeu a cria, lance antes o ultrassom vazio ou o aborto.');
  PERFORM public.haras_controle_salvar('zzr-y3', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Hera'), 'data', hoje - 14, 'edema', 'nao'));
  INSERT INTO zz(n, obt, esp) SELECT 'controle antigo que chegou depois entra', count(*)::text, '3' FROM eguas_controles WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Hera');

  -- estação: Estrela, Hera e Gaita cobertas; Estrela ainda espera o ultrassom e só Hera emprenhou de cobertura lançada
  j := public.haras_reproducao_resumo(f);
  INSERT INTO zz(n, obt, esp) SELECT 'números da estação', string_agg(((j ->> k)::int - (antes ->> k)::int)::text, '/' ORDER BY o), '3/2/1/1' FROM unnest(ARRAY['cobertas', 'ciclos', 'prenhes', 'prenhezes']) WITH ORDINALITY x(k, o);
  INSERT INTO zz(n, obt, esp) VALUES ('o último mês da série é o total', j -> 'serie' -> -1 ->> 'cobertas', j ->> 'cobertas');

  -- apagar o controle desfaz a cobertura dele
  j := public.haras_controle_salvar('zzr-d1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Aurora'), 'data', hoje, 'feito', 'inseminou', 'garanhao_nome', 'Raio, de fora'));
  INSERT INTO zz(n, obt, esp) SELECT 'inseminou: controla de novo amanhã', a.situacao_reprodutiva || ' ' || c.passo || ' ' || (c.passo_data - hoje), 'COBERTA controlar 1' FROM eq JOIN animais a ON a.id = eq.id CROSS JOIN LATERAL public.fn_haras_ciclo(f, eq.id) c WHERE eq.nome = 'Aurora';
  PERFORM public.haras_controle_excluir((j ->> 'id')::uuid);
  INSERT INTO zz(n, obt, esp) SELECT 'apagou: volta ao que era', a.situacao_reprodutiva || ' ' || c.passo || ' ' || (c.passo_data - hoje), 'NAO_EXPOSTA inseminar 0' FROM eq JOIN animais a ON a.id = eq.id CROSS JOIN LATERAL public.fn_haras_ciclo(f, eq.id) c WHERE eq.nome = 'Aurora';

  -- o gado segue com a regra dele
  BEGIN PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento', 'Palpação', 'data_evento', hoje, 'status', 'completed', 'resultado', 'Prenha', 'dias_gestacao', 20, 'metodo_diagnostico', 'Ultrassonografia'),
      vaca, 'Prenha', '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f), NULL); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('vaca com 20 dias continua recusada', substring(msg FROM '^Toque prenha com \d+ dias'), 'Toque prenha com 20 dias');
  RESET ROLE;

  -- cancelou: nada é apagado, mas não entra nada novo
  UPDATE saas_tenant_addons SET status = 'canceled', current_period_end = now() - interval '1 day' WHERE id = ta;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM public.haras_controle_salvar('zzr-z1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Brisa'), 'data', hoje, 'foliculo_mm', 40)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  RESET ROLE;
  INSERT INTO zz(n, obt, esp) SELECT 'cancelado: guarda e não aceita novo', count(*) || ' ' || msg, '14 O módulo Haras não está contratado.' FROM eguas_controles c JOIN eq ON eq.id = c.animal_id WHERE c.deleted_at IS NULL;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN
      falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': veio [' || coalesce(r.obt, 'nulo') || '], esperado [' || r.esp || ']';
    END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 PARTE 3 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
