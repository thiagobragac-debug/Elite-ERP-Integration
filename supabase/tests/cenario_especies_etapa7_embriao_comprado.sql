-- Etapa 7, embrião comprado de fora (migration 20270522100000_haras_embriao_comprado).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + migration (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223. Animais, fornecedor e valores daqui são inventados para o teste.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := public.fn_hoje(); rel text := ''; falhas int := 0; msg text; r record; j jsonb; k jsonb; x uuid; adic uuid; forn uuid; base jsonb; ini jsonb;
  c1 uuid; c2 uuid; c3 uuid; e1 uuid; e2 uuid; e3 uuid; ev uuid; conta uuid; potro uuid; n0 int; n1 int;
BEGIN
  CREATE TEMP TABLE zz(o serial, n text, obt text, esp text) ON COMMIT DROP;
  CREATE TEMP TABLE eq(nome text PRIMARY KEY, id uuid) ON COMMIT DROP;
  GRANT ALL ON zz, eq TO authenticated; GRANT ALL ON SEQUENCE zz_o_seq TO authenticated;
  DELETE FROM saas_tenant_addons a USING saas_addons q WHERE a.tenant_id = t AND q.id = a.addon_id AND q.metadata ->> 'module_id' = 'Haras';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  INSERT INTO zz(n, obt, esp) SELECT 'quem chama ' || q.proname, concat_ws(' ', has_function_privilege('anon', q.oid, 'execute'), has_function_privilege('authenticated', q.oid, 'execute')),
      CASE q.proname WHEN 'fn_haras_excluir_compra' THEN 'f f' ELSE 'f t' END
    FROM pg_proc q WHERE q.pronamespace = 'public'::regnamespace
     AND q.proname IN ('haras_embriao_comprar', 'haras_compra_documento', 'haras_embriao_de_origem', 'fn_haras_valor_da_compra', 'fn_haras_excluir_compra', 'haras_embrioes', 'haras_embriao_acao', 'haras_registros');
  INSERT INTO zz(n, obt, esp) VALUES ('valor da compra não sai pela tabela', concat_ws(' ', has_column_privilege('authenticated', 'public.embrioes_compras', 'valor_unitario', 'select'),
      has_column_privilege('authenticated', 'public.embrioes_compras', 'doadora_nome', 'select'), has_table_privilege('authenticated', 'public.embrioes_compras', 'insert')), 'f t f');

  UPDATE especies SET situacao = 'lancada' WHERE id = 'equino';
  INSERT INTO saas_plan_limites_criacao (plano_id, criacao, limite) SELECT q.id, 'tropa', 60 FROM tenants a CROSS JOIN LATERAL public.fn_plano_limites(a.plano) q WHERE a.id = t
    ON CONFLICT (plano_id, criacao) DO UPDATE SET limite = 60, sem_limite = false;
  INSERT INTO saas_addons (name, description, type, price, billing_cycle, is_active, metadata)
    VALUES ('ZZE Haras', 'teste', 'module', 1, 'monthly', false, '{"module_id":"Haras","animals":40,"criacao":"haras"}') RETURNING id INTO adic;
  INSERT INTO parceiros (tenant_id, nome, is_supplier, status) VALUES (t, 'ZZE Haras Boa Vista', true, 'ATIVO') RETURNING id INTO forn;
  FOR r IN SELECT * FROM (VALUES ('Zaino', 'M', 'garanhao', 'Quarto de Milha', 'criacao'), ('Violeta', 'F', 'receptora', 'Mangalarga', 'criacao'), ('Safira', 'F', NULL, 'Mangalarga', 'criacao'),
      ('Rosa', 'F', 'receptora', 'Mangalarga', 'criacao'), ('Matriz', 'F', 'matriz', 'Quarto de Milha', 'criacao')) v(nome, sexo, papel, raca, uso) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, nome, sexo, status, raca, data_nascimento, data_entrada, especie_id, aptidao_id, tipo_id, haras_uso, haras_papel, peso_atual)
      VALUES (t, f, 'ZZE-' || upper(r.nome), r.nome || ' zze', r.sexo, 'ATIVO', r.raca, hoje - 2500, hoje - 390, 'equino', 'lida', 'cavalo', r.uso, r.papel, 420) RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;
  base := jsonb_build_object('modo', 'congelado', 'fazenda_id', f, 'doadora_nome', ' Dama zze ', 'doadora_registro', 'P123', 'raca', 'quarto de milha', 'garanhao_nome', 'Faísca zze', 'embrioes', 2,
    'coletado_em', hoje - 345, 'cobertura_em', hoje - 353, 'idade_dias', 7, 'guardado_em', 'Botijão 1', 'comprado_em', hoje - 342, 'fornecedor_id', forn, 'pagamento', 'conta', 'valor', 9000, 'vencimento', hoje + 20);

  -- ── recusas ──
  FOR r IN SELECT * FROM (VALUES
      ('sem o módulo', '{}', 'O módulo Haras não está contratado.'), ('sem modo', '{"modo":"x"}', 'Escolha como o embrião chegou.'), ('sem doadora', '{"doadora_nome":" "}', 'Informe o nome da doadora.'),
      ('raça de boi', '{"raca":"Nelore"}', 'Escolha a raça do embrião: é ela que vai para o potro.'), ('sem garanhão', '{"garanhao_nome":""}', 'Informe o garanhão.'),
      ('quantos', '{"embrioes":0}', 'Informe quantos embriões foram comprados, de 1 a 20.'), ('idade', '{"idade_dias":30}', 'Confira a idade do embrião: de 5 a 12 dias.'),
      ('sem coleta', '{"coletado_em":""}', 'Confira o dia da coleta: a data não pode ficar vazia nem ser futura.'), ('cobertura longe', jsonb_build_object('cobertura_em', hoje - 380)::text, 'Confira o dia da cobertura: ela acontece até 20 dias antes da coleta.'),
      ('sem valor', '{"valor":""}', 'Informe o valor de cada embrião.'), ('vencimento antes', jsonb_build_object('vencimento', hoje - 400)::text, 'Confira o vencimento: ele não pode ficar vazio nem ser anterior à compra.'),
      ('sem fornecedor', '{"fornecedor_id":""}', 'Informe de quem comprou.'), ('fornecedor de outra conta', jsonb_build_object('fornecedor_id', gen_random_uuid())::text, 'Informe de quem comprou.'),
      ('receptora sem égua', jsonb_build_object('modo', 'receptora', 'transferido_em', hoje - 40)::text, 'Égua não encontrada. Atualize a tela e tente de novo.'),
      ('receptora que é matriz', jsonb_build_object('modo', 'receptora', 'receptora_id', (SELECT id FROM eq WHERE nome = 'Matriz'), 'transferido_em', hoje - 40, 'prenhez_em', hoje - 20, 'cobertura_em', NULL)::text, 'Matriz zze não está marcada como receptora. Mude o papel dela na ficha.'),
      ('exame cedo demais', jsonb_build_object('modo', 'receptora', 'receptora_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'transferido_em', hoje - 40, 'prenhez_em', hoje - 38, 'cobertura_em', NULL)::text, 'A prenhez só aparece no ultrassom a partir do 14º dia. Confira a transferência e o exame.')
    ) v(caso, muda, esp) LOOP
    BEGIN PERFORM public.haras_embriao_comprar('zze-r', base || r.muda::jsonb); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
    INSERT INTO zz(n, obt, esp) VALUES ('recusa: ' || r.caso, msg, r.esp);
    IF r.caso = 'sem o módulo' THEN INSERT INTO saas_tenant_addons (tenant_id, addon_id, status) VALUES (t, adic, 'active'); END IF;
  END LOOP;

  -- ── congelado, dois embriões, com conta a pagar ──
  ini := public.haras_embrioes(f) -> 'resumo';
  SELECT count(*) INTO n0 FROM animais WHERE tenant_id = t AND deleted_at IS NULL;
  j := public.haras_embriao_comprar('zze-1', base);
  c1 := (j ->> 'id')::uuid; e1 := (j -> 'embrioes' ->> 0)::uuid; e2 := (j -> 'embrioes' ->> 1)::uuid;
  SELECT conta_pagar_id INTO conta FROM embrioes_compras WHERE id = c1;
  INSERT INTO zz(n, obt, esp) SELECT 'conta a pagar', concat_ws('|', valor_total, status, origem_modulo, data_vencimento = hoje + 20, data_emissao = hoje - 342, fornecedor_id = forn, descricao = 'Embrião ' || (j -> 'codigos' ->> 0) || ', ' || (j -> 'codigos' ->> 1) || ': Dama zze × Faísca zze',
      public.fn_titulo_origem('PAGAR', id)), '18000.00|PENDENTE|embriao|t|t|t|t|uma compra de embrião (Haras)' FROM contas_pagar WHERE id = conta;
  k := public.haras_embriao_comprar('zze-1', base);
  INSERT INTO zz(n, obt, esp) VALUES ('gravar duas vezes não dobra', concat_ws(' ', k ->> 'duplicado', k ->> 'id' = c1::text, (SELECT count(*) FROM embrioes WHERE compra_id = c1)), 'true t 2');
  BEGIN PERFORM public.haras_embriao_comprar('zze-1b', base); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('compra igual pede para conferir', left(msg, 45), 'CONFIRMAR: Já existe uma compra igual a esta:');
  BEGIN PERFORM public.haras_embriao_comprar('zze-1c', base || '{"doadora_nome":"matriz ZZE","pagamento":"sem"}'); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('doadora que está no plantel avisa', left(msg, 40), 'CONFIRMAR: matriz ZZE já está no plantel');
  k := public.haras_embrioes(f);
  INSERT INTO zz(n, obt, esp) SELECT 'na lista', concat_ws('|', l ->> 'situacao', l ->> 'doadora_nome', l ->> 'doadora_registro', l ->> 'doadora_id', l ->> 'garanhao_nome', l -> 'compra' ->> 'fornecedor', l -> 'compra' ->> 'raca', l -> 'compra' ->> 'valor', l -> 'compra' ->> 'guardado_em'),
      'congelado|Dama zze|P123|Faísca zze|ZZE Haras Boa Vista|Quarto de Milha|9000.00|Botijão 1' FROM jsonb_array_elements(k -> 'embrioes') l WHERE l ->> 'id' = e1::text;
  INSERT INTO zz(n, obt, esp) VALUES ('compra não conta como coleta', concat_ws(' ', k -> 'resumo' ->> 'coletas' = ini ->> 'coletas', k -> 'resumo' ->> 'com_embriao' = ini ->> 'com_embriao', (k -> 'resumo' ->> 'congelados')::int - (ini ->> 'congelados')::int), 't t 2');
  SELECT count(*) INTO n1 FROM animais WHERE tenant_id = t AND deleted_at IS NULL;
  INSERT INTO zz(n, obt, esp) VALUES ('doadora de fora não vira animal', (n1 - n0)::text, '0');

  -- ── registros ──
  k := public.haras_registros(f);
  INSERT INTO zz(n, obt, esp) SELECT 'pendências da compra', string_agg(concat_ws('/', p ->> 'tipo', p ->> 'associacao', p ->> 'prazo'), ' ' ORDER BY p ->> 'tipo'),
      concat_ws(' ', 'cobertura_compra/ABQM/' || public.fn_registro_prazo_cobertura((SELECT q FROM registro_regras q WHERE q.tenant_id IS NULL AND q.raca = 'Quarto de Milha'), hoje - 353), 'laudo_compra/ABQM/' || (hoje - 353 + interval '6 months')::date, 'nota_compra/ABQM')
    FROM jsonb_array_elements(k -> 'pendencias') p WHERE p ->> 'compra_id' = c1::text;
  PERFORM public.haras_registro_enviar(jsonb_build_array(jsonb_build_object('tipo', 'cobertura_compra', 'compra_id', c1)), jsonb_build_object('enviado_em', hoje - 300));
  INSERT INTO zz(n, obt, esp) VALUES ('guardar documento devolve o antigo', concat_ws('|', coalesce(public.haras_compra_documento(c1, 'laudo', 'laudo.pdf', t || '/' || c1 || '/a_laudo.pdf'), 'nada'),
      public.haras_compra_documento(c1, 'laudo', 'laudo2.pdf', t || '/' || c1 || '/b_laudo.pdf')), 'nada|' || t || '/' || c1 || '/a_laudo.pdf');
  BEGIN PERFORM public.haras_compra_documento(c1, 'nota', 'x.pdf', t || '/' || gen_random_uuid() || '/x.pdf'); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('documento em pasta de outro', msg, 'O documento não foi guardado. Tente de novo.');
  k := public.haras_registros(f);
  INSERT INTO zz(n, obt, esp) SELECT 'só a nota continua pendente', string_agg(p ->> 'tipo', ' '), 'nota_compra' FROM jsonb_array_elements(k -> 'pendencias') p WHERE p ->> 'compra_id' = c1::text;
  INSERT INTO zz(n, obt, esp) SELECT 'enviado aparece', concat_ws('|', p ->> 'nome', p ->> 'embrioes' = (j -> 'codigos' ->> 0) || ', ' || (j -> 'codigos' ->> 1), p ->> 'animal_id'), 'Dama zze|t' FROM jsonb_array_elements(k -> 'enviados') p WHERE p ->> 'compra_id' = c1::text;
  SELECT id INTO x FROM registro_envios WHERE compra_id = c1;
  PERFORM public.haras_registro_desfazer(x);
  INSERT INTO zz(n, obt, esp) SELECT 'desfazer o envio devolve', count(*)::text, '2' FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') p WHERE p ->> 'compra_id' = c1::text;

  -- ── transferência, prenhez e parto ──
  PERFORM public.haras_embriao_acao(e2, 'voltar');
  INSERT INTO zz(n, obt, esp) SELECT 'comprado congelado não descongela', (congelado_em IS NOT NULL)::text, 'true' FROM embrioes WHERE id = e2;
  PERFORM public.haras_embriao_transferir('zze-t1', jsonb_build_object('embriao_id', e1, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Violeta'), 'data', hoje - 335, 'confirmado', true));
  BEGIN PERFORM public.haras_embriao_acao(c1, 'excluir_compra'); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('excluir com transferido', msg, 'Um embrião desta compra já foi transferido. Desfaça a transferência antes de excluir a compra.');
  PERFORM public.haras_ultrassom_salvar('zze-u1', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Violeta'), 'data', hoje - 320, 'prenhe', true));
  INSERT INTO zz(n, obt, esp) SELECT 'prenhez diz a doadora de fora', concat_ws('|', p ->> 'doadora_nome', p ->> 'garanhao_nome', p ->> 'dia_zero' = (hoje - 342)::text), 'Dama zze|Faísca zze|t'
    FROM jsonb_array_elements(public.haras_prenhezes(f)) p WHERE p ->> 'id' = (SELECT id::text FROM eq WHERE nome = 'Violeta');
  INSERT INTO zz(n, obt, esp) SELECT 'na gestação o valor é da receptora', reproducao::numeric(14,2)::text, '9000.00' FROM public.custo_animais_resumo(t, ARRAY[(SELECT id FROM eq WHERE nome = 'Violeta')]);
  ev := public.register_reproduction_event(jsonb_build_object('tipo_evento', 'Parto', 'data_evento', hoje - 2, 'status', 'completed', 'resultado', 'Normal'), (SELECT id FROM eq WHERE nome = 'Violeta'), 'Normal', '[]'::jsonb, jsonb_build_object('tenant_id', t, 'fazenda_id', f), NULL);
  PERFORM public.reproducao_criar_cria(ev, t, '{"brinco":"Nevasca zze","sexo":"F"}', NULL);
  SELECT id INTO potro FROM animais WHERE parto_evento_id = ev AND deleted_at IS NULL;
  INSERT INTO zz(n, obt, esp) SELECT 'potra', concat_ws('|', a.nome, a.raca, coalesce(a.mae_id::text, 'mãe de fora'), a.mae_brinco, a.receptora_brinco, a.haras_uso, coalesce(a.haras_dono, 'da casa'), a.tipo_id, a.raca_a_confirmar, a.composicao_racial),
      'Nevasca zze|Quarto de Milha|mãe de fora|Dama zze|ZZE-VIOLETA|criacao|da casa|cavalo|f' FROM animais a WHERE a.id = potro;
  INSERT INTO zz(n, obt, esp) SELECT 'genealogia', concat_ws('|', g -> 'M' ->> 'nome', g -> 'M' ->> 'registro', g -> 'P' ->> 'nome'), 'Dama zze|P123|Faísca zze' FROM (SELECT public.haras_genealogia(potro) g) q;
  INSERT INTO zz(n, obt, esp) SELECT 'no nascimento o valor passa para a potra', string_agg(a.nome || ' ' || c.total::numeric(14,2), ', ' ORDER BY a.nome), 'Nevasca zze 9000.00, Violeta zze 0.00'
    FROM public.custo_animais_resumo(t, ARRAY[potro, (SELECT id FROM eq WHERE nome = 'Violeta')]) c JOIN animais a ON a.id = c.animal_id;
  INSERT INTO zz(n, obt, esp) SELECT 'extrato da potra', string_agg(concat_ws('|', descricao, valor::numeric(14,2), data = hoje - 2), ' '), 'Embrião comprado, ' || (j -> 'codigos' ->> 0) || '|9000.00|t' FROM public.custo_animal_itens(t, potro);
  k := public.haras_embriao_de_origem(potro);
  INSERT INTO zz(n, obt, esp) VALUES ('origem da potra', concat_ws('|', k ->> 'codigo' = j -> 'codigos' ->> 0, k ->> 'fornecedor', k ->> 'receptora_nome', k ->> 'valor', k ->> 'laudo_nome', k ->> 'transferido_em' = (hoje - 335)::text), 't|ZZE Haras Boa Vista|Violeta zze|9000.00|laudo2.pdf|t');
  INSERT INTO zz(n, obt, esp) VALUES ('quem nasceu da própria mãe não tem', coalesce(public.haras_embriao_de_origem((SELECT id FROM eq WHERE nome = 'Rosa'))::text, 'vazio'), 'vazio');
  INSERT INTO zz(n, obt, esp) SELECT 'potra pede registro', p ->> 'tipo', 'nascimento' FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') p WHERE p ->> 'animal_id' = potro::text AND p ->> 'tipo' = 'nascimento';
  INSERT INTO zz(n, obt, esp) SELECT 'potra na tela Potros', p ->> 'mae_nome', 'Dama zze' FROM jsonb_array_elements(public.haras_potros(f) -> 'potros') p WHERE p ->> 'id' = potro::text;

  -- ── fresco que não vinga e descarte ──
  j := public.haras_embriao_comprar('zze-2', base || jsonb_build_object('modo', 'fresco', 'embrioes', 2, 'coletado_em', hoje - 60, 'cobertura_em', NULL, 'comprado_em', hoje - 60, 'pagamento', 'lancado', 'valor', 5000, 'garanhao_id', (SELECT id FROM eq WHERE nome = 'Zaino'),
      'fornecedor_id', NULL, 'fornecedor_nome', 'zze haras BOA vista'));
  c2 := (j ->> 'id')::uuid; e3 := (j -> 'embrioes' ->> 0)::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'fresco: sem conta, garanhão da casa, fornecedor achado pelo nome', concat_ws('|', coalesce(conta_pagar_id::text, 'sem conta'), reprodutor_nome, fornecedor_id = forn, guardado_em), 'sem conta|Zaino zze|t' FROM embrioes_compras WHERE id = c2;
  PERFORM public.haras_embriao_transferir('zze-t2', jsonb_build_object('embriao_id', e3, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Rosa'), 'data', hoje - 60, 'confirmado', true));
  PERFORM public.haras_ultrassom_salvar('zze-u2', jsonb_build_object('animal_id', (SELECT id FROM eq WHERE nome = 'Rosa'), 'data', hoje - 45, 'prenhe', false));
  PERFORM public.haras_embriao_acao((j -> 'embrioes' ->> 1)::uuid, 'descartar');
  INSERT INTO zz(n, obt, esp) SELECT 'não vingou e descartado', string_agg(l ->> 'situacao' || ' ' || (l -> 'compra' ->> 'valor'), ', ' ORDER BY l ->> 'codigo'), 'vazia 5000.00, descartado 5000.00' FROM jsonb_array_elements(public.haras_embrioes(f) -> 'embrioes') l WHERE l -> 'compra' ->> 'id' = c2::text;
  INSERT INTO zz(n, obt, esp) SELECT 'não vingou: o valor fica na receptora', reproducao::numeric(14,2)::text, '5000.00' FROM public.custo_animais_resumo(t, ARRAY[(SELECT id FROM eq WHERE nome = 'Rosa')]);
  INSERT INTO zz(n, obt, esp) SELECT 'sem embrião aproveitado não há pendência', count(*)::text, '0' FROM jsonb_array_elements(public.haras_registros(f) -> 'pendencias') p WHERE p ->> 'compra_id' = c2::text;

  -- ── já na receptora ──
  j := public.haras_embriao_comprar('zze-3', base || jsonb_build_object('modo', 'receptora', 'embrioes', 9, 'receptora_id', (SELECT id FROM eq WHERE nome = 'Safira'), 'transferido_em', hoje - 40, 'prenhez_em', hoje - 25, 'comprado_em', hoje - 3, 'cobertura_em', NULL, 'valor', 15000));
  c3 := (j ->> 'id')::uuid;
  INSERT INTO zz(n, obt, esp) SELECT 'já na receptora', concat_ws('|', jsonb_array_length(j -> 'codigos'), l ->> 'situacao', l ->> 'receptora_nome', l ->> 'transferido_em' = (hoje - 40)::text, l ->> 'parto_previsto' = (hoje - 47 + public.fn_dias_gestacao('Mangalarga', t, 'equino'))::text, (SELECT situacao_reprodutiva || '/' || haras_papel FROM animais WHERE id = (SELECT id FROM eq WHERE nome = 'Safira'))),
      '1|confirmada|Safira zze|t|t|PRENHA/receptora' FROM jsonb_array_elements(public.haras_embrioes(f) -> 'embrioes') l WHERE l -> 'compra' ->> 'id' = c3::text;
  SELECT evento_id INTO ev FROM embrioes WHERE compra_id = c3;
  BEGIN PERFORM public.rpc_delete_reproduction_event(ev, t); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('transferência de quem vendeu só sai com a compra', msg, 'Esta prenhez veio de um embrião comprado. Para desfazer, exclua a compra em Haras, Reprodução, Embriões.');
  SELECT conta_pagar_id INTO conta FROM embrioes_compras WHERE id = c3;
  UPDATE contas_pagar SET valor_pago = 10 WHERE id = conta;
  BEGIN PERFORM public.haras_embriao_acao(c3, 'excluir_compra'); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('conta com pagamento', msg, 'A conta a pagar desta compra já tem pagamento. Estorne o pagamento no Financeiro antes de excluir.');
  UPDATE contas_pagar SET valor_pago = 0 WHERE id = conta;
  PERFORM public.haras_embriao_acao(c3, 'excluir_compra');
  INSERT INTO zz(n, obt, esp) VALUES ('excluir desfaz tudo', concat_ws(' ', (SELECT count(*) FROM contas_pagar WHERE id = conta), (SELECT count(*) FROM embrioes WHERE compra_id = c3 AND deleted_at IS NULL),
      (SELECT count(*) FROM eventos_reprodutivos WHERE animal_id = (SELECT id FROM eq WHERE nome = 'Safira') AND deleted_at IS NULL), (SELECT coalesce(situacao_reprodutiva, '') = 'PRENHA' FROM animais WHERE id = (SELECT id FROM eq WHERE nome = 'Safira'))), '0 0 0 f');
  BEGIN PERFORM public.haras_embriao_acao(c3, 'excluir_compra'); msg := 'aceitou'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('excluir de novo', msg, 'Compra não encontrada. Atualize a tela e tente de novo.');

  -- ── gado: a mesma função de parto, sem mudança ──
  FOR r IN SELECT * FROM (VALUES ('VacaDoadora', 'Angus'), ('VacaReceptora', 'Nelore')) v(nome, raca) LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, data_entrada, especie_id) VALUES (t, f, 'ZZE-' || upper(r.nome), 'F', 'ATIVO', r.raca, hoje - 2000, hoje - 390, 'bovino') RETURNING id INTO x;
    INSERT INTO eq VALUES (r.nome, x);
  END LOOP;
  FOR r IN SELECT * FROM (VALUES ('ZZE-VACADOADORA', 'BZ1'), ('NAO-CADASTRADA', 'BZ2')) v(doadora, cria) LOOP
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, metodo_cobertura, doadora_brinco) VALUES (t, f, (SELECT id FROM eq WHERE nome = 'VacaReceptora'), 'IATF', hoje - 285, 'completed', 'TE', r.doadora) RETURNING id INTO x;
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (t, f, (SELECT id FROM eq WHERE nome = 'VacaReceptora'), 'Parto', hoje - 1, 'completed', 'Normal') RETURNING id INTO ev;
    PERFORM public.reproducao_criar_cria(ev, t, jsonb_build_object('brinco', 'ZZE-' || r.cria, 'sexo', 'M'), NULL);
    UPDATE eventos_reprodutivos SET deleted_at = now() WHERE id IN (x, ev);
  END LOOP;
  INSERT INTO zz(n, obt, esp) SELECT 'gado: ' || a.brinco, concat_ws('|', a.raca, a.mae_brinco, m.brinco, a.receptora_brinco, a.haras_uso, (SELECT count(*) FROM animais_ancestrais q WHERE q.animal_id = a.id)),
      CASE a.brinco WHEN 'ZZE-BZ1' THEN 'Angus|ZZE-VACADOADORA|ZZE-VACADOADORA|ZZE-VACARECEPTORA|0' ELSE 'Nelore|NAO-CADASTRADA|ZZE-VACARECEPTORA|ZZE-VACARECEPTORA|0' END
    FROM animais a LEFT JOIN animais m ON m.id = a.mae_id WHERE a.tenant_id = t AND a.brinco IN ('ZZE-BZ1', 'ZZE-BZ2');

  -- ── como o usuário lê, com as travas de acesso ligadas ──
  SET LOCAL ROLE authenticated;
  INSERT INTO zz(n, obt, esp) SELECT 'leitura com as travas', concat_ws(' ', (SELECT count(*) FROM embrioes_compras WHERE id IN (c1, c2)), jsonb_array_length(public.haras_registros(f) -> 'pendencias') > 0, public.fn_arquivo_de_animal_visivel(t || '/' || c1 || '/x.pdf'),
      public.fn_arquivo_de_animal_visivel(t || '/' || gen_random_uuid() || '/x.pdf'), (SELECT count(*) FROM jsonb_array_elements(public.haras_embrioes(f) -> 'embrioes') l WHERE l ->> 'id' = e2::text)), '2 t t f 1';
  RESET ROLE;

  FOR r IN SELECT * FROM zz ORDER BY o LOOP
    IF r.obt IS DISTINCT FROM r.esp THEN falhas := falhas + 1; rel := rel || E'\nFALHA ' || r.n || E'\n   obtido:   ' || coalesce(r.obt, 'nulo') || E'\n   esperado: ' || coalesce(r.esp, 'nulo'); ELSE rel := rel || E'\nok    ' || r.n; END IF;
  END LOOP;
  RAISE EXCEPTION 'CENARIO embriao comprado: % verificações, % falhas%', (SELECT count(*) FROM zz), falhas, rel;
END
$caso$;
