-- Lote 9 (exploração: motorista sem sinal e encarregado da oficina). NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + migrations 20270501100000 e 20270501200000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  tr uuid; b uuid; f2 uuid; d uuid; peca uuid; dp uuid; tq uuid; os uuid; os2 uuid; ck uuid; bf uuid; pl uuid; ab uuid := gen_random_uuid();
  i1 uuid; i2 uuid; msg text; rel text; falhas int; aberta jsonb;
  bom jsonb := '[{"item":"Freios","ok":true,"critico":true}]'; ruim jsonb := '[{"item":"Freios","ok":false,"critico":true}]';
  leve jsonb := '[{"item":"Lanterna","ok":false,"critico":false}]';
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO' WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ9 FAZENDA 2') RETURNING id INTO f2;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, combustivel, created_at)
    VALUES (t, f, 'ZZ9 TRATOR', 'Trator', 'TRATOR', 'Horímetro', 1000, 'Diesel', now() - interval '60 days') RETURNING id INTO tr;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, combustivel, created_at)
    VALUES (t, f, 'ZZ9 BAIXADA', 'Trator', 'TRATOR', 'Horímetro', 500, 'Diesel', now() - interval '60 days') RETURNING id INTO b;
  UPDATE maquinas SET status = 'inactive', data_baixa = hoje - 2 WHERE id = b;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status) VALUES (t, f, 'ZZ9 TANQUE', 'Tanque', 'ativo') RETURNING id INTO tq;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status) VALUES (t, f, 'ZZ9 ALMOX', 'Almoxarifado', 'ativo') RETURNING id INTO dp;
  INSERT INTO produtos (tenant_id, nome, unidade, tipo_combustivel) VALUES (t, 'ZZ9 DIESEL S10', 'L', 'DIESEL_S10') RETURNING id INTO d;
  INSERT INTO produtos (tenant_id, nome, unidade) VALUES (t, 'ZZ9 FILTRO', 'UN') RETURNING id INTO peca;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, custo_unitario, responsavel)
    VALUES (t, f, d, tq, 'ENTRADA', 1000, hoje - 20, 6, 'ZZ'), (t, f, peca, dp, 'ENTRADA', 50, hoje - 20, 10, 'ZZ');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- ── defeito repetido ──
  os := gen_random_uuid();
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'novo_id', os, 'maquina_id', tr, 'tipo', 'corretiva', 'descricao', 'vazando oleo'));
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'novo_id', os, 'maquina_id', tr, 'tipo', 'corretiva', 'descricao', 'vazando oleo'));
  INSERT INTO zz(n, obt, esp) SELECT 'defeito enviado duas vezes abre uma OS, na fazenda da máquina', count(*) || '/' || bool_and(fazenda_id = f), '1/true' FROM manutencao_frota WHERE maquina_id = tr;

  -- ── duas pessoas na mesma OS ──
  -- os 9 campos do formulário (CAMPOS_CONFERIDOS), no texto que a API devolve
  SELECT row_to_json(x)::text::jsonb INTO aberta FROM (SELECT maquina_id, tipo, descricao, data_inicio, responsavel, status, valor_medidor, custo_pecas_externas, custo_mao_obra FROM manutencao_frota WHERE id = os) x;
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'esperado', aberta, 'itens_conhecidos', '[]'::jsonb, 'status', 'in_progress',
    'itens', jsonb_build_array(jsonb_build_object('produto_id', peca, 'deposito_id', dp, 'quantidade', 2))));
  INSERT INTO zz(n, obt, esp) SELECT 'tela em dia salva', o.status || '/' || count(i.id), 'in_progress/1' FROM manutencao_frota o JOIN manutencao_frota_itens i ON i.manutencao_id = o.id WHERE o.id = os GROUP BY o.status;
  BEGIN PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'esperado', aberta, 'status', 'open', 'itens', '[]'::jsonb)); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := SQLSTATE || ' ' || left(SQLERRM, 60); END;
  INSERT INTO zz(n, obt, esp) VALUES ('tela velha é recusada', msg, '22023 Esta ordem de serviço foi alterada em outro aparelho depois ');
  SELECT id INTO i1 FROM manutencao_frota_itens WHERE manutencao_id = os;
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'itens_conhecidos', jsonb_build_array(i1),
    'itens', jsonb_build_array(jsonb_build_object('id', i1), jsonb_build_object('produto_id', peca, 'deposito_id', dp, 'quantidade', 5))));
  -- outro aparelho só conhecia i1 e tira i1: a peça de 5 fica
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'itens_conhecidos', jsonb_build_array(i1), 'itens', '[]'::jsonb));
  INSERT INTO zz(n, obt, esp) SELECT 'só sai a peça que a pessoa viu e tirou', string_agg(trim_scale(quantidade)::text, ','), '5' FROM manutencao_frota_itens WHERE manutencao_id = os;
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'itens', '[]'::jsonb));
  INSERT INTO zz(n, obt, esp) SELECT 'app antigo (sem a lista) continua como antes', count(*)::text, '0' FROM manutencao_frota_itens WHERE manutencao_id = os;

  -- ── concluir duas vezes ──
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'MEC', 'custo_mao_obra', 100));
  BEGIN PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'OUTRO', 'custo_mao_obra', 999)); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 40); END;
  INSERT INTO zz(n, obt, esp) SELECT 'concluir de novo é recusado e nada muda', msg || '/' || responsavel || '/' || trim_scale(custo_mao_obra), 'Esta ordem de serviço já está concluída./MEC/100' FROM manutencao_frota WHERE id = os;

  -- ── freio reprovado × corretiva leve ──
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, tr, hoje, ruim) RETURNING id INTO ck;
  os2 := (salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'maquina_id', tr, 'tipo', 'corretiva', 'descricao', 'trocar lanterna'))->>'id')::uuid;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os2, 'tenant_id', t, 'responsavel', 'MEC'));
  INSERT INTO zz(n, obt, esp) SELECT 'trocar a lanterna não libera máquina sem freio', status, 'broken' FROM maquinas WHERE id = tr;
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, tr, hoje, '[{"item":"Direção","ok":false,"critico":true}]');
  SELECT id INTO os FROM manutencao_frota WHERE checklist_id = ck;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'MEC'));
  INSERT INTO zz(n, obt, esp) SELECT 'a OS do checklist (com a 2ª falha dentro) libera', status || '/' || coalesce(fn_frota_bloqueio_checklist(tr)::text, 'livre'), 'active/livre' FROM maquinas WHERE id = tr;

  -- ── checklist que subiu atrasado ──
  EXECUTE 'RESET ROLE';
  DELETE FROM manutencao_frota WHERE maquina_id = tr;
  DELETE FROM frota_checklists WHERE maquina_id = tr;
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens, created_at) VALUES (t, tr, hoje - 1, bom, now() - interval '1 day');
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, tr, hoje - 3, ruim);
  INSERT INTO zz(n, obt, esp) SELECT 'reprovado de 3 dias atrás, já superado: não bloqueia nem abre OS', m.status || '/' || (SELECT count(*) FROM manutencao_frota WHERE maquina_id = tr) || '/' || coalesce(fn_frota_bloqueio_checklist(tr)::text, 'livre'), 'active/0/livre' FROM maquinas m WHERE m.id = tr;
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, tr, hoje - 1, ruim);
  INSERT INTO zz(n, obt, esp) SELECT 'reprovado do mesmo dia do aprovado: na dúvida, bloqueia', status, 'broken' FROM maquinas WHERE id = tr;
  PERFORM frota_liberar_maquina(tr, 'conferido pelo dono');
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, tr, hoje, bom);
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, tr, hoje, leve);
  INSERT INTO zz(n, obt, esp) SELECT 'item leve abre pendência sem parar a máquina', m.status || '/' || (SELECT count(*) FROM manutencao_frota WHERE maquina_id = tr AND descricao LIKE 'Pend%'), 'active/1' FROM maquinas m WHERE m.id = tr;

  -- ── preventiva: excluir, reabrir, serviço antigo e troca do medidor ──
  UPDATE maquinas SET ultimo_medidor_revisao = 800 WHERE id = tr;
  UPDATE manutencao_planos SET ultima_data = hoje - 40 WHERE maquina_id = tr AND revisao_base;
  os := (salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'maquina_id', tr, 'tipo', 'preventiva', 'descricao', 'revisao', 'data_inicio', hoje - 5))->>'id')::uuid;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'MEC', 'valor_medidor', 1010, 'data_fim', (hoje - 5)::text || 'T12:00:00'));
  INSERT INTO zz(n, obt, esp) SELECT 'preventiva zera a contagem', trim_scale(m.ultimo_medidor_revisao) || '/' || trim_scale(p.ultimo_medidor) || '/' || (p.ultima_data = hoje - 5), '1010/1010/true' FROM maquinas m JOIN manutencao_planos p ON p.maquina_id = m.id AND p.revisao_base WHERE m.id = tr;
  UPDATE manutencao_frota SET status = 'open' WHERE id = os;
  INSERT INTO zz(n, obt, esp) SELECT 'reabrir devolve a contagem', trim_scale(m.ultimo_medidor_revisao) || '/' || trim_scale(p.ultimo_medidor) || '/' || (p.ultima_data = hoje - 40), '800/800/true' FROM maquinas m JOIN manutencao_planos p ON p.maquina_id = m.id AND p.revisao_base WHERE m.id = tr;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'MEC', 'valor_medidor', 1010, 'data_fim', (hoje - 5)::text || 'T12:00:00'));
  os2 := (salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'maquina_id', tr, 'tipo', 'preventiva', 'descricao', 'antiga', 'data_inicio', hoje - 30))->>'id')::uuid;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os2, 'tenant_id', t, 'responsavel', 'MEC', 'valor_medidor', 900, 'data_fim', (hoje - 30)::text || 'T12:00:00'));
  INSERT INTO zz(n, obt, esp) SELECT 'serviço antigo lançado depois não volta a contagem', trim_scale(ultimo_medidor_revisao)::text, '1010' FROM maquinas WHERE id = tr;
  DELETE FROM manutencao_frota WHERE id = os2;
  INSERT INTO zz(n, obt, esp) SELECT 'excluir o antigo não mexe', trim_scale(ultimo_medidor_revisao)::text, '1010' FROM maquinas WHERE id = tr;
  -- no ensaio tudo acontece no mesmo instante: a conclusão passa a ser de uma hora atrás
  UPDATE manutencao_planos SET desfazer = desfazer || jsonb_build_object('em', now() - interval '1 hour') WHERE maquina_id = tr AND desfazer IS NOT NULL;
  PERFORM frota_trocar_medidor(tr, 0, 'painel novo', hoje - 1);   -- 1010 vira 0
  INSERT INTO manutencao_planos (maquina_id, tenant_id, descricao, intervalo_medidor, ultimo_medidor, ultima_data) VALUES (tr, t, 'Óleo', 250, -300, hoje - 60) RETURNING id INTO pl;
  os2 := (salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'maquina_id', tr, 'tipo', 'preventiva', 'descricao', 'oleo', 'data_inicio', hoje - 3))->>'id')::uuid;
  UPDATE manutencao_frota SET plano_id = pl WHERE id = os2;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os2, 'tenant_id', t, 'responsavel', 'MEC', 'valor_medidor', 1005, 'data_fim', (hoje - 3)::text || 'T12:00:00'));
  INSERT INTO zz(n, obt, esp) SELECT 'óleo trocado com 1.005 h no painel velho conta como -5 no novo', trim_scale(p.ultimo_medidor) || '/' || trim_scale(m.horimetro_atual), '-5/0' FROM manutencao_planos p JOIN maquinas m ON m.id = p.maquina_id WHERE p.id = pl;
  DELETE FROM manutencao_frota WHERE id = os2;
  INSERT INTO zz(n, obt, esp) SELECT 'excluir devolve só esse item', trim_scale(p.ultimo_medidor) || '/' || trim_scale(m.ultimo_medidor_revisao), '-300/0' FROM manutencao_planos p JOIN maquinas m ON m.id = p.maquina_id WHERE p.id = pl;
  DELETE FROM manutencao_frota WHERE id = os;
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a revisão depois da troca do painel converte o valor antigo (800 vira -210)', trim_scale(ultimo_medidor_revisao)::text, '-210' FROM maquinas WHERE id = tr;

  -- ── máquina baixada ──
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, b, hoje - 2, 5, 'Roçada');
  BEGIN INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade) VALUES (t, b, hoje - 1, 5, 'Roçada'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 59); END;
  INSERT INTO zz(n, obt, esp) SELECT 'serviço até a baixa entra, depois não', count(*) || ' ' || msg, '1 A máquina "ZZ9 BAIXADA" está baixada (inativa) desde ' || to_char(hoje - 2, 'DD/MM/') FROM frota_apontamentos WHERE maquina_id = b;

  -- ── tanque ──
  INSERT INTO frota_bomba_fechamentos (tenant_id, fazenda_id, deposito_id, data_inicio, data_fim, leitura_inicial, leitura_final, produto_id, saldo_fisico, tolerancia_pct)
    VALUES (t, NULL, tq, hoje - 10, hoje - 1, 0, 100, d, 850, 1) RETURNING id INTO bf;
  INSERT INTO zz(n, obt, esp) SELECT 'fechamento na visão global fica na fazenda do tanque', (fazenda_id = f) || '/' || trim_scale(diferenca_fisica), 'true/-150' FROM vw_frota_bomba_fechamento WHERE id = bf;
  PERFORM registrar_abastecimento(jsonb_build_object('id', ab, 'tenant_id', t, 'fazenda_id', f2, 'maquina_id', tr, 'data', hoje - 2, 'itens',
    jsonb_build_array(jsonb_build_object('produto_id', d, 'deposito_id', tq, 'quantidade', 100))));
  INSERT INTO zz(n, obt, esp) SELECT 'abastecimento fica na fazenda da máquina', (fazenda_id = f)::text, 'true' FROM abastecimentos WHERE id = ab;
  INSERT INTO zz(n, obt, esp) SELECT 'o que subiu depois já aparece na diferença', trim_scale(diferenca_fisica)::text, '-50' FROM vw_frota_bomba_fechamento WHERE id = bf;
  PERFORM frota_bomba_ajustar(bf);
  INSERT INTO zz(n, obt, esp) SELECT 'ajuste baixa só o que falta', trim_scale(fs.saldo)::text, '850' FROM (SELECT sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END) saldo FROM movimentacoes_estoque WHERE deposito_id = tq AND deleted_at IS NULL) fs;
  INSERT INTO zz(n, obt, esp) SELECT 'depois do ajuste a tela guarda o saldo usado', trim_scale(saldo_sistema)::text, '900' FROM vw_frota_bomba_fechamento WHERE id = bf;
  BEGIN PERFORM frota_bomba_ajustar(bf); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 47); END;
  INSERT INTO zz(n, obt, esp) VALUES ('segundo toque não ajusta de novo', msg, 'Este fechamento já teve o estoque ajustado.');

  -- ── máquina muda de fazenda ──
  UPDATE maquinas SET fazenda_id = f2 WHERE id = tr;
  INSERT INTO zz(n, obt, esp) SELECT 'plano preventivo acompanha a máquina', bool_and(fazenda_id = f2) || '/' || count(*), 'true/2' FROM manutencao_planos WHERE maquina_id = tr;

  EXECUTE 'RESET ROLE';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  INSERT INTO zz(n, obt, esp) VALUES ('outro cliente não vê o saldo do tanque', coalesce(frota_bomba_saldo_atual(bf)::text, 'nada'), 'nada');
  PERFORM set_config('request.jwt.claims', NULL, true);
  INSERT INTO zz(n, obt, esp) VALUES ('visitante não executa', has_function_privilege('anon', 'public.frota_bomba_saldo_atual(uuid)', 'execute') || '/' || has_function_privilege('anon', 'public.fn_frota_bloqueio_checklist(uuid)', 'execute') || '/' || has_function_privilege('authenticated', 'public.fn_frota_plano_desfaz(public.manutencao_frota)', 'execute'), 'false/false/false');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok ' END || n || ' => ' || coalesce(obt, 'NULO') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || esp || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s) de %)\n%', falhas, (SELECT count(*) FROM zz), rel;
END $caso$;
