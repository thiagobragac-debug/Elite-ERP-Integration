-- Lote 14, P2 por módulo (REB-09, REB-11, SAN-06, SAN-09, REP-03, REP-05, CONF-05 a 08, PAS-02, EST-02, EST-03, CMP-04, CMP-05,
-- FIN-10, CPG-03, SAAS-06, SAAS-07, ADM-07, ADM-08, SEG-02, SEG-04, FRO-19, FRO-20, FRO-30).
-- NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK: monte BEGIN; + 20270429100000 + 20270502300000 + 20270504130000 +
-- 20270504180000..220000 (se não aplicadas) + este arquivo. O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid(); pf uuid;
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  fa uuid; da uuid; db uuid; pr uuid; pr2 uuid; lo uuid; lo2 uuid; pa uuid; cu uuid; cu2 uuid; an uuid; vaca uuid; mq uuid; s1 uuid; r uuid; ped uuid; ck uuid;
  c1 uuid := gen_random_uuid(); ad uuid; ti uuid; et uuid; rq uuid; mv uuid; tq uuid; b1 uuid; b2 uuid;
  j jsonb; k jsonb; msg text; rel text; falhas int; n1 numeric; n2 numeric; lim int; q int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  INSERT INTO auth.users (id, email, aud, role) VALUES (u2, 'zz14b@exemplo.invalid', 'authenticated', 'authenticated'), (u3, 'zz14c@exemplo.invalid', 'authenticated', 'authenticated');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ14C A') RETURNING id INTO fa;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, created_at) VALUES (t, fa, 'ZZ14C VAZIO', 'active', now() - interval '9 days') RETURNING id INTO da;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ14C COM SALDO', 'active') RETURNING id INTO db;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable, carencia_abate_dias) VALUES (t, 'ZZ14C VACINA', 'dose', true, 30) RETURNING id INTO pr;
  INSERT INTO produtos (tenant_id, nome, unidade, is_storable) VALUES (t, 'ZZ14C ADUBO', 'kg', true) RETURNING id INTO pr2;
  PERFORM registrar_movimentacoes_estoque(jsonb_build_array(
    jsonb_build_object('produto_id', pr, 'tipo', 'ENTRADA', 'quantidade', 100, 'deposito_id', db, 'custo_unitario', 2, 'data_movimentacao', hoje, 'fazenda_id', fa, 'tenant_id', t),
    jsonb_build_object('produto_id', pr2, 'tipo', 'ENTRADA', 'quantidade', 500, 'deposito_id', db, 'custo_unitario', 3, 'data_movimentacao', hoje, 'fazenda_id', fa, 'tenant_id', t)));
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ14C L1', 'ATIVO') RETURNING id INTO lo;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (t, fa, 'ZZ14C L2', 'ATIVO') RETURNING id INTO lo2;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area) VALUES (t, fa, 'ZZ14C PASTO', 10) RETURNING id INTO pa;

  -- ── rebanho ──
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, status) VALUES (t, fa, lo, 'ZZ14C1', 'M', 'Nelore', hoje - 700, hoje - 650, 300, 'ATIVO') RETURNING id INTO an;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, data_nascimento, data_entrada, peso_inicial, status) VALUES (t, fa, 'ZZ14C2', 'F', 'Nelore', hoje - 1500, hoje - 1400, 420, 'ATIVO') RETURNING id INTO vaca;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fa, an, 310, hoje - 200) RETURNING id INTO r;
  UPDATE pesagens SET deleted_at = now() WHERE id = r;
  INSERT INTO zz(n, obt, esp) SELECT 'REB-09 sem pesagem valendo a data fica vazia', coalesce(data_ultima_pesagem::text, 'vazia'), 'vazia' FROM animais WHERE id = an;
  INSERT INTO zz(n, obt, esp) VALUES ('REB-11 recém-nascido é bezerro', fn_categoria_animal('M', hoje - 5, false, 0, NULL, 35, 480, 36, hoje), 'Bezerro');

  -- ── sanidade ──
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo', 'vacina', 'titulo', 'ZZ14C', 'produto_id', pr, 'produto', 'ZZ14C VACINA', 'dose', '1 dose', 'animal_id', an, 'data_manejo', hoje, 'status', 'REALIZADO'))::json, t, fa);
    msg := 'ok';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  SELECT id INTO s1 FROM sanidade WHERE tenant_id = t AND titulo = 'ZZ14C' ORDER BY created_at DESC LIMIT 1;
  INSERT INTO zz(n, obt, esp) SELECT 'SAN-09 baixa sai do depósito com saldo', msg || '/' || coalesce(max((SELECT d.nome FROM depositos d WHERE d.id = m.deposito_id)), 'sem baixa'), 'ok/ZZ14C COM SALDO' FROM movimentacoes_estoque m WHERE m.tenant_id = t AND m.produto_id = pr AND m.tipo = 'SAIDA';
  -- perfil sem aprovação: tira o papel de administrador e dá só leitura/escrita/exclusão em Sanidade
  SELECT greatest(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)) INTO n1 FROM sanidade WHERE id = s1;
  INSERT INTO zz(n, obt, esp) VALUES ('SAN-06 manejo do teste tem carência', n1::int::text, '30');
  INSERT INTO zz(n, obt, esp) SELECT 'SAN-06 excluir confere aprovação antes de liberar', (position('CARENCIA_VIGENTE' IN prosrc) BETWEEN 1 AND position('SET deleted_at' IN prosrc))::text, 'true' FROM pg_proc WHERE proname = 'rpc_delete_health_event';
  BEGIN PERFORM rpc_delete_health_event(s1, t); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('SAN-06 administrador consegue excluir', msg, 'ok');

  -- ── reprodução ──
  BEGIN PERFORM register_reproduction_event(jsonb_build_object('tipo_evento', 'Palpação', 'data_evento', hoje + 5, 'fazenda_id', fa, 'metodo_diagnostico', 'Palpação', 'dias_gestacao', 90), vaca, 'Prenha', NULL, '[]'::jsonb, NULL); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM LIKE '%está no futuro%' THEN 'recusou' ELSE SQLERRM END; END;
  INSERT INTO zz(n, obt, esp) VALUES ('REP-03 data futura', msg, 'recusou');
  BEGIN PERFORM register_reproduction_event(jsonb_build_object('tipo_evento', 'Monta', 'data_evento', hoje - 2000, 'fazenda_id', fa), vaca, NULL, NULL, '[]'::jsonb, NULL); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM LIKE '%anterior ao nascimento%' THEN 'recusou' ELSE SQLERRM END; END;
  INSERT INTO zz(n, obt, esp) VALUES ('REP-03 antes do nascimento', msg, 'recusou');
  BEGIN PERFORM register_reproduction_event(jsonb_build_object('tipo_evento', 'Palpação', 'data_evento', hoje, 'fazenda_id', fa, 'metodo_diagnostico', 'Palpação'), vaca, 'Prenha', NULL, '[]'::jsonb, NULL); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('REP-05 prenha sem cobertura e sem dias', msg, 'GESTACAO_SEM_IDADE');
  BEGIN PERFORM register_reproduction_event(jsonb_build_object('tipo_evento', 'Palpação', 'data_evento', hoje, 'fazenda_id', fa, 'metodo_diagnostico', 'Palpação', 'dias_gestacao', 90), vaca, 'Prenha', NULL, '[]'::jsonb, NULL); msg := 'ok';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'REP-05 com os dias calcula a partir da cobertura', msg || '/' || coalesce((hoje - data_cobertura)::text, 'NULL'), 'ok/90' FROM eventos_reprodutivos WHERE animal_id = vaca ORDER BY created_at DESC LIMIT 1;

  -- ── confinamento ──
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, status, dof_alvo, peso_entrada, capacidade_animais) VALUES (t, fa, 'ZZ14C C1', lo, hoje - 30, 'active', 90, 300, 100) RETURNING id INTO cu;
  UPDATE confinamento SET lote_id = lo2 WHERE id = cu;
  INSERT INTO zz(n, obt, esp) SELECT 'CONF-05 trocar o lote refaz as cabeças', cabecas_entrada::text, '0' FROM confinamento WHERE id = cu;
  UPDATE confinamento SET lote_id = lo WHERE id = cu;
  INSERT INTO tratos (tenant_id, fazenda_id, lote_id, data, fornecido_kg, valor_total) VALUES (t, fa, lo, hoje - 10, 100, 250);
  BEGIN UPDATE confinamento SET lote_id = lo2 WHERE id = cu; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-05 com trato a troca é recusada', msg, 'CURRAL_COM_TRATO');
  BEGIN PERFORM rpc_soft_delete_confinamento(cu, t); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 20); END;
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-07 curral com histórico não é excluído', msg, 'CURRAL_COM_HISTORICO');
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, lote_id, data_inicio, status, dof_alvo, capacidade_animais) VALUES (t, fa, 'ZZ14C C2', lo2, hoje, 'active', 90, 100) RETURNING id INTO cu2;
  BEGIN PERFORM rpc_soft_delete_confinamento(cu2, t); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-07 curral sem trato continua podendo ser excluído', msg, 'ok');
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-06 administrador vê o custo da alimentação', get_confinamento_ficha(cu)->>'custo_alimentacao', '250.00');
  -- 100 dias entre pesagens, 40 dentro da janela: conta 40% do ganho
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, fa, an, 300, hoje - 100), (t, fa, an, 400, hoje);
  j := get_dashboard_custo_arroba_produzida(t, fa, 40);
  INSERT INTO zz(n, obt, esp) VALUES ('CONF-08 ganho e dias só da janela', concat_ws('/', trim_scale((j->>'ganho_kg')::numeric), trim_scale((j->>'animal_dias')::numeric)), '40/40');

  -- ── reforma de pasto ──
  BEGIN
    PERFORM register_pasture_renovation_step(json_build_object('reforma', json_build_object('pasto_id', pa, 'status', 'em_andamento', 'objetivo', 'ZZ'),
      'nova_etapa', json_build_object('tipo_etapa', 'correcao', 'data_registro', hoje, 'itens_consumidos', json_build_array(json_build_object('produto_id', pr2, 'deposito_id', db, 'quantidade', 20, 'valor_unitario', 0)))), t, fa);
    msg := 'ok';
  EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  SELECT m.id INTO mv FROM movimentacoes_estoque m WHERE m.tenant_id = t AND m.produto_id = pr2 AND m.origem_destino = 'REFORMA_PASTO';
  SELECT e.id INTO et FROM reforma_etapas e JOIN reformas_pasto x ON x.id = e.reforma_id WHERE x.pasto_id = pa LIMIT 1;
  INSERT INTO zz(n, obt, esp) SELECT 'PAS-02 baixa leva o pasto e a etapa guarda a baixa', msg || '/' || coalesce(bool_and(m.pasto_id = pa)::text, 'sem baixa') || '/' || coalesce(bool_and((SELECT itens_consumidos->0->>'movimentacao_id' FROM reforma_etapas WHERE id = et) = m.id::text)::text, ''), 'ok/true/true' FROM movimentacoes_estoque m WHERE m.id = mv;
  BEGIN PERFORM desfazer_etapa_reforma_pasto(et, t); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'PAS-02 desfazer devolve a baixa certa', msg || '/' || count(*), 'ok/1' FROM movimentacoes_estoque WHERE observacao = 'estorno_de:' || mv::text;

  -- ── estoque e compras ──
  BEGIN UPDATE produtos SET unidade = 'sc' WHERE id = pr2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 21); END;
  INSERT INTO zz(n, obt, esp) VALUES ('EST-02 unidade com movimentação', msg, 'UNIDADE_COM_HISTORICO');
  BEGIN UPDATE produtos SET nome = 'ZZ14C ADUBO 2', unidade = 'KG' WHERE id = pr2; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('EST-02 editar o resto continua livre', msg, 'ok');
  INSERT INTO requisicoes_estoque (tenant_id, fazenda_id, solicitante_id, status, itens, centro_custo) VALUES (t, fa, u1, 'ABERTA', jsonb_build_array(jsonb_build_object('produto_id', pr2, 'nome', 'ADUBO', 'quantidade', 12)), 'geral') RETURNING id INTO rq;
  j := atender_requisicao_estoque(rq, db, NULL, 'ZZ');
  SELECT m.id INTO mv FROM movimentacoes_estoque m WHERE m.tenant_id = t AND m.origem_destino LIKE '%requisição ' || left(rq::text, 8);
  k := estornar_movimentacao(mv, t);
  INSERT INTO zz(n, obt, esp) SELECT 'EST-03 estorno reabre a requisição', concat_ws('/', coalesce(j->>'error', j->>'success'), coalesce(k->>'error', k->>'success'), status, trim_scale((itens->0->>'quantidade_atendida')::numeric)), 'true/true/ABERTA/0' FROM requisicoes_estoque WHERE id = rq;
  INSERT INTO pedidos_compra (tenant_id, fazenda_id, fornecedor_id, numero_pedido, valor_total, status, itens) VALUES (t, fa, forn, 'ZZ14C-PC', 100, 'approved', jsonb_build_array(jsonb_build_object('produto_id', pr2, 'quantidade', 100, 'preco_unitario', 1))) RETURNING id INTO ped;
  UPDATE pedidos_compra SET status = 'ordered' WHERE id = ped;
  INSERT INTO recebimentos_compra (tenant_id, fazenda_id, pedido_id, status, data_recebimento) VALUES (t, fa, ped, 'PENDENTE', hoje) RETURNING id INTO r;
  INSERT INTO recebimentos_compra_itens (tenant_id, recebimento_id, produto_id, deposito_id, quantidade) VALUES (t, r, pr2, db, 25);
  INSERT INTO zz(n, obt, esp) SELECT 'CMP-05 conferência traz o que já chegou', max(trim_scale((x.itens->0->>'ja_recebido')::numeric)::text), '25' FROM rpc_pedidos_a_receber(fa) x WHERE x.numero_pedido = 'ZZ14C-PC';
  BEGIN DELETE FROM pedidos_compra WHERE id = ped; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('CMP-04 pedido com recebimento', msg, 'PEDIDO_COM_ENTREGA');
  UPDATE recebimentos_compra SET status = 'CANCELADO' WHERE id = r;
  BEGIN DELETE FROM recebimentos_compra WHERE id = r; DELETE FROM pedidos_compra WHERE id = ped; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('CMP-04 pedido sem entrega continua excluível', msg, 'ok');

  -- ── adiantamento ──
  INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, data_emissao, status) VALUES (t, fa, forn, 'ZZ14C TIT', 100, hoje, hoje, 'PENDENTE') RETURNING id INTO ti;
  INSERT INTO adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, valor, data) VALUES (t, fa, forn, 'FORNECEDOR', 100, hoje - 70) RETURNING id INTO ad;
  INSERT INTO periodos_contabeis (tenant_id, fazenda_id, ano, mes, status) VALUES (t, fa, extract(year FROM hoje - 60), extract(month FROM hoje - 60), 'FECHADO');
  BEGIN PERFORM compensar_adiantamento(ad, 'PAGAR', ti, 50, hoje - 60); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM ILIKE '%fechad%' THEN 'recusou' ELSE SQLERRM END; END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-10 compensar em mês fechado', msg, 'recusou');
  BEGIN PERFORM compensar_adiantamento(ad, 'PAGAR', ti, 50, hoje); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('FIN-10 em mês aberto continua', msg, 'ok');

  -- ── compra de gado ──
  PERFORM rpc_registrar_compra_animais(t,
    jsonb_build_object('id', c1, 'fazenda_id', fa, 'fornecedor_id', forn, 'data_compra', hoje - 2, 'quantidade_cabecas', 2, 'peso_total_kg', 600, 'valor_total', 9000, 'status', 'PENDENTE', 'gta_numero', 'ZZ1'),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ14CG1', 'sexo', 'M', 'peso_inicial', 200, 'peso_atual', 200, 'fazenda_id', fa, 'valor_compra', 3000, 'origem', 'COMPRA'),
                      jsonb_build_object('brinco', 'ZZ14CG2', 'sexo', 'M', 'peso_inicial', 400, 'peso_atual', 400, 'fazenda_id', fa, 'valor_compra', 6000, 'origem', 'COMPRA')));
  UPDATE contas_pagar SET parcela_num = 1 WHERE compra_id = c1;
  IF NOT FOUND THEN INSERT INTO contas_pagar (tenant_id, fazenda_id, fornecedor_id, compra_id, parcela_num, descricao, valor_total, data_vencimento, data_emissao, status) VALUES (t, fa, forn, c1, 1, 'ZZ14C GADO', 9000, hoje + 30, hoje, 'PENDENTE'); END IF;
  PERFORM rpc_concluir_compra_animais(t, c1, hoje, p_valor_final => 6000);
  SELECT valor_compra INTO n1 FROM animais WHERE lote_compra_id = c1 AND peso_inicial = 200;
  SELECT valor_compra INTO n2 FROM animais WHERE lote_compra_id = c1 AND peso_inicial = 400;
  INSERT INTO zz(n, obt, esp) VALUES ('CPG-03 acerto mantém a proporção do rateio', concat_ws('/', trim_scale(n1), trim_scale(n2)), '2000/4000');

  -- ── frota ──
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, status, tipo_medidor) VALUES (t, fa, 'ZZ14C TRATOR', 'Trator', 'active', 'HORIMETRO') RETURNING id INTO mq;
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, mq, hoje, '[{"item":"Freio","ok":false,"critico":true}]') RETURNING id INTO ck;
  INSERT INTO zz(n, obt, esp) SELECT 'FRO-20 checklist e ordem na fazenda da máquina', concat_ws('/', c.fazenda_id = fa, (SELECT o.fazenda_id = fa FROM manutencao_frota o WHERE o.checklist_id = ck)), 't/t' FROM frota_checklists c WHERE c.id = ck;
  BEGIN DELETE FROM frota_checklists WHERE id = ck; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 16); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FRO-20 checklist com ordem aberta não sai', msg, 'CHECKLIST_COM_OS');
  UPDATE manutencao_frota SET status = 'cancelled' WHERE checklist_id = ck;
  BEGIN PERFORM frota_baixar_maquina(mq, hoje, 'VENDA', 1000, NULL, hoje); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM LIKE '%quem comprou%' THEN 'recusou' ELSE SQLERRM END; END;
  INSERT INTO zz(n, obt, esp) VALUES ('FRO-30 venda sem comprador', msg, 'recusou');
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, tipo) VALUES (t, fa, 'ZZ14C TANQUE', 'active', 'Tanque') RETURNING id INTO tq;
  INSERT INTO frota_bomba_fechamentos (tenant_id, fazenda_id, deposito_id, data_inicio, data_fim, leitura_inicial, leitura_final) VALUES (t, fa, tq, hoje - 10, hoje - 6, 0, 100) RETURNING id INTO b1;
  INSERT INTO frota_bomba_fechamentos (tenant_id, fazenda_id, deposito_id, data_inicio, data_fim, leitura_inicial, leitura_final) VALUES (t, fa, tq, hoje - 5, hoje - 1, 100, 200) RETURNING id INTO b2;
  BEGIN DELETE FROM frota_bomba_fechamentos WHERE id = b1; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 24); END;
  INSERT INTO zz(n, obt, esp) VALUES ('FRO-19 fechamento do meio não sai', msg, 'BOMBA_FECHAMENTO_NO_MEIO');
  BEGIN DELETE FROM frota_bomba_fechamentos WHERE id = b2; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('FRO-19 o último sai', msg, 'ok');

  -- ── plano e segurança ──
  UPDATE tenants SET plano = 'Plano Cria' WHERE id = t;
  SELECT count(*) INTO q FROM unidades WHERE tenant_id = t AND coalesce(ativo, true);
  BEGIN
    FOR i IN q..1 LOOP INSERT INTO unidades (tenant_id, nome, tipo) VALUES (t, 'ZZ14C U' || i, 'FILIAL'); END LOOP;
    INSERT INTO unidades (tenant_id, nome, tipo) VALUES (t, 'ZZ14C U9', 'FILIAL'); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM LIKE '%permite até 1 empresa%' THEN 'recusou' ELSE SQLERRM END; END;
  INSERT INTO zz(n, obt, esp) VALUES ('SAAS-06 empresa acima do plano', msg, 'recusou');
  SELECT users_limit + fn_addon_total(t, 'users') INTO lim FROM fn_plano_limites('Plano Cria');
  -- enche o plano com um acesso inativo no meio
  INSERT INTO tenant_membros (user_id, tenant_id, role, ativo) VALUES (u2, t, 'USER', false);
  UPDATE saas_plans SET users_limit = (SELECT count(*) FROM tenant_membros WHERE tenant_id = t AND ativo) + 1 WHERE name = 'Plano Cria';
  BEGIN INSERT INTO tenant_membros (user_id, tenant_id, role) VALUES (u3, t, 'USER'); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('SAAS-07 acesso inativo não ocupa vaga', msg, 'ok');
  BEGIN UPDATE tenant_membros SET ativo = true WHERE user_id = u2 AND tenant_id = t; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := CASE WHEN SQLERRM LIKE 'Limite de%' THEN 'recusou' ELSE SQLERRM END; END;
  INSERT INTO zz(n, obt, esp) VALUES ('SAAS-07 reativar além do limite', msg, 'recusou');
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-08 vínculo de usuário fica na trilha', (count(*) > 0)::text, 'true' FROM audit_logs WHERE tenant_id = t AND entity = 'tenant_membros' AND entity_id = u3;
  INSERT INTO api_keys (tenant_id, nome, prefixo, hash) VALUES (t, 'ZZ14C', 'zz', 'segredo-zz');
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-08 chave na trilha sem o segredo', count(*) || '/' || count(*) FILTER (WHERE new_data::text LIKE '%segredo-zz%'), '1/0' FROM audit_logs WHERE tenant_id = t AND entity = 'api_keys' AND new_data->>'nome' = 'ZZ14C';
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-08 troca de plano na trilha', (count(*) > 0)::text || '/' || bool_or(new_data ? 'gateway_ids')::text, 'true/false' FROM audit_logs WHERE tenant_id = t AND entity = 'tenants';
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-03 vagas contam só quem está ativo', (fn_vagas_de_usuario(t) IS NULL OR fn_vagas_de_usuario(t) <= 0)::text, 'true';
  -- ADM-04: login sem empresa só entra quando aceita, e a empresa passa a ser a ativa
  DELETE FROM tenant_membros WHERE user_id = u3; UPDATE profiles SET tenant_id = NULL WHERE id = u3;
  UPDATE tenants SET plano = NULL WHERE id = t;
  INSERT INTO tenant_convites (tenant_id, user_id, role, expira_em) VALUES (t, u3, 'USER', now() + interval '1 day') RETURNING id INTO c1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u3, 'role', 'authenticated')::text, true);
  BEGIN PERFORM responder_convite(c1, true); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-04 aceitar o convite ativa a empresa', msg || '/' || coalesce((p.tenant_id = t)::text, 'nula') || '/' || (SELECT count(*) FROM tenant_membros m WHERE m.user_id = u3 AND m.tenant_id = t), 'ok/true/1' FROM profiles p WHERE p.id = u3;
  UPDATE auth.users SET banned_until = '2099-12-31 23:59:59Z' WHERE id = u3;
  PERFORM admin_set_user_ban(u3, false);
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-07 bloqueio do sistema não é desfeito pela empresa', (banned_until > now())::text, 'true' FROM auth.users WHERE id = u3;
  PERFORM admin_set_user_ban(u3, true);
  INSERT INTO zz(n, obt, esp) SELECT 'ADM-07 nem trocado ao inativar', isfinite(banned_until)::text, 'true' FROM auth.users WHERE id = u3;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM fn_custo_medio_em(t, pr, db, hoje); msg := 'ACEITOU'; EXCEPTION WHEN insufficient_privilege THEN msg := 'recusou'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('SEG-02 função de apoio fora da API', msg, 'recusou');
  DELETE FROM profiles WHERE id = u1;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) SELECT 'SEG-04 perfil próprio não é apagado', count(*)::text, '1' FROM profiles WHERE id = u1;

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k.k)
    INTO falhas, rel FROM zz k;
  RAISE EXCEPTION E'LOTE 14 C: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
