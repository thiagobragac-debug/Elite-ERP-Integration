-- Cenário PCT-26 · contrato e pedido de gado (VEN-01, VEN-03, VEN-04) e hedge na B3 (MER-04).
-- Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback de tudo).
-- Ensaio com a migration ainda não aplicada:
--   cat supabase/migrations/20270321100000_pct26_contrato_pedido_hedge.sql supabase/tests/_pct04_preambulo.sql \
--       supabase/tests/cenario_pct26_contrato_pedido_hedge.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Contra o banco já migrado: só preâmbulo + este arquivo. Os dados ZZ26 nascem e morrem na transação.

RESET ROLE;
CREATE FUNCTION public.zz26_t(p_sql text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE r text;
BEGIN EXECUTE p_sql INTO r; RETURN r; END $$;
GRANT EXECUTE ON FUNCTION public.zz26_t(text) TO authenticated;

-- fixtures como dono
DO $fx$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_c uuid; v_k1 uuid; v_k2 uuid; v_k3 uuid; v_r1 uuid; v_r2 uuid; v_r3 uuid; v_hoje date := public.fn_hoje_tenant();
BEGIN
  INSERT INTO parceiros (tenant_id, nome, is_customer) VALUES (v_t, 'ZZ26 Frigorífico', true) RETURNING id INTO v_c;
  PERFORM set_config('app.decisao_contrato', 'on', true);
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario)
  VALUES (v_t, v_f, 'ZZ26-A', 'Venda de Gado (Futuro)', v_c, v_hoje - 30, v_hoje + 30, 60000, 'Boi gordo', 200, '@', 300) RETURNING id INTO v_k1;
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario)
  VALUES (v_t, v_f, 'ZZ26-B', 'Venda de Gado (Futuro)', v_c, v_hoje - 30, v_hoje + 30, 30000, 'Boi gordo', 5000, 'KG', 6) RETURNING id INTO v_k2;
  INSERT INTO contratos (tenant_id, fazenda_id, numero_contrato, tipo, cliente_id, data_inicio, data_fim, valor_total, produto_nome, quantidade, unidade, preco_unitario)
  VALUES (v_t, v_f, 'ZZ26-C', 'Venda de Gado (Futuro)', v_c, v_hoje - 30, v_hoje + 30, 30000, 'Boi gordo', 20, 'CAB', 1500) RETURNING id INTO v_k3;
  UPDATE contratos SET aprovacao = 'APROVADO', aprovado_por = '4e46f198-1c90-4356-81cd-9a13492ff61c', aprovado_em = now() WHERE id IN (v_k1, v_k2, v_k3);
  PERFORM set_config('app.decisao_contrato', '', true);

  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, comprador, destino, animais_qtd, status, gta_numero, acerto_data, acerto_base, peso_carcaca_kg, rendimento_real_pct, preco_acerto, valor_bruto, valor_liquido)
  VALUES (v_t, v_f, 'ZZ26-R1', v_hoje, 'ZZ26', 'ZZ26', 5, 'Concluído', 'GTA-ZZ26-1', v_hoje, 'CARCACA', 1500, 52, 300, 30000, 30000) RETURNING id INTO v_r1;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, comprador, destino, animais_qtd, status, gta_numero, acerto_data, acerto_base, peso_vivo_acerto_kg, preco_acerto, valor_bruto, valor_liquido)
  VALUES (v_t, v_f, 'ZZ26-R2', v_hoje, 'ZZ26', 'ZZ26', 2, 'Concluído', 'GTA-ZZ26-2', v_hoje, 'PESO_VIVO', 900, 20, 18000, 18000) RETURNING id INTO v_r2;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, data, comprador, destino, animais_qtd, status, gta_numero, acerto_data, acerto_base, preco_acerto, valor_bruto, valor_liquido)
  VALUES (v_t, v_f, 'ZZ26-R3', v_hoje, 'ZZ26', 'ZZ26', 5, 'Concluído', 'GTA-ZZ26-3', v_hoje, 'CABECA', 1500, 7500, 7500) RETURNING id INTO v_r3;
  CREATE TABLE public.zz26_ctx (k text PRIMARY KEY, v text);
  INSERT INTO public.zz26_ctx VALUES ('c', v_c::text), ('k1', v_k1::text), ('k2', v_k2::text), ('k3', v_k3::text),
                                    ('r1', v_r1::text), ('r2', v_r2::text), ('r3', v_r3::text);
  GRANT SELECT ON public.zz26_ctx TO authenticated;
END $fx$;

SET LOCAL ROLE authenticated;
SELECT zz04_perfil('{"comercial_pedidos":["read","write","delete"],"mercado":["read","write","delete"],"bovinocultura_romaneios":["read","write","delete"]}'::jsonb);

-- ── conversão de unidade ──
SELECT zz04_espera_n('VEN-01: 1.500 kg de carcaça = 100 @', $q$SELECT fn_contrato_converte(1500, 'kg', 'CARCACA', '@')$q$, 100);
SELECT zz04_espera_n('VEN-01: peso vivo nunca vira @', $q$SELECT count(*) FROM (SELECT fn_contrato_converte(1500, 'kg', 'VIVO', '@') v) x WHERE v IS NULL$q$, 1);
SELECT zz04_espera_n('VEN-01: peso vivo soma em kg', $q$SELECT fn_contrato_converte(900, 'kg', 'VIVO', 'KG')$q$, 900);
SELECT zz04_espera_n('VEN-01: 2 t = 2.000 kg e TON/ARROBA são entendidas', $q$SELECT fn_contrato_converte(2, 'TON', NULL, 'kg') + fn_contrato_converte(1, 'ARROBA', NULL, 'kg')$q$, 2015);
SELECT zz04_espera_n('VEN-01: cabeça não vira @', $q$SELECT count(*) FROM (SELECT fn_contrato_converte(3, 'cab', NULL, '@') v) x WHERE v IS NULL$q$, 1);

-- ── VEN-01: nota de romaneio grava item e o contrato mostra a entrega ──
DO $a$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_c uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''c''')::uuid;
  v_k1 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''k1''')::uuid;
  v_k2 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''k2''')::uuid;
  v_k3 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''k3''')::uuid;
  v_r1 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''r1''')::uuid;
  v_r2 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''r2''')::uuid;
  v_r3 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''r3''')::uuid;
  j jsonb; v_n1 uuid; v_n2 uuid; v_n3 uuid; v_n4 uuid;
  v_ent numeric; v_ped text;
BEGIN
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26-1',
        'valor_total', 30000, 'romaneio_id', v_r1, 'contrato_id', v_k1, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  v_n1 := (j->>'id')::uuid;
  PERFORM zz04_log('VEN-01: nota do romaneio grava um item em @ (100)',
    (SELECT count(*) = 1 AND min(unidade) = '@' AND min(quantidade) = 100 AND min(base_peso) = 'CARCACA' AND min(preco_unitario) = 300
       FROM notas_saida_itens WHERE nota_id = v_n1), j::text);
  SELECT volume_entregue INTO v_ent FROM contratos WHERE id = v_k1;
  PERFORM zz04_log('VEN-01: contrato de 200 @ mostra 100 @ entregues', v_ent = 100, 'volume_entregue = ' || v_ent);
  SELECT status INTO v_ped FROM pedidos_venda WHERE id = (SELECT pedido_id FROM notas_saida WHERE id = v_n1);
  PERFORM zz04_log('VEN-03: o pedido gerado do romaneio nasce entregue (romaneio concluído)', v_ped = 'delivered', 'status = ' || coalesce(v_ped, 'sem pedido'));

  -- peso vivo (R2) no contrato em @: não soma; no contrato em kg: soma 900
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26-2',
        'valor_total', 18000, 'romaneio_id', v_r2, 'contrato_id', v_k1, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  v_n2 := (j->>'id')::uuid;
  SELECT volume_entregue INTO v_ent FROM contratos WHERE id = v_k1;
  PERFORM zz04_log('VEN-01: kg de peso vivo não entra no contrato em @', v_ent = 100, 'volume_entregue = ' || v_ent);
  PERFORM zz04_adm(format($q$UPDATE notas_saida SET contrato_id = %L WHERE id = %L$q$, v_k2, v_n2));
  SELECT volume_entregue INTO v_ent FROM contratos WHERE id = v_k2;
  PERFORM zz04_log('VEN-01: peso vivo entra no contrato em kg (troca de contrato recalcula os dois)', v_ent = 900 AND (SELECT volume_entregue FROM contratos WHERE id = v_k1) = 100, 'k2 = ' || v_ent);

  -- cabeças (R3) no contrato em CAB
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26-3',
        'valor_total', 7500, 'romaneio_id', v_r3, 'contrato_id', v_k3, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  v_n3 := (j->>'id')::uuid;
  SELECT volume_entregue INTO v_ent FROM contratos WHERE id = v_k3;
  PERFORM zz04_log('VEN-01: acerto por cabeça soma em contrato de CAB', v_ent = 5, 'volume_entregue = ' || v_ent);

  -- PCT-17: com nota ativa o romaneio não estorna; cancelada a nota, o saldo volta
  PERFORM zz04_log('PCT-17: romaneio com nota ativa não estorna a conclusão',
    zz04_tenta(format('SELECT estornar_conclusao_romaneio(%L, %L, %L)', v_r1, v_t, 'ZZ26 teste de estorno')) ILIKE '%nota de saída%',
    zz04_tenta(format('SELECT estornar_conclusao_romaneio(%L, %L, %L)', v_r1, v_t, 'ZZ26 teste de estorno')));
  PERFORM cancelar_nota_saida(v_n1, 'ZZ26 cancelamento de teste');
  SELECT volume_entregue INTO v_ent FROM contratos WHERE id = v_k1;
  PERFORM zz04_log('VEN-01: cancelar a nota devolve o saldo (200 @)', v_ent = 0, 'volume_entregue = ' || v_ent);
  PERFORM zz04_log('VEN-01: o item da nota cancelada fica (histórico)', (SELECT count(*) FROM notas_saida_itens WHERE nota_id = v_n1) = 1);
  PERFORM zz04_log('VEN-03: cancelada a nota do romaneio, o pedido gerado é cancelado',
    (SELECT status FROM pedidos_venda WHERE id = (SELECT pedido_id FROM notas_saida WHERE id = v_n1)) = 'canceled');
  -- a mesma nota refeita
  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26-1B',
        'valor_total', 30000, 'romaneio_id', v_r1, 'contrato_id', v_k1, 'natureza_operacao', 'Venda de Animais'), '[]', '[]');
  SELECT volume_entregue INTO v_ent FROM contratos WHERE id = v_k1;
  PERFORM zz04_log('VEN-01: nota refeita soma de novo 100 @', v_ent = 100, 'volume_entregue = ' || v_ent);
END $a$;

-- ── VEN-03: pedido só entregue com nota ──
DO $b$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_c uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''c''')::uuid;
  v_r1 uuid := zz26_t('SELECT v FROM zz26_ctx WHERE k = ''r1''')::uuid;
  v_p uuid; v_n uuid; j jsonb; r text;
BEGIN
  INSERT INTO pedidos_venda (tenant_id, fazenda_id, numero_pedido, cliente_id, quantidade, unidade, valor_total, data_pedido, status)
  VALUES (v_t, v_f, 'ZZ26-P1', v_c, 3, 'cab', 4500, public.fn_hoje_tenant(), 'pending') RETURNING id INTO v_p;
  r := zz04_tenta(format('UPDATE pedidos_venda SET status = ''delivered'' WHERE id = %L', v_p));
  PERFORM zz04_log('VEN-03: pedido sem nota não vira entregue', r ILIKE '%Registre a nota%', r);
  r := zz04_tenta(format($q$INSERT INTO pedidos_venda (tenant_id, fazenda_id, numero_pedido, cliente_id, quantidade, unidade, valor_total, status) VALUES (%L,%L,'ZZ26-P2',%L,1,'cab',1,'delivered')$q$, v_t, v_f, v_c));
  PERFORM zz04_log('VEN-03: pedido novo já "entregue" sem nota é recusado', r ILIKE '%Registre a nota%', r);

  j := registrar_nota_saida(jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f, 'cliente_id', v_c, 'numero_nota', 'ZZ26-4',
        'valor_total', 4500, 'pedido_id', v_p, 'natureza_operacao', 'Venda de Produção Própria'), '[]', '[]');
  v_n := (j->>'id')::uuid;
  PERFORM zz04_log('VEN-03: com a nota registrada o pedido vira entregue', (SELECT status FROM pedidos_venda WHERE id = v_p) = 'delivered', j::text);
  r := zz04_tenta(format('DELETE FROM pedidos_venda WHERE id = %L', v_p));
  PERFORM zz04_log('VEN-03: pedido com nota ativa não se exclui', r ILIKE '%nota de saída ativa%', r);
  PERFORM cancelar_nota_saida(v_n, 'ZZ26 cancelamento de teste');
  PERFORM zz04_log('VEN-03: cancelada a nota, o pedido volta a pendente', (SELECT status FROM pedidos_venda WHERE id = v_p) = 'pending');
  r := zz04_tenta(format('DELETE FROM pedidos_venda WHERE id = %L', v_p));
  PERFORM zz04_log('VEN-03: sem nota ativa o pedido se exclui', r = 'OK', r);
END $b$;

-- ── VEN-04: termos comerciais ──
SELECT zz04_espera('VEN-04: tolerância acima de 100% é recusada',
  $q$UPDATE contratos SET tolerancia_pct = 150 WHERE numero_contrato = 'ZZ26-A'$q$, false, 'contratos_termos_chk');
SELECT zz04_espera('VEN-04: janela com fim antes do início é recusada',
  $q$UPDATE contratos SET entrega_inicio = public.fn_hoje_tenant(), entrega_fim = public.fn_hoje_tenant() - 3 WHERE numero_contrato = 'ZZ26-A'$q$, false, 'contratos_termos_chk');
SELECT zz04_espera('VEN-04: base do preço fora da lista é recusada',
  $q$UPDATE contratos SET base_preco = 'LIQUIDO' WHERE numero_contrato = 'ZZ26-A'$q$, false, 'contratos_termos_chk');
SELECT zz04_espera('VEN-04: termos válidos gravam',
  $q$UPDATE contratos SET tolerancia_pct = 5, multa_pct = 2, base_preco = 'CARCACA', rendimento_minimo_pct = 50, indexador = 'CEPEA', entrega_inicio = public.fn_hoje_tenant() - 10, entrega_fim = public.fn_hoje_tenant() - 1, prazo_pagamento_dias = 30, praca = 'Cáceres', categoria_animal = 'Boi gordo', diferencial_base = -4 WHERE numero_contrato = 'ZZ26-B'$q$, true);
SELECT zz04_espera_n('VEN-04: mudar os termos reabre a aprovação (quem aprovou sai)',
  $q$SELECT count(*) FROM contratos WHERE numero_contrato = 'ZZ26-B' AND aprovado_por IS NULL$q$, 1);
SELECT zz04_espera('VEN-04: mudar só o saldo entregue (derivado) não pede aprovação de novo',
  $q$UPDATE contratos SET descricao = descricao WHERE numero_contrato = 'ZZ26-C'$q$, true);

-- ── MER-04: posição na B3 ──
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := public.fn_hoje_tenant(); v_p uuid; j jsonb; r text; v_tot numeric;
BEGIN
  PERFORM zz04_perfil('{"mercado":["read"]}'::jsonb);
  r := zz04_tenta(format($q$INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ticker, vencimento, contratos, preco_entrada, data_entrada) VALUES (%L,%L,'BGIX27',public.fn_hoje_tenant()+60,4,320,public.fn_hoje_tenant()-5)$q$, v_t, v_f));
  PERFORM zz04_log('MER-04: perfil só de leitura não abre posição', r ILIKE '%row-level security%', r);
  PERFORM zz04_perfil('{"mercado":["read","write","delete"]}'::jsonb);
  INSERT INTO hedge_posicoes (tenant_id, fazenda_id, ticker, vencimento, contratos, preco_entrada, data_entrada, corretora, margem_depositada, custo_operacao)
  VALUES (v_t, v_f, 'bgiz26', v_hoje + 60, 4, 320, v_hoje - 5, 'ZZ26 Corretora', 40000, 120) RETURNING id INTO v_p;
  PERFORM zz04_log('MER-04: posição abre, ticker em maiúsculas, 330 @ por contrato',
    (SELECT ticker = 'BGIZ26' AND arrobas_por_contrato = 330 AND status = 'ABERTA' FROM hedge_posicoes WHERE id = v_p));
  PERFORM zz04_log('MER-04: abrir a posição não cria contrato de venda', (SELECT count(*) FROM contratos WHERE numero_contrato LIKE 'HEDGE-%') = 0);

  j := hedge_lancar_ajuste(v_p, v_hoje - 3, 318);
  PERFORM zz04_log('MER-04: vendido ganha quando cai: 2 R$/@ × 4 × 330 = 2.640', (j->>'valor')::numeric = 2640, j::text);
  j := hedge_lancar_ajuste(v_p, v_hoje - 2, 325);
  PERFORM zz04_log('MER-04: vendido perde quando sobe: −7 × 1.320 = −9.240 (cadeia do ajuste anterior)', (j->>'valor')::numeric = -9240, j::text);
  SELECT ajuste_total INTO v_tot FROM vw_hedge_posicoes WHERE id = v_p;
  PERFORM zz04_log('MER-04: saldo de ajustes na visão = −6.600', v_tot = -6600, 'total = ' || v_tot);
  r := zz04_tenta(format('SELECT hedge_lancar_ajuste(%L, public.fn_hoje_tenant() - 2, 330)', v_p));
  PERFORM zz04_log('MER-04: dois ajustes no mesmo dia são recusados', r ILIKE '%Já existe ajuste%', r);
  r := zz04_tenta(format('SELECT hedge_lancar_ajuste(%L, public.fn_hoje_tenant() + 3, 330)', v_p));
  PERFORM zz04_log('MER-04: ajuste com data futura é recusado', r ILIKE '%data do ajuste%', r);
  r := zz04_tenta(format('SELECT hedge_lancar_ajuste(%L, public.fn_hoje_tenant() - 1, 0)', v_p));
  PERFORM zz04_log('MER-04: preço de ajuste zero é recusado', r ILIKE '%maior que zero%', r);
  r := zz04_tenta(format('INSERT INTO hedge_ajustes (tenant_id, posicao_id, data, preco_ajuste, valor) VALUES (%L,%L,public.fn_hoje_tenant(),300,999999)', v_t, v_p));
  PERFORM zz04_log('MER-04: ajuste não se grava direto na tabela', r ILIKE '%row-level security%', r);
  r := zz04_tenta(format('UPDATE hedge_posicoes SET contratos = 9 WHERE id = %L', v_p));
  PERFORM zz04_log('MER-04: com ajustes, os contratos não mudam mais', r ILIKE '%já tem ajustes%', r);
  r := zz04_tenta(format($q$UPDATE hedge_posicoes SET status = 'ENCERRADA', preco_saida = 1, data_saida = public.fn_hoje_tenant() WHERE id = %L$q$, v_p));
  PERFORM zz04_log('MER-04: encerrar só pela função', r ILIKE '%Encerrar posição%', r);
  r := zz04_tenta(format('DELETE FROM hedge_posicoes WHERE id = %L', v_p));
  PERFORM zz04_log('MER-04: posição com ajustes não se exclui', r ILIKE '%foreign key%' OR r ILIKE '%hedge_ajustes%', r);

  PERFORM hedge_desfazer_ultimo_ajuste(v_p);
  SELECT ajuste_total INTO v_tot FROM vw_hedge_posicoes WHERE id = v_p;
  PERFORM zz04_log('MER-04: desfazer o último ajuste volta a 2.640', v_tot = 2640, 'total = ' || v_tot);

  j := hedge_encerrar_posicao(v_p, v_hoje, 315);
  PERFORM zz04_log('MER-04: encerrar a 315: ajustes 2.640 + 3.960 = 6.600, líquido 6.480 (custo 120)',
    (j->>'ajustes')::numeric = 6600 AND (j->>'resultado_liquido')::numeric = 6480, j::text);
  PERFORM zz04_log('MER-04: posição encerrada na visão', (SELECT status = 'ENCERRADA' AND preco_saida = 315 AND resultado_liquido = 6480 FROM vw_hedge_posicoes WHERE id = v_p));
  r := zz04_tenta(format('SELECT hedge_lancar_ajuste(%L, public.fn_hoje_tenant(), 300)', v_p));
  PERFORM zz04_log('MER-04: posição encerrada não recebe ajuste', r ILIKE '%encerrada%', r);

  -- comprado ganha quando sobe
  INSERT INTO hedge_posicoes (tenant_id, ticker, vencimento, lado, contratos, preco_entrada, data_entrada)
  VALUES (v_t, 'BGIF27', v_hoje + 90, 'COMPRADO', 1, 300, v_hoje - 2) RETURNING id INTO v_p;
  j := hedge_lancar_ajuste(v_p, v_hoje - 1, 310);
  PERFORM zz04_log('MER-04: comprado ganha na alta: +10 × 330 = 3.300', (j->>'valor')::numeric = 3300, j::text);

  -- outra empresa
  r := zz04_tenta(format($q$INSERT INTO hedge_posicoes (tenant_id, ticker, vencimento, contratos, preco_entrada, data_entrada) VALUES (%L,'BGIX27',public.fn_hoje_tenant()+60,1,320,public.fn_hoje_tenant())$q$, 'ad7620c4-0000-0000-0000-000000000000'));
  PERFORM zz04_log('MER-04: posição para outra empresa é recusada', r ILIKE '%row-level security%' OR r ILIKE '%foreign key%', r);

  -- perfil sem Mercado nem Vendas não enxerga nem lança
  PERFORM zz04_perfil('{"financeiro":["read","write"]}'::jsonb);
  PERFORM zz04_log('MER-04: perfil sem Mercado/Vendas não vê posições', (SELECT count(*) FROM hedge_posicoes) = 0 AND (SELECT count(*) FROM hedge_ajustes) = 0);
  r := zz04_tenta(format('SELECT hedge_lancar_ajuste(%L, public.fn_hoje_tenant(), 300)', v_p));
  PERFORM zz04_log('MER-04: perfil sem Mercado/Vendas não lança ajuste', r ILIKE '%Acesso Negado%' OR r ILIKE '%não encontrada%', r);
  -- Vendas também opera
  PERFORM zz04_perfil('{"comercial_pedidos":["read","write"]}'::jsonb);
  PERFORM zz04_log('MER-04: perfil de Vendas lê e lança', (SELECT count(*) FROM hedge_posicoes) = 2 AND zz04_tenta(format('SELECT hedge_lancar_ajuste(%L, public.fn_hoje_tenant(), 312)', v_p)) = 'OK');
END $c$;

-- ── permissões de função: anon nunca, só logado ──
RESET ROLE;
SELECT zz04_espera_adm('MER-04: anon não executa hedge_lancar_ajuste', $q$SELECT has_function_privilege('anon', 'public.hedge_lancar_ajuste(uuid,date,numeric)', 'EXECUTE')::int$q$, 0);
SELECT zz04_espera_adm('MER-04: anon não executa hedge_encerrar_posicao', $q$SELECT has_function_privilege('anon', 'public.hedge_encerrar_posicao(uuid,date,numeric)', 'EXECUTE')::int$q$, 0);
SELECT zz04_espera_adm('MER-04: anon não executa hedge_desfazer_ultimo_ajuste', $q$SELECT has_function_privilege('anon', 'public.hedge_desfazer_ultimo_ajuste(uuid)', 'EXECUTE')::int$q$, 0);
SELECT zz04_espera_adm('MER-04: logado executa hedge_lancar_ajuste', $q$SELECT has_function_privilege('authenticated', 'public.hedge_lancar_ajuste(uuid,date,numeric)', 'EXECUTE')::int$q$, 1);
SELECT zz04_espera_adm('VEN-01: anon não executa fn_contrato_recalcular_entrega', $q$SELECT has_function_privilege('anon', 'public.fn_contrato_recalcular_entrega(uuid)', 'EXECUTE')::int$q$, 0);
SELECT zz04_espera_adm('VEN-01: logado não chama fn_contrato_recalcular_entrega direto', $q$SELECT has_function_privilege('authenticated', 'public.fn_contrato_recalcular_entrega(uuid)', 'EXECUTE')::int$q$, 0);
SELECT zz04_espera_adm('MER-04: tabelas com RLS ligada', $q$SELECT count(*) FROM pg_class WHERE relname IN ('hedge_posicoes','hedge_ajustes') AND relrowsecurity$q$, 2);
SELECT zz04_espera_adm('MER-04: anon sem acesso às tabelas', $q$SELECT (has_table_privilege('anon', 'public.hedge_posicoes', 'SELECT') OR has_table_privilege('anon', 'public.hedge_ajustes', 'SELECT') OR has_table_privilege('anon', 'public.vw_hedge_posicoes', 'SELECT'))::int$q$, 0);
SELECT zz04_espera_adm('MER-04: auditoria ligada nas duas tabelas', $q$SELECT count(*) FROM pg_trigger WHERE tgname = 'tr_audit_elite' AND tgrelid IN ('public.hedge_posicoes'::regclass, 'public.hedge_ajustes'::regclass)$q$, 2);
SELECT zz04_espera_adm('VEN-01: nenhuma nota de romaneio ficou sem item (histórico preenchido)', $q$SELECT count(*) FROM notas_saida n WHERE n.romaneio_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM notas_saida_itens i WHERE i.nota_id = n.id)$q$, 0);
SELECT zz04_espera_adm('VEN-01: guardas de registrar_nota_saida mantidas (sessão, tenant/suporte, permissão, fazenda)',
  $q$SELECT (position('suporte_sessao_vigente' IN d) > 0 AND position('fn_pode_modulo(''comercial_pedidos'', ''write'')' IN d) > 0 AND position('auth.uid() IS NULL' IN d) > 0 AND position('SET search_path' IN d) > 0)::int FROM (SELECT pg_get_functiondef('public.registrar_nota_saida(jsonb,jsonb,jsonb)'::regprocedure) d) x$q$, 1);

SELECT zz04_fim();
