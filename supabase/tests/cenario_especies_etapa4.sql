-- Etapa 4: tropa (proposta 20270512100000_tropa).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Os animais daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); r record; a uuid; egua uuid; mula uuid; burro uuid; gar uuid; it_boi uuid; it_cav uuid; rel text := ''; falhas int := 0; msg text;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO zz(n, obt, esp) SELECT 'tropa nasce guardada, no limite dela', situacao || ' ' || criacao_limite, 'guardada tropa' FROM especies WHERE id = 'equino';
  INSERT INTO zz(n, obt, esp) VALUES ('visitante não lê os tipos', has_table_privilege('anon', 'public.especies_tipos', 'select')::text, 'false'),
    ('cliente não muda os tipos', has_table_privilege('authenticated', 'public.especies_tipos', 'insert,update,delete')::text, 'false');
  INSERT INTO zz(n, obt, esp) SELECT 'gado sem tipo', count(*)::text, '0' FROM animais WHERE especie_id = 'bovino' AND tipo_id IS NOT NULL;
  INSERT INTO zz(n, obt, esp) SELECT 'categoria do gado não mudou de nome', count(*)::text, '0'
    FROM animais x WHERE x.especie_id = 'bovino' AND public.fn_categoria_do_animal(x) IN ('Cavalo', 'Égua', 'Garanhão', 'Potro', 'Potra', 'Burro', 'Mula');

  -- só dentro deste teste, que é desfeito no fim
  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  -- limite inventado, só para o cadastro passar
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT p.id, 'tropa', 1000 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) p WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 1000, sem_limite = false;

  FOR r IN SELECT * FROM (VALUES
      ('potro', 'M', 200, false, NULL::text, NULL::text, 'Potro'), ('potra', 'F', 200, false, NULL, NULL, 'Potra'),
      ('egua', 'F', 2000, false, 'Trabalho', NULL, 'Égua'), ('cavalo', 'M', 2000, true, 'Trabalho', NULL, 'Cavalo'),
      ('garanhao', 'M', 2000, false, 'Reprodução', NULL, 'Garanhão'), ('mula', 'F', 2000, false, 'Trabalho', 'muar', 'Mula'),
      ('burro', 'M', 200, false, 'Trabalho', 'muar', 'Burro'), ('jumenta', 'F', 2000, false, 'Trabalho', 'jumento', 'Jumenta')
    ) v(n, sexo, dias, castrado, fin, tipo, esp) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, funcao)
      VALUES (t, f, 'ZZE4-' || r.n, r.n, r.sexo, 'ATIVO', 'Crioulo', r.castrado, r.fin, hoje - r.dias, hoje, 'equino', 'lida', r.tipo, 'Lida') RETURNING id INTO a;
    IF r.n = 'egua' THEN egua := a; ELSIF r.n = 'mula' THEN mula := a; ELSIF r.n = 'burro' THEN burro := a; ELSIF r.n = 'garanhao' THEN gar := a; END IF;
    INSERT INTO zz(n, obt, esp) SELECT 'categoria: ' || r.n, x.categoria || ' / ' || x.tipo_id, r.esp || ' / ' || coalesce(r.tipo, 'cavalo') FROM animais x WHERE x.id = a;
  END LOOP;

  UPDATE animais SET tipo_id = 'jumento' WHERE id = burro;
  INSERT INTO zz(n, obt, esp) SELECT 'trocar o tipo troca a categoria', categoria, 'Jumento' FROM animais WHERE id = burro;
  UPDATE animais SET tipo_id = 'muar' WHERE id = burro;

  BEGIN
    UPDATE animais SET mae_id = mula WHERE brinco = 'ZZE4-potro' AND tenant_id = t; msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('mula não é mãe', (msg LIKE 'Burro e mula não reproduzem%')::text, 'true');
  UPDATE animais SET mae_id = egua, pai_id = gar WHERE brinco = 'ZZE4-potro' AND tenant_id = t;
  INSERT INTO zz(n, obt, esp) SELECT 'égua e garanhão são pais', (mae_id = egua AND pai_id = gar)::text, 'true' FROM animais WHERE brinco = 'ZZE4-potro' AND tenant_id = t;

  -- calendário: cada criação só cobra o que é dela
  INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, tipo, idade_min_meses, intervalo_dias, ativo) VALUES (t, 'ZZE4 raiva', 'zze4 raiva', 'vacina', 0, 365, true) RETURNING id INTO it_boi;
  INSERT INTO calendario_sanitario (tenant_id, nome, titulo_busca, tipo, idade_min_meses, intervalo_dias, ativo, especie_id) VALUES (t, 'ZZE4 raiva', 'zze4 raiva', 'vacina', 0, 365, true, 'equino') RETURNING id INTO it_cav;
  INSERT INTO zz(n, obt, esp) SELECT 'calendário do gado não cobra a tropa, e o contrário', string_agg(DISTINCT x.especie_id || (p.item_id = it_boi)::text, ',' ORDER BY x.especie_id || (p.item_id = it_boi)::text), 'bovinotrue,equinofalse'
    FROM public.fn_sanidade_pendencias_core(t, 30) p JOIN animais x ON x.id = p.animal_id WHERE p.item_id IN (it_boi, it_cav);

  -- cria: tipo pelos pais, nome provisório e raça sem falar de gado
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, castrado, finalidade, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id)
    VALUES (t, f, 'ZZE4-JEGUE', 'M', 'ATIVO', 'Jumento Pêga', false, 'Reprodução', hoje - 2000, hoje - 900, 'equino', 'lida', 'jumento');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, mae_id, pai_brinco)
    VALUES (t, f, 'ZZE4-CRIA', 'F', 'ATIVO', 'Sem raça definida', hoje - 10, hoje, 'equino', 'lida', egua, 'zze4-jegue') RETURNING id INTO a;
  INSERT INTO zz(n, obt, esp) SELECT 'égua com jumento dá mula', tipo_id || ' ' || categoria, 'muar Mula' FROM animais WHERE id = a;
  UPDATE animais SET data_nascimento = hoje - 500 WHERE id = a;
  DELETE FROM animais WHERE id = a;

  INSERT INTO zz(n, obt, esp) SELECT 'potra nova não cobre; égua cobre', string_agg(DISTINCT brinco || ' ' || motivo, ','), 'ZZE4-potra IDADE'
    FROM public.fn_matrizes_inaptas_cobertura(t, ARRAY(SELECT id FROM animais WHERE brinco IN ('ZZE4-potra', 'ZZE4-egua') AND tenant_id = t), hoje);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  BEGIN
    INSERT INTO eventos_reprodutivos (tenant_id, animal_id, tipo_evento, data_evento) VALUES (t, mula, 'Cobertura', hoje); msg := 'aceitou';
  EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('mula não entra em cobertura', (msg LIKE 'Burro e mula não reproduzem%')::text, 'true');
  INSERT INTO zz(n, obt, esp) SELECT 'custo de formação do bezerro não entra no potro', coalesce(sum(c.reproducao), 0)::text, '0'
    FROM public.custo_animais_resumo(t, ARRAY(SELECT id FROM animais WHERE brinco LIKE 'ZZE4-%' AND tenant_id = t)) c;
  INSERT INTO zz(n, obt, esp) SELECT 'a lista de animais traz tipo e função', count(*) FILTER (WHERE tipo_id IS NOT NULL AND funcao = 'Lida')::text, '8'
    FROM vw_animais_metricas_dashboard WHERE brinco LIKE 'ZZE4-%' AND tenant_id = t;

  -- cobertura, parto e baixa pelo caminho das telas
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, touro, touro_animal_id, metodo_cobertura)
    VALUES (t, f, egua, 'Monta', hoje - 345, 'completed', 'ZZE4-garanhao', gar, 'MONTA_NATURAL');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado)
    VALUES (t, f, egua, 'Parto', hoje - 1, 'completed', 'Parto Normal') RETURNING id INTO a;
  PERFORM public.reproducao_criar_cria(a, t, '{"sexo":"M","vivo":true,"peso_nascimento":45}'::jsonb, NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'cria do parto', brinco || ' ' || categoria || ' ' || tipo_id || ' ' || especie_id || ' ' || raca || ' pai ' || coalesce(pai_brinco, '-'),
      'CRIA-ZZE4-egua-' || to_char(hoje - 1, 'YY') || ' Potro cavalo equino Crioulo pai ZZE4-garanhao' FROM animais WHERE parto_evento_id = a;

  -- pelas mesmas funções que as telas e a fila sem sinal chamam
  PERFORM public.register_health_event(json_build_array(json_build_object('tipo', 'casco', 'titulo', 'ZZE4 casqueamento', 'produto', 'Ferradura nova', 'animal_id', mula, 'data_manejo', hoje, 'status', 'REALIZADO'))::json, t, f);
  INSERT INTO zz(n, obt, esp) SELECT 'casqueamento da mula gravado', count(*)::text, '1' FROM sanidade WHERE titulo = 'ZZE4 casqueamento' AND lower(tipo) = 'casco' AND animal_id = mula;
  SELECT id INTO a FROM animais WHERE brinco = 'ZZE4-jumenta' AND tenant_id = t;
  PERFORM public.register_reproduction_event_idem('zze4-monta', jsonb_build_object('tipo_evento', 'Monta', 'data_evento', hoje - 360, 'status', 'completed', 'touro', 'ZZE4-JEGUE', 'metodo_cobertura', 'MONTA_NATURAL'), a, NULL, '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f));
  PERFORM public.register_reproduction_event_idem('zze4-parto', jsonb_build_object('tipo_evento', 'Parto', 'data_evento', hoje - 1, 'status', 'completed', 'resultado', 'Normal', 'crias', jsonb_build_array(jsonb_build_object('sexo', 'F', 'vivo', true, 'peso_nascimento', 30))), a, 'Normal', '[]', jsonb_build_object('tenant_id', t, 'fazenda_id', f));
  INSERT INTO zz(n, obt, esp) SELECT 'parto da jumenta pela tela: cria jumenta', count(*) || ' ' || string_agg(tipo_id || ' ' || categoria, ','), '1 jumento Jumenta' FROM animais WHERE mae_id = a;
  PERFORM public.rpc_baixar_animal_idem('zze4-baixa', t, ARRAY[mula], 'MORTE', hoje, 'Cólica', 'Cólica');
  INSERT INTO zz(n, obt, esp) SELECT 'baixa da mula', status, 'MORTO' FROM animais WHERE id = mula;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS NULL OR r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': obtido=' || left(coalesce(r.obt, 'nulo'), 300) || ' esperado=' || left(coalesce(r.esp, 'nulo'), 300); END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 4 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
