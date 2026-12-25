-- Etapa 1, parte 3: gestação, parto, toque, peso ao nascer e desmama pela espécie do animal (migration 20270509130000).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); ins jsonb := jsonb_build_object('tenant_id', t, 'fazenda_id', f);
  esp text; vaca uuid; m uuid; p uuid; e1 uuid; e2 uuid; ev uuid; v uuid; d int; j jsonb; msg text; r record; rel text := ''; falhas int := 0;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  INSERT INTO especies SELECT (jsonb_populate_record(null::public.especies, to_jsonb(e) || '{"id":"zz_equino","nome":"ZZ Equinos","vende_por_arroba":false,
    "gestacao_padrao_dias":340,"gestacao_min_dias":320,"gestacao_max_dias":370,"cobertura_ate_parto_max_dias":380,"intervalo_entre_partos_min_dias":330,
    "parto_min_dias":300,"toque_max_dias":355,"peso_nascer_max_kg":70,"desmama_min_dias":120,"desmama_max_dias":300}')).* FROM especies e WHERE id = 'bovino';
  INSERT INTO especies_racas VALUES ('zz_equino', 'Crioulo', 335), ('zz_equino', 'Angus', 350);

  -- gestação: raça da própria espécie, padrão da espécie, ajuste da fazenda
  FOR r IN SELECT * FROM (VALUES ('Nelore','bovino','290'), ('GUZERA','bovino','289'), (NULL,'bovino','285'), ('Crioulo','bovino','285'), ('crioulo','zz_equino','335'),
      ('Angus','zz_equino','350'), ('Angus','bovino','283'), ('Nelore','zz_equino','340'), (NULL,'zz_equino','340'), ('Nelore','nao_existe',NULL)) x(raca, e, dias) LOOP
    INSERT INTO zz(n, obt, esp) VALUES ('gestação ' || coalesce(r.raca, 'sem raça') || '/' || r.e, public.fn_dias_gestacao(r.raca, t, r.e)::text, r.dias);
  END LOOP;
  UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}') || '{"gestacaoPorRaca":{"nelore":"295","Crioulo":"360"}}')
   WHERE id = (SELECT id FROM fazendas WHERE tenant_id = t ORDER BY created_at, id LIMIT 1);
  INSERT INTO zz(n, obt, esp) VALUES ('ajuste da fazenda vale dentro da faixa da espécie',
    concat_ws(',', public.fn_dias_gestacao('Nelore', t, 'bovino'), public.fn_dias_gestacao('Crioulo', t, 'zz_equino'), public.fn_dias_gestacao('Nelore', t, 'zz_equino'), public.fn_dias_gestacao('Crioulo', t, 'bovino')), '295,360,340,285');
  UPDATE fazendas SET configuracoes = configuracoes #- '{pecuaria,gestacaoPorRaca}' WHERE tenant_id = t;

  FOREACH esp IN ARRAY ARRAY['bovino', 'zz_equino'] LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
      VALUES (t, f, 'ZZ3A' || esp, 'F', 'ATIVO', 'SRD', 420, hoje - 2500, hoje - 1500, esp, 'corte') RETURNING id INTO vaca;

    -- toque: idade máxima
    FOREACH d IN ARRAY ARRAY[300, 301, 355, 356] LOOP
      BEGIN
        PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',hoje - 5,'status','completed','resultado','Prenha','dias_gestacao',d), vaca, 'Prenha', '[]', ins);
        msg := 'aceita'; RAISE EXCEPTION 'ZZDESFAZ';
      EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZDESFAZ' THEN msg := SQLERRM; END IF; END;
      INSERT INTO zz(n, obt, esp) VALUES (esp || ': toque com ' || d || ' dias', msg,
        CASE WHEN d <= CASE esp WHEN 'bovino' THEN 300 ELSE 355 END THEN 'aceita' ELSE 'Dias de gestação inválidos (0 a ' || CASE esp WHEN 'bovino' THEN 300 ELSE 355 END || ').' END);
    END LOOP;

    -- toque sem idade: acha a cobertura na janela da espécie, e a previsão usa a gestação dela
    PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento','Monta','data_evento',hoje - 1000,'status','completed'), vaca, NULL, '[]', ins);
    BEGIN
      ev := public.register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',hoje - 650,'status','completed','resultado','Prenha'), vaca, 'Prenha', '[]', ins);
      SELECT 'cobertura ' || (hoje - data_cobertura) INTO msg FROM eventos_reprodutivos WHERE id = ev;
    EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 21); END;
    INSERT INTO zz(n, obt, esp) VALUES (esp || ': toque 350 dias depois da cobertura', coalesce(msg, 'sem cobertura'), CASE esp WHEN 'bovino' THEN 'GESTACAO_SEM_IDADE: a' ELSE 'cobertura 1000' END);

    -- parto: mínimo desde a cobertura e entre partos
    FOREACH d IN ARRAY ARRAY[239, 240, 299, 300] LOOP
      BEGIN
        PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',hoje - 600,'data_cobertura',hoje - 600 - d,'status','completed','resultado','Normal'), vaca, 'Normal', '[]', ins);
        msg := 'aceita'; RAISE EXCEPTION 'ZZDESFAZ';
      EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZDESFAZ' THEN msg := left(SQLERRM, 52); END IF; END;
      INSERT INTO zz(n, obt, esp) VALUES (esp || ': parto ' || d || ' dias depois da cobertura', msg,
        CASE WHEN d >= CASE esp WHEN 'bovino' THEN 240 ELSE 300 END THEN 'aceita' ELSE left('Parto com ' || d || ' dias desde a cobertura (menos de ' || CASE esp WHEN 'bovino' THEN 240 ELSE 300 END || '):', 52) END);
    END LOOP;
    PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',hoje - 600,'status','completed','resultado','Normal'), vaca, 'Normal', '[]', ins);
    FOREACH d IN ARRAY ARRAY[269, 270, 329, 330] LOOP
      BEGIN
        PERFORM public.register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',hoje - 600 + d,'status','completed','resultado','Normal'), vaca, 'Normal', '[]', ins);
        msg := 'aceita'; RAISE EXCEPTION 'ZZDESFAZ';
      EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZDESFAZ' THEN msg := substring(SQLERRM from 'menos de \d+'); END IF; END;
      INSERT INTO zz(n, obt, esp) VALUES (esp || ': ' || d || ' dias entre partos', msg,
        CASE WHEN d >= CASE esp WHEN 'bovino' THEN 270 ELSE 330 END THEN 'aceita' ELSE 'menos de ' || CASE esp WHEN 'bovino' THEN 270 ELSE 330 END END);
    END LOOP;

    -- peso ao nascer
    FOREACH d IN ARRAY ARRAY[70, 71, 90, 91] LOOP
      BEGIN
        INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, vaca, 'Parto', hoje - 100, 'completed', 'Normal') RETURNING id INTO ev;
        PERFORM public.reproducao_registrar_crias(ev, t, jsonb_build_array(jsonb_build_object('vivo', true, 'sexo', 'Macho', 'brinco', 'ZZ3CRIA', 'peso_nascimento', d)), true, NULL);
        SELECT 'nasceu ' || especie_id INTO msg FROM animais WHERE tenant_id = t AND brinco = 'ZZ3CRIA'; RAISE EXCEPTION 'ZZDESFAZ';
      EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZDESFAZ' THEN msg := SQLERRM; END IF; END;
      INSERT INTO zz(n, obt, esp) VALUES (esp || ': cria com ' || d || ' kg', msg,
        CASE WHEN d <= CASE esp WHEN 'bovino' THEN 90 ELSE 70 END THEN 'nasceu ' || esp ELSE 'Peso ao nascer inválido (0 a ' || CASE esp WHEN 'bovino' THEN 90 ELSE 70 END || ' kg).' END);
    END LOOP;

    -- desmama
    FOREACH d IN ARRAY ARRAY[89, 90, 119, 120, 300, 301, 365, 366] LOOP
      BEGIN
        INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
          VALUES (t, f, 'ZZ3D', 'M', 'ATIVO', 150, hoje - 5 - d, hoje - 5 - d, esp, 'corte') RETURNING id INTO v;
        PERFORM public.registrar_desmama(t, f, hoje - 5, jsonb_build_array(jsonb_build_object('animal_id', v, 'peso', 160)));
        msg := 'aceita'; RAISE EXCEPTION 'ZZDESFAZ';
      EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZDESFAZ' THEN msg := left(SQLERRM, 17); END IF; END;
      INSERT INTO zz(n, obt, esp) VALUES (esp || ': desmama com ' || d || ' dias', msg,
        CASE WHEN d BETWEEN CASE esp WHEN 'bovino' THEN 90 ELSE 120 END AND CASE esp WHEN 'bovino' THEN 365 ELSE 300 END THEN 'aceita' ELSE 'DESMAMA_CONFIRMAR' END);
    END LOOP;

    -- previsão de parto igual na ficha e no painel; matriz prenha segue impedida pela janela da espécie
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
      VALUES (t, f, 'ZZ3P' || esp, 'F', 'ATIVO', NULL, 420, hoje - 2500, hoje - 1500, esp, 'corte') RETURNING id INTO p;
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status) VALUES (t, f, p, 'Monta', hoje - 100, 'completed');
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, p, 'Palpação', hoje - 50, 'completed', 'Prenha') RETURNING id INTO ev;
    INSERT INTO zz(n, obt, esp) VALUES (esp || ': previsão na ficha e no painel',
      (public.animal_ficha_reprodutiva(p)->>'previsao_parto')::date - hoje || ' ' || ((public.reproducao_painel(f, NULL, false, 0, 0, ARRAY[ev], NULL)#>>ARRAY['por_evento', ev::text, 'previsao_parto'])::date - hoje),
      CASE esp WHEN 'bovino' THEN '185 185' ELSE '240 240' END);
    INSERT INTO zz(n, obt, esp) SELECT esp || ': toque positivo impede nova cobertura até', max(d2)::text, CASE esp WHEN 'bovino' THEN '330' ELSE '380' END
      FROM generate_series(300, 400) d2 WHERE EXISTS (SELECT 1 FROM public.fn_matrizes_inaptas_cobertura(t, ARRAY[p], hoje - 50 + d2, ARRAY['PRENHA']));

    -- protocolo: idade de gestação informada no diagnóstico
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, peso_atual, data_nascimento, data_entrada, especie_id, aptidao_id)
      VALUES (t, f, 'ZZ3Q' || esp, 'F', 'ATIVO', NULL, 420, hoje - 2500, hoje - 1500, esp, 'corte') RETURNING id INTO m;
    j := public.iniciar_protocolo_reprodutivo(t, f, NULL, 'ZZ3 ' || esp, 'IATF', hoje - 60, NULL, NULL, NULL, NULL, jsonb_build_array(
      jsonb_build_object('nome_etapa','IA','dia_relativo',0,'data_prevista',hoje - 60,'tipo_acao','ia','obrigatorio',true,'ordem',1,'publico','TODAS'),
      jsonb_build_object('nome_etapa','Toque','dia_relativo',55,'data_prevista',hoje - 5,'tipo_acao','diagnostico','obrigatorio',true,'ordem',2,'publico','TODAS')), ARRAY[m]);
    SELECT id INTO e1 FROM protocolo_etapas WHERE protocolo_id = (j->>'protocolo_id')::uuid AND ordem = 1;
    SELECT id INTO e2 FROM protocolo_etapas WHERE protocolo_id = (j->>'protocolo_id')::uuid AND ordem = 2;
    PERFORM public.executar_etapa_protocolo(e1, t, f, hoje - 60, NULL, ARRAY[m], '[]'::jsonb, '{}'::jsonb, NULL, false, '{"touro":"ZZ3","partida":"P","tecnico":"ZZ"}'::jsonb);
    INSERT INTO zz(n, obt, esp) SELECT esp || ': previsão gravada pela inseminação do protocolo', (max(data_parto_previsto) - (hoje - 60))::text, CASE esp WHEN 'bovino' THEN '285' ELSE '340' END
      FROM eventos_reprodutivos WHERE animal_id = m AND tipo_evento = 'IATF' AND deleted_at IS NULL;
    FOREACH d IN ARRAY ARRAY[300, 355, 356] LOOP
      BEGIN
        PERFORM public.executar_etapa_protocolo(e2, t, f, hoje - 5, NULL, ARRAY[m], '[]'::jsonb, jsonb_build_object(m::text, jsonb_build_object('resultado','Prenha','dias_gestacao',d)), NULL, false, NULL);
        msg := 'aceita'; RAISE EXCEPTION 'ZZDESFAZ';
      EXCEPTION WHEN OTHERS THEN IF SQLERRM <> 'ZZDESFAZ' THEN msg := coalesce(substring(SQLERRM from '\(25 a \d+ dias\)'), SQLERRM); END IF; END;
      INSERT INTO zz(n, obt, esp) VALUES (esp || ': protocolo com ' || d || ' dias', msg,
        CASE WHEN d <= CASE esp WHEN 'bovino' THEN 300 ELSE 355 END THEN 'aceita' ELSE '(25 a ' || CASE esp WHEN 'bovino' THEN 300 ELSE 355 END || ' dias)' END);
    END LOOP;
  END LOOP;

  -- ninguém mais chama a versão antiga, e as permissões ficaram como eram
  INSERT INTO zz(n, obt, esp) SELECT 'funções que chamam a gestação sem espécie', coalesce(string_agg(proname, ','), 'nenhuma'), 'nenhuma'
    FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosrc ~ 'fn_dias_gestacao\([^,()]*,[^,()]*\)';
  INSERT INTO zz(n, obt, esp) SELECT 'visitante sem login', concat_ws(',', has_function_privilege('anon', 'public.fn_dias_gestacao(text,uuid,text)', 'execute'), has_function_privilege('anon', 'public.fn_regras_do_animal(uuid)', 'execute'),
    has_table_privilege('anon', 'public.especies_racas', 'select'), has_table_privilege('authenticated', 'public.especies_racas', 'insert'), has_table_privilege('authenticated', 'public.especies_racas', 'select')), 'f,f,f,f,t';

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; END IF;
    rel := rel || CASE WHEN r.obt IS NOT DISTINCT FROM r.esp THEN 'OK    ' ELSE 'FALHA ' END || r.n || ': ' || left(coalesce(r.obt, 'nulo'), 150) || CASE WHEN r.obt IS DISTINCT FROM r.esp THEN ' (esperado ' || coalesce(r.esp, 'nulo') || ')' ELSE '' END || E'\n';
  END LOOP;
  RAISE EXCEPTION E'CENARIO (rollback) falhas=% de %\n%', falhas, (SELECT count(*) FROM zz), rel;
END
$caso$;
