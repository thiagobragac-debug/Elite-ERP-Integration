-- Etapa 7, parte 5: potros, registros, prazos e envios do Haras (proposta 20270519100000_haras_potros_e_registros).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais e adicional daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb; p jsonb; x uuid; adic uuid; ev uuid; n0 int; n1 int; reg public.registro_regras;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  CREATE TEMP TABLE eq(nome text PRIMARY KEY, id uuid) ON COMMIT DROP;
  GRANT ALL ON zz, eq TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  -- a conta de teste tem o Haras ligado desde 25/12/2026: o cenário começa sem ele e contrata mais adiante
  DELETE FROM saas_tenant_addons k USING saas_addons q WHERE k.tenant_id = t AND q.id = k.addon_id AND q.metadata ->> 'module_id' = 'Haras';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  INSERT INTO zz(n, obt, esp) SELECT 'visitante não chama ' || q.proname, has_function_privilege('anon', q.oid, 'execute')::text, 'false'
    FROM pg_proc q WHERE q.pronamespace = 'public'::regnamespace
     AND q.proname IN ('haras_registros', 'haras_registro_enviar', 'haras_registro_desfazer', 'haras_regra_salvar', 'haras_potros', 'haras_doma_salvar', 'fn_repro_desfecho');
  INSERT INTO zz(n, obt, esp) SELECT 'tabela ' || k || ': visitante não lê e cliente não grava', concat_ws(' ', has_table_privilege('anon', 'public.' || k, 'select'), has_table_privilege('authenticated', 'public.' || k, 'insert'),
      has_table_privilege('authenticated', 'public.' || k, 'update'), has_table_privilege('authenticated', 'public.' || k, 'delete')), 'f f f f' FROM unnest(ARRAY['registro_regras', 'registro_envios', 'animais_domas']) k;

  -- ── contas de prazo, com datas dos regulamentos ──
  FOR r IN SELECT * FROM (VALUES
      ('Quarto de Milha', '2026-06-30'::date, '2026-08-15', '2026-12-27'), ('Quarto de Milha', '2026-07-01', '2027-02-15', '2026-12-28'), ('Quarto de Milha', '2026-07-05', '2027-02-15', '2027-01-01'),
      ('Paint Horse', '2026-08-31', '2027-02-15', '2027-02-28'), ('Puro-Sangue Inglês', '2026-10-10', '2027-03-05', '2026-12-31'), ('Puro-Sangue Inglês', '2026-12-01', '2027-03-05', '2027-02-28'),
      ('Mangalarga Marchador', '2026-09-01', '2026-12-30', '2026-12-30')
    ) v(raca, dia, cobertura, nascimento) LOOP
    SELECT * INTO reg FROM registro_regras WHERE tenant_id IS NULL AND raca = r.raca;
    INSERT INTO zz(n, obt, esp) VALUES ('prazos de ' || r.raca || ' em ' || r.dia, concat_ws(' ', public.fn_registro_prazo_cobertura(reg, r.dia), public.fn_registro_prazo_nascimento(reg, r.dia)), r.cobertura || ' ' || r.nascimento);
  END LOOP;

  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT q.id, 'tropa', 60 FROM tenants k CROSS JOIN LATERAL public.fn_plano_limites(k.plano) q WHERE k.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 60, sem_limite = false;
  FOR r IN SELECT * FROM (VALUES
      -- nome, sexo, papel, dias de vida, raça, tipo, registro, desmamado há, dono
      ('Trovão', 'M', 'garanhao', 2500, 'Quarto de Milha', 'cavalo', 'P1', NULL::int, NULL), ('Pega', 'M', 'garanhao', 2500, 'Jumento Pêga', 'jumento', NULL, NULL, NULL),
      ('Aurora', 'F', 'matriz', 2500, 'Quarto de Milha', 'cavalo', 'P2', NULL, NULL), ('Brisa', 'F', 'matriz', 2500, 'Quarto de Milha', 'cavalo', 'P3', NULL, NULL),
      ('Canela', 'F', 'matriz', 2500, 'Mangalarga Marchador', 'cavalo', 'M1', NULL, 'Haras da Serra'), ('Mula', 'F', 'matriz', 2500, 'Quarto de Milha', 'cavalo', 'P4', NULL, NULL),
      ('Vazia', 'F', 'matriz', 2500, 'Quarto de Milha', 'cavalo', 'P5', NULL, NULL), ('Receptora', 'F', 'receptora', 2500, 'Quarto de Milha', 'cavalo', NULL, NULL, NULL),
      ('Pérola', 'F', 'doadora', 2500, 'Quarto de Milha', 'cavalo', 'P6', NULL, NULL), ('Crioula', 'F', 'matriz', 2500, 'Crioulo', 'cavalo', NULL, NULL, NULL),
      ('Jasmim', 'F', NULL, 173, 'Quarto de Milha', 'cavalo', NULL, NULL, NULL), ('Duque', 'M', NULL, 420, 'Quarto de Milha', 'cavalo', NULL, 200, NULL),
      ('Nobre', 'M', NULL, 900, 'Quarto de Milha', 'cavalo', 'P7', 700, NULL), ('Pampa', 'M', NULL, 100, 'Crioulo', 'cavalo', NULL, NULL, NULL),
      ('Burrinho', 'M', NULL, 120, 'Quarto de Milha', 'muar', NULL, NULL, NULL), ('Mestiço', 'M', NULL, 130, 'Sem raça definida', 'cavalo', NULL, NULL, NULL), ('Lidador', 'M', NULL, 150, 'Quarto de Milha', 'cavalo', NULL, NULL, NULL)
    ) v(nome, sexo, papel, dias, raca, tipo, registro, desmama, dono) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, haras_papel, registro_associacao, data_desmama, haras_dono)
      VALUES (t, f, 'ZZP-' || upper(r.nome), r.nome, r.sexo, 'ATIVO', r.raca, hoje - r.dias, hoje - least(r.dias, 390), 'equino', 'lida', r.tipo, CASE r.nome WHEN 'Lidador' THEN 'lida' ELSE 'criacao' END, r.papel, r.registro, hoje - r.desmama, r.dono)
      RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZP Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":40,"criacao":"haras"}') RETURNING id INTO adic;

  FOR r IN SELECT * FROM (VALUES ('doma', $q$SELECT public.haras_doma_salvar((SELECT id FROM eq WHERE nome = 'Duque'), jsonb_build_object('inicio', public.fn_hoje()))$q$),
      ('prazo', $q$SELECT public.haras_regra_salvar('Crioulo', '{"associacao":"ABCCC","nascimento_como":"dias","nascimento_prazo":90}')$q$),
      ('envio', $q$SELECT public.haras_registro_enviar('[{"tipo":"nascimento"}]', jsonb_build_object('enviado_em', public.fn_hoje()))$q$)) v(caso, sql) LOOP
    BEGIN EXECUTE r.sql; msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('sem Haras não grava ' || r.caso, msg, 'O módulo Haras não está contratado.');
  END LOOP;
  INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active');

  SET LOCAL ROLE authenticated;
  -- ── coberturas: segue coberta, repetida, vazia, jumento, receptora ──
  FOR r IN SELECT * FROM (VALUES ('Aurora', 70, 'Trovão'), ('Aurora', 40, 'Trovão'), ('Brisa', 60, 'Trovão'), ('Canela', 100, 'Trovão'), ('Mula', 50, 'Pega'), ('Vazia', 45, 'Trovão'), ('Pérola', 28, 'Trovão')) v(egua, ha, pai) LOOP
    PERFORM public.haras_controle_salvar('zzp-c-' || r.egua || r.ha, jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = r.egua), 'data', hoje - r.ha, 'feito', 'cobriu', 'ovulou', true, 'garanhao_id', (SELECT id FROM eq WHERE nome = r.pai)));
  END LOOP;
  PERFORM public.haras_ultrassom_salvar('zzp-u1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Vazia'), 'data', hoje - 25, 'prenhe', false));
  PERFORM public.haras_ultrassom_salvar('zzp-u2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Brisa'), 'data', hoje - 30, 'prenhe', true));
  j := public.haras_coleta_salvar('zzp-k1', jsonb_build_object('doadora_id', (SELECT id FROM eq WHERE nome = 'Pérola'), 'data', hoje - 21, 'embrioes', 2, 'congelar', true, 'confirmar', true));

  j := public.haras_registros(f);
  INSERT INTO zz(n, obt, esp) SELECT 'coberturas a comunicar', string_agg(k ->> 'nome', ',' ORDER BY k ->> 'nome'), 'Aurora,Brisa,Canela,Pérola' FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'cobertura';
  INSERT INTO zz(n, obt, esp) SELECT 'só a última cobertura da égua', count(*) || ' ' || min(k ->> 'dia'), '1 ' || (hoje - 40) FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'cobertura' AND k ->> 'nome' = 'Aurora';
  INSERT INTO zz(n, obt, esp) SELECT 'Mangalarga Marchador: 120 dias, só o dono da égua, atraso perde', concat_ws(' ', k ->> 'associacao', k ->> 'prazo', k ->> 'so_dono', k ->> 'perde', k ->> 'dono', k ->> 'garanhao'), 'ABCCMM ' || (hoje + 20) || ' true true Haras da Serra Trovão'
    FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'cobertura' AND k ->> 'nome' = 'Canela';
  INSERT INTO zz(n, obt, esp) SELECT 'doadora: uma cobertura com os dois embriões', array_length(string_to_array(k ->> 'embrioes', ', '), 1)::text, '2' FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'cobertura' AND k ->> 'nome' = 'Pérola';
  INSERT INTO zz(n, obt, esp) SELECT 'embrião congelado: seis meses da cobertura', count(*) || ' ' || min(k ->> 'prazo'), '2 ' || (hoje - 28 + interval '6 months')::date FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'embriao_congelado';
  INSERT INTO zz(n, obt, esp) SELECT 'potros a registrar (muar, mestiço, registrado e Lida ficam de fora)', string_agg(concat_ws(' ', k ->> 'nome', coalesce(k ->> 'prazo', 'sem prazo')), ',' ORDER BY k ->> 'nome'),
      'Duque ' || (hoje - 240) || ',Jasmim ' || (hoje + 7) || ',Pampa sem prazo' FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'nascimento';
  INSERT INTO zz(n, obt, esp) VALUES ('números', concat_ws(' ', j -> 'resumo' ->> 'precisam', j -> 'resumo' ->> 'em_dia', j -> 'resumo' ->> 'com_dna'), '13 8 0');
  INSERT INTO zz(n, obt, esp) SELECT 'raças do plantel sem prazo aparecem', string_agg(k ->> 'raca', ',' ORDER BY k ->> 'raca'), 'Crioulo,Jumento Pêga' FROM jsonb_array_elements(j -> 'regras') k WHERE (k ->> 'no_plantel')::boolean AND k ->> 'associacao' IS NULL;

  -- ── marcar envio ──
  FOR r IN SELECT * FROM (VALUES
      ('sem dia', '{}'::jsonb, 'Confira o dia do envio: a data não pode ficar vazia nem ser futura.'), ('no futuro', jsonb_build_object('enviado_em', hoje + 1), 'Confira o dia do envio: a data não pode ficar vazia nem ser futura.'),
      ('antes de nascer', jsonb_build_object('enviado_em', hoje - 180), 'O envio de Jasmim é anterior ao fato comunicado (' || to_char(hoje - 173, 'DD/MM/YYYY') || '). Confira o dia.')) v(caso, dados, esperado) LOOP
    BEGIN PERFORM public.haras_registro_enviar(jsonb_build_array(jsonb_build_object('tipo', 'nascimento', 'animal_id', (SELECT id FROM eq WHERE nome = 'Jasmim'))), r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('envio recusa ' || r.caso, msg, r.esperado);
  END LOOP;
  BEGIN PERFORM public.haras_registro_enviar(jsonb_build_array(jsonb_build_object('tipo', 'nascimento', 'animal_id', (SELECT id FROM eq WHERE nome = 'Nobre'))), jsonb_build_object('enviado_em', hoje)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('envio recusa quem já tem registro', msg, 'Um dos itens não está mais pendente. Atualize a tela e tente de novo.');
  n0 := public.haras_registro_enviar((SELECT jsonb_agg(k) FROM jsonb_array_elements(j -> 'pendencias') k WHERE k ->> 'tipo' = 'cobertura' AND k ->> 'nome' <> 'Canela'), jsonb_build_object('enviado_em', hoje, 'protocolo', 'A-1'));
  PERFORM public.haras_registro_enviar(jsonb_build_array(jsonb_build_object('tipo', 'nascimento', 'animal_id', (SELECT id FROM eq WHERE nome = 'Jasmim'))), jsonb_build_object('enviado_em', hoje));
  PERFORM public.haras_registro_enviar(jsonb_build_array(jsonb_build_object('tipo', 'nascimento', 'animal_id', (SELECT id FROM eq WHERE nome = 'Pampa'))), '{"dispensado":true,"observacao":"vai ser vendido"}');
  j := public.haras_registros(f);
  INSERT INTO zz(n, obt, esp) SELECT 'enviados saem das pendências', n0 || ' ' || string_agg(k ->> 'nome', ',' ORDER BY k ->> 'nome'), '3 Canela,Duque,Pérola,Pérola' FROM jsonb_array_elements(j -> 'pendencias') k;
  INSERT INTO zz(n, obt, esp) SELECT 'enviados guardam prazo e protocolo', concat_ws(' ', count(*), count(*) FILTER (WHERE k ->> 'protocolo' = 'A-1'), count(*) FILTER (WHERE (k ->> 'dispensado')::boolean), max(k ->> 'prazo') FILTER (WHERE k ->> 'nome' = 'Jasmim')), '5 3 1 ' || (hoje + 7) FROM jsonb_array_elements(j -> 'enviados') k;
  INSERT INTO zz(n, obt, esp) VALUES ('quem não vai a registro sai da conta', concat_ws(' ', j -> 'resumo' ->> 'precisam', j -> 'resumo' ->> 'em_dia'), '12 9');
  BEGIN PERFORM public.haras_registro_enviar(jsonb_build_array(jsonb_build_object('tipo', 'nascimento', 'animal_id', (SELECT id FROM eq WHERE nome = 'Jasmim'))), jsonb_build_object('enviado_em', hoje)); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('o mesmo envio não entra duas vezes', msg, 'Um dos itens não está mais pendente. Atualize a tela e tente de novo.');
  PERFORM public.haras_registro_desfazer((SELECT (k ->> 'id')::uuid FROM jsonb_array_elements(j -> 'enviados') k WHERE k ->> 'nome' = 'Jasmim'));
  INSERT INTO zz(n, obt, esp) SELECT 'desfazer volta para as pendências', count(*)::text, '1' FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') k WHERE k ->> 'nome' = 'Jasmim';

  -- ── prazos da conta ──
  FOR r IN SELECT * FROM (VALUES
      ('sem associação', '{"nascimento_como":"dias","nascimento_prazo":90}'::jsonb, 'Informe a associação.'), ('sem prazo nenhum', '{"associacao":"ABCCC"}', 'Informe ao menos um prazo: o da cobertura ou o do potro.'),
      ('dias demais', '{"associacao":"ABCCC","nascimento_como":"dias","nascimento_prazo":900}', 'Confira o prazo do potro: até 730 dias ou 24 meses.'),
      ('dia que não existe', '{"associacao":"ABCCC","cobertura_como":"semestre","cobertura_limite_1":"08-32","cobertura_limite_2":"02-15"}', 'Confira o último dia para comunicar as coberturas de cada semestre.'),
      ('limite dentro do semestre', '{"associacao":"ABCCC","cobertura_como":"semestre","cobertura_limite_1":"05-10","cobertura_limite_2":"02-15"}', 'O último dia do 1º semestre precisa ser depois de 30 de junho.')) v(caso, dados, esperado) LOOP
    BEGIN PERFORM public.haras_regra_salvar('Crioulo', r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('prazo recusa ' || r.caso, msg, r.esperado);
  END LOOP;
  PERFORM public.haras_regra_salvar('quarto de milha', '{"associacao":"ABQM","cobertura_como":"dias","cobertura_dias":60,"nascimento_como":"meses","nascimento_prazo":9}');
  INSERT INTO zz(n, obt, esp) SELECT 'prazo da conta vale no lugar do pronto', concat_ws(' ', k ->> 'da_conta', k ->> 'pronta', k ->> 'nascimento_prazo'), 'true true 9' FROM jsonb_array_elements(public.haras_registros(f) -> 'regras') k WHERE lower(k ->> 'raca') = 'quarto de milha';
  INSERT INTO zz(n, obt, esp) SELECT 'o prazo do potro muda junto', k ->> 'prazo', (hoje - 173 + interval '9 months')::date::text FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') k WHERE k ->> 'nome' = 'Jasmim';
  PERFORM public.haras_regra_salvar('Quarto de Milha', NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'voltar ao que vem pronto', concat_ws(' ', k ->> 'da_conta', k ->> 'nascimento_prazo'), 'false 180' FROM jsonb_array_elements(public.haras_registros(f) -> 'regras') k WHERE lower(k ->> 'raca') = 'quarto de milha';

  -- ── potros ──
  j := public.haras_potros(f);
  INSERT INTO zz(n, obt, esp) SELECT 'potros por etapa', string_agg(concat_ws(' ', k ->> 'nome', k ->> 'etapa', k ->> 'registro'), ',' ORDER BY k ->> 'nome'),
      'Burrinho ao_pe nao_vai,Duque desmamado falta,Jasmim ao_pe falta,Mestiço ao_pe nao_vai,Nobre desmamado registrado,Pampa ao_pe nao_vai' FROM jsonb_array_elements(j -> 'potros') k;
  INSERT INTO zz(n, obt, esp) SELECT 'desmama prevista', k ->> 'desmama_prevista', (hoje - 173 + (SELECT desmama_ajuste_dias FROM especies WHERE id = 'equino'))::text FROM jsonb_array_elements(j -> 'potros') k WHERE k ->> 'nome' = 'Jasmim';
  INSERT INTO zz(n, obt, esp) VALUES ('sete meses de histórico, o último é hoje', jsonb_array_length(j -> 'serie') || ' ' || (j -> 'serie' -> 6 ->> 'potros'), '7 6');
  FOR r IN SELECT * FROM (VALUES
      ('ao pé da mãe', 'Jasmim', jsonb_build_object('inicio', hoje), 'Jasmim ainda está ao pé da mãe. Lance a desmama antes da doma.'), ('sem início', 'Duque', '{}', 'Confira o início da doma: a data não pode ficar vazia nem ser futura.'),
      ('fim antes do início', 'Duque', jsonb_build_object('inicio', hoje - 5, 'fim', hoje - 9), 'O fim da doma não pode ser antes do início.'), ('fim futuro', 'Duque', jsonb_build_object('inicio', hoje - 5, 'fim', hoje + 9), 'O fim da doma não pode ser futuro. Use a previsão.'),
      ('cavalo de Lida', 'Lidador', jsonb_build_object('inicio', hoje), 'Lidador está na Lida. Passe para a Criação antes de lançar a doma.')) v(caso, nome, dados, esperado) LOOP
    BEGIN PERFORM public.haras_doma_salvar((SELECT id FROM eq WHERE eq.nome = r.nome), r.dados); msg := 'aceitou'; EXCEPTION WHEN raise_exception THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('doma recusa ' || r.caso, msg, r.esperado);
  END LOOP;
  PERFORM public.haras_doma_salvar((SELECT id FROM eq WHERE nome = 'Nobre'), jsonb_build_object('inicio', hoje - 40, 'previsao', hoje + 30, 'domador', 'Zé'));
  SELECT k INTO p FROM jsonb_array_elements(public.haras_potros(f) -> 'potros') k WHERE k ->> 'nome' = 'Nobre';
  INSERT INTO zz(n, obt, esp) VALUES ('em doma', concat_ws(' ', p ->> 'etapa', p -> 'doma' ->> 'domador', p -> 'doma' ->> 'previsao'), 'doma Zé ' || (hoje + 30));
  PERFORM public.haras_doma_salvar((SELECT id FROM eq WHERE nome = 'Nobre'), jsonb_build_object('inicio', hoje - 40, 'fim', hoje));
  INSERT INTO zz(n, obt, esp) SELECT 'doma terminada: pronto, sem linha repetida', concat_ws(' ', k ->> 'etapa', (SELECT count(*) FROM animais_domas WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Nobre'))), 'pronto 1' FROM jsonb_array_elements(public.haras_potros(f) -> 'potros') k WHERE k ->> 'nome' = 'Nobre';
  PERFORM public.haras_doma_salvar((SELECT id FROM eq WHERE nome = 'Nobre'), NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'tirar a doma volta para desmamado', k ->> 'etapa', 'desmamado' FROM jsonb_array_elements(public.haras_potros(f) -> 'potros') k WHERE k ->> 'nome' = 'Nobre';
  RESET ROLE;

  -- ── cria de embrião: a mãe é a doadora do embrião, mesmo com outro animal de brinco igual em outra fazenda ──
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZP Outra') RETURNING id INTO x;
  -- como na conclusão do romaneio de transferência
  PERFORM set_config('app.romaneio_estorno', '1', true);
  UPDATE animais SET fazenda_id = x WHERE id = (SELECT id FROM eq WHERE nome = 'Pampa');
  PERFORM set_config('app.romaneio_estorno', '', true);
  INSERT INTO zz(n, obt, esp) SELECT 'quem muda de fazenda leva o envio', concat_ws(' ', count(*) FILTER (WHERE q.l = 'p'), count(*) FILTER (WHERE q.l = 'e'), jsonb_array_length(public.haras_registros(f) -> 'enviados')), '0 1 3'
    FROM (SELECT 'p' l, k FROM jsonb_array_elements(public.haras_registros(x) -> 'pendencias') k UNION ALL SELECT 'e', k FROM jsonb_array_elements(public.haras_registros(x) -> 'enviados') k) q WHERE q.k ->> 'nome' = 'Pampa';
  INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, created_at)
    VALUES (t, x, 'ZZP-PÉROLA', 'Outra Pérola', 'F', 'ATIVO', 'Crioulo', hoje - 2500, hoje - 390, 'equino', 'lida', 'cavalo', 'criacao', now() - interval '3 years');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, metodo_cobertura, touro, touro_animal_id, doadora_brinco)
    VALUES (t, f, (SELECT id FROM eq WHERE nome = 'Receptora'), 'IATF', hoje - 335, 'completed', 'TE', 'Trovão', (SELECT id FROM eq WHERE nome = 'Trovão'), 'ZZP-PÉROLA') RETURNING id INTO ev;
  UPDATE embrioes SET evento_id = ev, congelado_em = NULL WHERE id = (SELECT m.id FROM embrioes m JOIN embrioes_coletas k ON k.id = m.coleta_id WHERE k.doadora_id = (SELECT id FROM eq WHERE nome = 'Pérola') ORDER BY m.codigo LIMIT 1);
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, (SELECT id FROM eq WHERE nome = 'Receptora'), 'Parto', hoje - 2, 'completed', 'Normal') RETURNING id INTO ev;
  PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":"ZZP-CRIA","sexo":"M"}', NULL);
  INSERT INTO zz(n, obt, esp) SELECT 'mãe da cria de embrião', concat_ws(' ', a.mae_id = (SELECT id FROM eq WHERE nome = 'Pérola'), a.raca, a.tipo_concepcao), 't Quarto de Milha TE' FROM animais a WHERE a.brinco = 'ZZP-CRIA' AND a.tenant_id = t;
  INSERT INTO zz(n, obt, esp) SELECT 'gestação dentro do normal não pede vistoria', count(*)::text, '0' FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') k WHERE k ->> 'tipo' = 'vistoria';
  UPDATE eventos_reprodutivos SET data_evento = hoje - 300 WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Receptora') AND tipo_evento = 'IATF';
  INSERT INTO zz(n, obt, esp) SELECT 'gestação curta pede vistoria em 10 dias', concat_ws(' ', k ->> 'gestacao', k ->> 'prazo'), '305 ' || (hoje + 8) FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') k WHERE k ->> 'tipo' = 'vistoria';

  -- ── outra conta não vê nada daqui ──
  PERFORM set_config('request.jwt.claims', '', true);
  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || ': [' || coalesce(r.obt, 'nulo') || '] esperado [' || r.esp || ']'; END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO ETAPA 7 PARTE 5 (rollback): % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END
$caso$;
