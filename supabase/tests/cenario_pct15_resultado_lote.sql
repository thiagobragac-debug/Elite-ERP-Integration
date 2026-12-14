-- Cenário PCT-15 · resultado e fechamento do lote. Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback).
-- Ensaio com as migrations ainda não aplicadas (em C:\Saas):
--   cat supabase/migrations/20261230100000_pct15_resultado_lote.sql \
--       supabase/migrations/20261230110000_pct15_titulos_automaticos.sql \
--       supabase/migrations/20261230120000_pct15_fechamento_confinamento.sql \
--       supabase/migrations/20261230130000_pct15_painel_e_margem_leem_resultado.sql \
--       supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct15_resultado_lote.sql > t.sql
--   npx supabase db query --linked -f t.sql        (o preâmbulo abre o BEGIN; a exceção final desfaz tudo)
-- Contra o banco já migrado: só preâmbulo + este arquivo. Todos os dados ZZ15 nascem e morrem dentro da transação.
--
-- Lote ZZ15 Lote: a1..a4 (R$ 3.000 de compra, 400 kg de entrada, 520 kg hoje), a5 comprado e morto.
--   trato R$ 500 em a1..a4 e R$ 100 em a5; a1..a3 vendidos (carcaça 1.500 kg no acerto, R$ 5.000 cada); a4 vivo.
--   aquisição 15.000 · trato 2.100 · total 17.100 · perdas 3.100 · vendidos 10.500 · receita 15.000
--   margem = 15.000 − 10.500 − 3.100 = 1.400 (466,67/cab · 14,00/@)
--   @ entrada = 4 × 400 × 0,48 ÷ 15 = 51,2 · @ saída = 100 (carcaça) + 520 × 0,52 ÷ 15 = 118,027 · produzidas 66,827
--   custo @ produzida: com perdas 2.100 ÷ 66,827 = 31,42 · sem perdas 2.000 ÷ 66,827 = 29,93
--   cabeça-dia: (55+55+55) + 60 + 50 = 275 → 2.100 ÷ 275 = 7,64
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_ini timestamptz := ((v_hoje - 60)::timestamp AT TIME ZONE 'America/Sao_Paulo');
  v_lote uuid; v_lote2 uuid; v_lote3 uuid; v_lote4 uuid; v_lote5 uuid;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid;
  v_rom uuid; v_rom2 uuid; v_tit uuid; v_conf uuid; v_conf2 uuid; v_conf3 uuid;
  v_j jsonb; v_k jsonb; v_x numeric; v_n int; v_txt text; v_cfg uuid; r record;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ15 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15-A1', v_lote, 'ATIVO', 520, 400, 3000, v_ini) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15-A2', v_lote, 'ATIVO', 520, 400, 3000, v_ini) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15-A3', v_lote, 'ATIVO', 520, 400, 3000, v_ini) RETURNING id INTO a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15-A4', v_lote, 'ATIVO', 520, 400, 3000, v_ini) RETURNING id INTO a4;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15-A5', v_lote, 'ATIVO', 450, 400, 3000, v_ini) RETURNING id INTO a5;

  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    SELECT v_t, v_f, x, v_lote, 'RECRIA', v_hoje - 30, 500, 1, 500 FROM unnest(ARRAY[a1, a2, a3, a4]) x;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    VALUES (v_t, v_f, a5, v_lote, 'RECRIA', v_hoje - 30, 100, 1, 100);

  -- a5 morre (a baixa zera o lote_id; o gatilho grava lote_saida_id)
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo, requer_gta, gta_confirmada, fazenda_origem_id)
    VALUES (v_t, v_f, a5, v_lote, NULL, ((v_hoje - 10)::timestamp AT TIME ZONE 'America/Sao_Paulo'), 'ZZ15 morte', false, false, v_f);
  UPDATE animais SET status = 'MORTO', lote_id = NULL, baixa_data = v_hoje - 10, baixa_tipo = 'MORTE', baixa_motivo = 'ZZ15' WHERE id = a5;

  -- venda de a1..a3 com acerto (carcaça 1.500 kg, R$ 5.000 por animal)
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, tipo_destino, nfe, gta_numero, status, data_chegada, valor_liquido, peso_carcaca_kg, acerto_em)
    VALUES (v_t, v_f, 'ZZ15-RM', 'ZZ15 Frigorifico', 'ZZ15', 'ABATE', 'ZZ15-NFE', 'ZZ15-GTA', 'Concluído', v_hoje - 5, 15000, 1500, now()) RETURNING id INTO v_rom;
  INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) VALUES (v_t, v_rom, a1, 520), (v_t, v_rom, a2, 520), (v_t, v_rom, a3, 520);
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo, requer_gta, gta_confirmada, fazenda_origem_id)
    SELECT v_t, v_f, x, v_lote, NULL, ((v_hoje - 5)::timestamp AT TIME ZONE 'America/Sao_Paulo'), 'SAÍDA ABATE — ZZ15', false, false, v_f FROM unnest(ARRAY[a1, a2, a3]) x;
  UPDATE animais SET status = 'ABATIDO', lote_id = NULL, pasto_id = NULL, romaneio_id = v_rom, valor_venda = 5000, baixa_data = v_hoje - 5, baixa_tipo = 'ABATE', baixa_motivo = 'ZZ15'
   WHERE id IN (a1, a2, a3);

  -- ── INT-07: resultado_lote ──
  v_j := resultado_lote(v_lote);
  PERFORM zz04_log('INT-07: entraram 5, atuais 1, vendidas 3, perdas 1',
     (v_j->>'cabecas_entraram')::int = 5 AND (v_j->>'cabecas_atuais')::int = 1 AND (v_j->>'vendidas')::int = 3 AND (v_j->>'perdas_qtd')::int = 1, v_j::text);
  PERFORM zz04_log('INT-07: aquisição 15.000, trato 2.100, total 17.100, perdas 3.100, vendidos 10.500',
     (v_j->>'custo_aquisicao')::numeric = 15000 AND (v_j->>'custo_nutricao')::numeric = 2100 AND (v_j->>'custo_total_com_perdas')::numeric = 17100
     AND (v_j->>'custo_perdas')::numeric = 3100 AND (v_j->>'custo_vendidos')::numeric = 10500, v_j::text);
  PERFORM zz04_log('INT-07: receita 15.000 e margem 1.400 (466,67/cab · 14,00/@)',
     (v_j->>'receita')::numeric = 15000 AND (v_j->>'margem')::numeric = 1400 AND (v_j->>'margem_cabeca')::numeric = 466.67
     AND (v_j->>'margem_arroba')::numeric = 14, v_j::text);
  PERFORM zz04_log('INT-07: @ entrada 51,2 · saída 118,027 · produzidas 66,827',
     (v_j->>'arrobas_entrada')::numeric = 51.2 AND (v_j->>'arrobas_saida')::numeric = 118.027 AND (v_j->>'arrobas_produzidas')::numeric = 66.827, v_j::text);
  PERFORM zz04_log('D-06: custo da @ produzida com perdas 31,42 e sem perdas 29,93; principal = com perdas',
     (v_j->>'custo_arroba_produzida_com_perdas')::numeric = 31.42 AND (v_j->>'custo_arroba_produzida_sem_perdas')::numeric = 29.93
     AND (v_j->>'custo_arroba_produzida')::numeric = 31.42, v_j::text);
  PERFORM zz04_log('INT-07: cabeça-dia 275 e custo 7,64',
     (v_j->>'cabeca_dias')::numeric = 275 AND (v_j->>'custo_cabeca_dia')::numeric = 7.64, v_j::text);
  PERFORM zz04_log('INT-07: resultado = soma do motor (custo_animais_resumo)',
     (v_j->>'custo_total_com_perdas')::numeric = (SELECT sum(total) FROM custo_animais_resumo(v_t, NULL, v_lote)), '');

  -- D-06: opção por fazenda do número principal
  SELECT id INTO v_cfg FROM fazendas WHERE tenant_id = v_t ORDER BY created_at, id LIMIT 1;
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'::jsonb), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}'::jsonb) || '{"custoArrobaSemPerdas":1}'::jsonb) WHERE id = '%s'$q$, v_cfg));
  v_k := resultado_lote(v_lote);
  PERFORM zz04_log('D-06: com custoArrobaSemPerdas=1 o principal vira 29,93',
     (v_k->>'custo_arroba_produzida')::numeric = 29.93 AND (v_k->>'principal_sem_perdas')::boolean, v_k::text);
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(configuracoes, '{pecuaria}', (configuracoes->'pecuaria') - 'custoArrobaSemPerdas') WHERE id = '%s'$q$, v_cfg));

  -- ── O mesmo número no painel, no romaneio e na lista do Financeiro ──
  v_k := get_dashboard_custeio(v_t, v_f, 52, NULL, 0, v_lote);
  PERFORM zz04_log('INT-08: painel (recortado no lote) = 31,42 por @ produzida, 7,64 por cabeça-dia',
     (v_k->>'custo_arroba_produzida')::numeric = 31.42 AND (v_k->>'custo_cabeca_dia')::numeric = 7.64, v_k::text);
  PERFORM zz04_log('INT-08: painel mantém as chaves antigas', (v_k ? 'custo_arroba') AND (v_k ? 'custo_arroba_sem_perdas') AND (v_k ? 'margem_cabeca'), '');
  v_k := margem_romaneio(v_rom);
  PERFORM zz04_log('INT-07: margem do romaneio traz o lote com a mesma @ produzida e a mesma margem',
     (v_k->'lotes'->0->>'custo_arroba_produzida')::numeric = 31.42 AND (v_k->'lotes'->0->>'margem')::numeric = 1400, v_k::text);
  SELECT x INTO v_k FROM resultado_lotes(v_f) x WHERE (x->>'lote_id')::uuid = v_lote;
  PERFORM zz04_log('INT-07: Financeiro › Custo por lote (resultado_lotes) = resultado_lote',
     v_k->>'margem' = v_j->>'margem' AND v_k->>'custo_arroba_produzida' = v_j->>'custo_arroba_produzida', v_k::text);

  -- ── VIVO-03: título da venda com lote, emissão, documento e parcela ──
  INSERT INTO contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, romaneio_id)
    VALUES (v_t, v_f, 'ZZ15 venda', 15000, v_hoje + 30, 'PENDENTE', v_rom) RETURNING id INTO v_tit;
  PERFORM zz04_adm(format($q$SELECT fn_romaneio_vincula_lote('%s')$q$, v_rom));
  SELECT lote_id, data_emissao, documento, parcela_num, parcela_total, centro_custo INTO r FROM contas_receber WHERE id = v_tit;
  PERFORM zz04_log('VIVO-03: título da venda com lote, emissão (chegada), documento (NF) e parcela 1/1',
     r.lote_id = v_lote AND r.data_emissao = v_hoje - 5 AND r.documento = 'ZZ15-NFE' AND r.parcela_num = 1 AND r.parcela_total = 1,
     coalesce(r.lote_id::text,'null') || '/' || coalesce(r.data_emissao::text,'null') || '/' || coalesce(r.documento,'null'));
  -- dois lotes no mesmo romaneio: rateio proporcional às cabeças (1 do lote A, 2 do lote B)
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ15 Lote B', 'ATIVO') RETURNING id INTO v_lote2;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, tipo_destino, status, data_chegada, valor_liquido)
    VALUES (v_t, v_f, 'ZZ15-RM2', 'ZZ15 Frigorifico', 'ZZ15', 'ABATE', 'Concluído', v_hoje - 1, 9000) RETURNING id INTO v_rom2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_saida_id, status, peso_atual, peso_inicial, valor_compra, romaneio_id, baixa_data, baixa_tipo)
    VALUES (v_t, v_f, 'ZZ15-B1', v_lote, 'ABATIDO', 500, 400, 1000, v_rom2, v_hoje - 1, 'ABATE'),
           (v_t, v_f, 'ZZ15-B2', v_lote2, 'ABATIDO', 500, 400, 1000, v_rom2, v_hoje - 1, 'ABATE'),
           (v_t, v_f, 'ZZ15-B3', v_lote2, 'ABATIDO', 500, 400, 1000, v_rom2, v_hoje - 1, 'ABATE');
  INSERT INTO contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, romaneio_id)
    VALUES (v_t, v_f, 'ZZ15 venda 2', 9000, v_hoje + 30, 'PENDENTE', v_rom2) RETURNING id INTO v_tit;
  PERFORM zz04_adm(format($q$SELECT fn_romaneio_vincula_lote('%s')$q$, v_rom2));
  SELECT count(*), COALESCE(sum(percentual), 0) INTO v_n, v_x FROM titulos_rateio_lotes WHERE titulo_id = v_tit AND titulo_tipo = 'RECEBER';
  PERFORM zz04_log('VIVO-03: romaneio de dois lotes vira rateio (2 linhas somando 100%) e o título fica sem lote único',
     v_n = 2 AND v_x = 100 AND (SELECT lote_id FROM contas_receber WHERE id = v_tit) IS NULL, v_n || '/' || v_x);

  -- ── VIVO-03: compra de animais grava lote, emissão, documento, parcela e grupo nos títulos ──
  v_lote3 := gen_random_uuid();
  v_k := rpc_registrar_compra_animais(v_t,
    jsonb_build_object('id', v_lote3, 'fazenda_id', v_f, 'data_compra', v_hoje - 2, 'quantidade_cabecas', 2, 'nota_fiscal', 'ZZ15-NFC', 'valor_total', 6000),
    jsonb_build_array(
      jsonb_build_object('brinco', 'ZZ15-C1', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', v_f, 'lote_id', v_lote2, 'valor_compra', 3000, 'categoria', 'Garrote'),
      jsonb_build_object('brinco', 'ZZ15-C2', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', v_f, 'lote_id', v_lote2, 'valor_compra', 3000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(
      jsonb_build_object('fazenda_id', v_f, 'descricao', 'ZZ15 parcela 1/2', 'valor_total', 3000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 2),
      jsonb_build_object('fazenda_id', v_f, 'descricao', 'ZZ15 parcela 2/2', 'valor_total', 3000, 'data_vencimento', v_hoje + 60, 'parcela_num', 2, 'parcela_total', 2),
      jsonb_build_object('fazenda_id', v_f, 'descricao', 'ZZ15 frete', 'valor_total', 500, 'data_vencimento', v_hoje + 2)));
  SELECT count(*) INTO v_n FROM contas_pagar WHERE compra_id = v_lote3 AND lote_id = v_lote2 AND data_emissao = v_hoje - 2 AND documento = 'ZZ15-NFC';
  PERFORM zz04_log('VIVO-03: os 3 títulos da compra nascem com lote, emissão e documento', v_n = 3, v_n::text);
  SELECT count(*) INTO v_n FROM contas_pagar WHERE compra_id = v_lote3 AND parcela_total = 2 AND grupo_parcelas = v_lote3;
  PERFORM zz04_log('VIVO-03: as 2 parcelas do vendedor trazem parcela_num/total e o grupo (= a compra)', v_n = 2, v_n::text);

  -- ── D-06: bezerro nascido com custo zero até a desmama ──
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, origem, data_nascimento) VALUES (v_t, v_f, 'ZZ15-N1', 'ATIVO', 'Nascido', v_hoje - 30) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, origem, data_nascimento) VALUES (v_t, v_f, 'ZZ15-N2', 'ATIVO', 'Nascido', v_hoje - 300) RETURNING id INTO a2;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    VALUES (v_t, v_f, a1, 'RECRIA', v_hoje, 50, 1, 50), (v_t, v_f, a2, 'RECRIA', v_hoje, 50, 1, 50);
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a1]);
  PERFORM zz04_log('D-06: bezerro de 30 dias (antes da desmama): custo 0', v_x = 0, v_x::text);
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a2]);
  PERFORM zz04_log('D-06: bezerro de 300 dias (depois da desmama): custo 50', v_x = 50, v_x::text);
  SELECT count(*) INTO v_n FROM custo_animal_itens(v_t, a1);
  PERFORM zz04_log('D-06: o extrato do bezerro na cria não lista o custo', v_n = 0, v_n::text);

  -- ── REB-18: encerrar lote ──
  v_txt := zz04_tenta(format($q$SELECT lote_finalizar('%s')$q$, v_lote));
  PERFORM zz04_log('REB-18: recusa encerrar com animal vivo', v_txt ILIKE '%ainda tem 1 animal%', v_txt);
  -- a4 sai no romaneio 1 e o lote zera
  UPDATE animais SET status = 'ABATIDO', lote_id = NULL, romaneio_id = v_rom, valor_venda = 5000, baixa_data = v_hoje - 5, baixa_tipo = 'ABATE' WHERE id = (SELECT id FROM animais WHERE brinco = 'ZZ15-A4' AND tenant_id = v_t);
  SELECT count(*) INTO v_n FROM romaneio_lotes_zerados(v_rom) WHERE lote_id = v_lote;
  PERFORM zz04_log('VIVO-10: o romaneio avisa que o lote zerou (oferece "Encerrar lote")', v_n = 1, v_n::text);
  v_j := lote_finalizar(v_lote);
  PERFORM zz04_log('REB-18: encerrar grava o retrato e muda o status',
     (SELECT status FROM lotes WHERE id = v_lote) = 'FINALIZADO' AND EXISTS (SELECT 1 FROM lotes_fechamento WHERE lote_id = v_lote) AND (v_j->>'fechado')::boolean, v_j::text);
  v_x := (resultado_lote(v_lote)->>'custo_total_com_perdas')::numeric;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    VALUES (v_t, v_f, (SELECT id FROM animais WHERE brinco = 'ZZ15-A1' AND tenant_id = v_t), v_lote, 'RECRIA', v_hoje, 1, 1, 999);
  PERFORM zz04_log('REB-18: custo lançado depois do encerramento não muda o retrato',
     (resultado_lote(v_lote)->>'custo_total_com_perdas')::numeric = v_x AND (resultado_lote(v_lote)->>'fechado')::boolean, v_x::text);
  v_txt := zz04_tenta(format($q$SELECT lote_finalizar('%s')$q$, v_lote));
  PERFORM zz04_log('REB-18: encerrar de novo é recusado', v_txt ILIKE '%já foi encerrado%', v_txt);

  -- ── CONF-01/02/03: fechamento do confinamento no servidor ──
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ15 Confinamento', 'ATIVO') RETURNING id INTO v_lote4;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    SELECT v_t, v_f, 'ZZ15-K' || g, v_lote4, 'ATIVO', 500, 400, 3000, ((v_hoje - 100)::timestamp AT TIME ZONE 'America/Sao_Paulo') FROM generate_series(1, 3) g;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, capacidade_animais, dof_alvo, data_inicio, lote_id, peso_entrada, status)
    VALUES (v_t, v_f, 'ZZ15 Curral', 10, 100, v_hoje - 100, v_lote4, 400, 'active') RETURNING id INTO v_conf;
  SELECT cabecas_entrada INTO v_n FROM confinamento WHERE id = v_conf;
  PERFORM zz04_log('CONF-03: o check-in grava as cabeças que entraram (3)', v_n = 3, v_n::text);
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    SELECT v_t, v_f, id, v_lote4, 'CONFINAMENTO', v_hoje - 10, 50, 1, 50 FROM animais WHERE lote_id = v_lote4;
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'::jsonb), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}'::jsonb) || '{"diariaOperacionalConfinamento":2}'::jsonb) WHERE id = '%s'$q$, v_cfg));
  v_j := previa_encerramento_confinamento(v_conf, v_t, v_hoje, 520);
  PERFORM zz04_log('CONF-01: prévia: GMD 1,200, dof 100, @ produzidas 15,68 (3 × 5,2267)',
     (v_j->>'gmd_realizado')::numeric = 1.2 AND (v_j->>'dof_real')::int = 100 AND (v_j->>'arrobas_produzidas')::numeric = 15.68, v_j::text);
  PERFORM zz04_log('CONF-02: custo = trato 150 + operacional 2 × 300 animal-dias = 750; aquisição 9.000 à parte',
     (v_j->>'custo_nutricao')::numeric = 150 AND (v_j->>'custo_operacional')::numeric = 600 AND (v_j->>'custo_total_ciclo')::numeric = 750
     AND (v_j->>'custo_aquisicao')::numeric = 9000 AND (v_j->>'animal_dias')::int = 300, v_j::text);
  PERFORM zz04_log('CONF-02: custo cabeça-dia = 750 ÷ 300 = 2,50', (v_j->>'custo_cabeca_dia')::numeric = 2.5, v_j::text);
  v_txt := zz04_tenta(format($q$SELECT previa_encerramento_confinamento('%s', '%s', current_date, 1500)$q$, v_conf, v_t));
  PERFORM zz04_log('CONF-01: GMD impossível (> 5) é recusado', v_txt ILIKE '%impossível%', v_txt);
  v_k := encerrar_ciclo_confinamento(v_conf, v_t, v_hoje, 520, 'PASTO', NULL, false);
  SELECT gmd_realizado, dof_real, arrobas_produzidas, custo_total_ciclo, cabecas_entrada, mortes, status INTO r FROM confinamento WHERE id = v_conf;
  PERFORM zz04_log('CONF-01: encerrar grava o que o servidor calculou',
     r.gmd_realizado = 1.2 AND r.dof_real = 100 AND r.arrobas_produzidas = 15.68 AND r.custo_total_ciclo = 750 AND r.cabecas_entrada = 3 AND r.mortes = 0 AND r.status = 'archived',
     row_to_json(r)::text);
  -- assinatura antiga: os números do navegador são ignorados
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ15 Confinamento 2', 'ATIVO') RETURNING id INTO v_lote5;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    SELECT v_t, v_f, 'ZZ15-L' || g, v_lote5, 'ATIVO', 500, 400, 3000, ((v_hoje - 100)::timestamp AT TIME ZONE 'America/Sao_Paulo') FROM generate_series(1, 2) g;
  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, capacidade_animais, dof_alvo, data_inicio, lote_id, peso_entrada, status)
    VALUES (v_t, v_f, 'ZZ15 Curral 2', 10, 100, v_hoje - 100, v_lote5, 400, 'active') RETURNING id INTO v_conf2;
  PERFORM encerrar_ciclo_confinamento(v_conf2, v_t, v_hoje, 520, 'PASTO', 99, 7, 9999, 123456, NULL, false);
  SELECT gmd_realizado, dof_real, arrobas_produzidas INTO r FROM confinamento WHERE id = v_conf2;
  PERFORM zz04_log('CONF-01: a assinatura antiga ignora GMD 99, 7 dias e 9.999 @ enviados',
     r.gmd_realizado = 1.2 AND r.dof_real = 100 AND r.arrobas_produzidas = 10.45, row_to_json(r)::text);
END
$c$;

-- ── Guardas: perfil sem financeiro:read ──
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"4e46f198-1c90-4356-81cd-9a13492ff61c","role":"authenticated"}', true);
SELECT zz04_perfil('{"bovinocultura_lotes":["read","write"],"bovinocultura_confinamento":["read","write"]}'::jsonb);
DO $g$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_lote uuid;
BEGIN
  SELECT id INTO v_lote FROM lotes WHERE tenant_id = v_t AND nome = 'ZZ15 Lote';
  PERFORM zz04_espera('guarda: resultado_lote recusa perfil sem financeiro:read',
     format($q$SELECT resultado_lote('%s')$q$, v_lote), false, 'não pode ver o resultado');
  PERFORM zz04_espera('guarda: resultado_lotes recusa perfil sem financeiro:read',
     $q$SELECT * FROM resultado_lotes(NULL)$q$, false, 'não pode ver o Financeiro');
  PERFORM zz04_espera('guarda: lote_finalizar recusa perfil sem financeiro:read',
     format($q$SELECT lote_finalizar('%s')$q$, v_lote), false, 'Acesso Negado');
  PERFORM zz04_espera('guarda: a função interna de cálculo não é do navegador',
     format($q$SELECT * FROM fn_resultado_lotes_calc('%s', ARRAY['%s']::uuid[])$q$, v_t, v_lote), false, 'permission denied');
  PERFORM zz04_log('guarda: lotes_fechamento não aparece sem financeiro:read',
     zz04_conta('SELECT count(*) FROM lotes_fechamento') = 0, '');
END
$g$;

SELECT zz04_fim();
