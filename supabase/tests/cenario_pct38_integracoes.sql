-- Cenário PCT-38 · integrações entre módulos (INT-15, 18, 20, 21, 22, 24, 28).
-- Rodar DEPOIS do _pct04_preambulo.sql (abre o BEGIN); termina em exceção (rollback). Dados ZZ38 nascem e morrem aqui.
-- Ensaio com as migrations ainda não aplicadas:
--   cat supabase/migrations/20270401*_pct38_*.sql (sem BEGIN/COMMIT) supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_pct38_integracoes.sql > t.sql
--   npx supabase db query --linked -f t.sql        (ver scripts/ensaio-pct38.sh)
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_d uuid := 'd3ffdec3-784b-4fcc-b61a-ec2e8a7358fa';
  v_parc uuid := '11111111-0000-4000-8000-0000000004f1';
  v_conta uuid := '11111111-0000-4000-8000-0000000004f2';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_l uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid; v_a4 uuid; v_prod uuid;
  v_j jsonb; v_j2 jsonb; v_n int; v_n2 int; v_x numeric; v_y numeric; v_txt text; v_ok boolean; r record;
  v_rom uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  -- ── INT-18: fn_hoje() = data de Brasília ───────────────────────────────────────────────
  PERFORM zz04_log('INT-18 fn_hoje = data de Brasília', fn_hoje() = (now() AT TIME ZONE 'America/Sao_Paulo')::date, fn_hoje()::text);
  PERFORM zz04_log('INT-18 funções do produtor sem CURRENT_DATE',
    (SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
      WHERE n.nspname = 'public' AND p.proname IN ('conclude_romaneio','registrar_nota_saida','fn_os_item_baixa_estoque','get_dashboard_custeio',
        'get_dashboard_resumo','criar_pedido_venda','trg_historico_mov_data_valida','verificar_credito_cliente')
        AND pg_get_functiondef(p.oid) ~* '\mcurrent_date\M') = 0, NULL);

  -- ── INT-21: uma definição de rebanho ───────────────────────────────────────────────────
  PERFORM zz04_log('INT-21 fn_no_rebanho', fn_no_rebanho('ATIVO') AND fn_no_rebanho('quarentena') AND fn_no_rebanho('EM_EMBARQUE')
                   AND fn_no_rebanho('EM_TRANSITO') AND NOT fn_no_rebanho('VENDIDO') AND NOT fn_no_rebanho('MORTO') AND NOT fn_no_rebanho(NULL), NULL);
  PERFORM zz04_log('INT-21 fn_no_pasto', fn_no_pasto('ATIVO') AND fn_no_pasto('QUARENTENA') AND NOT fn_no_pasto('EM_EMBARQUE'), NULL);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ38 Lote', 'ATIVO') RETURNING id INTO v_l;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ38-1', v_l, 'ATIVO', 400, v_hoje - 20) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ38-2', v_l, 'QUARENTENA', 400, v_hoje - 20) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ38-3', v_l, 'EM_EMBARQUE', 400, v_hoje - 20) RETURNING id INTO v_a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada, baixa_data) VALUES (v_t, v_f, 'ZZ38-4', NULL, 'VENDIDO', 400, v_hoje - 20, v_hoje - 1) RETURNING id INTO v_a4;

  v_x := (get_animal_stats(v_t, v_f)->>'total_live')::numeric;
  v_y := (get_dashboard_resumo(v_t, v_f)->>'cabecas')::numeric;
  PERFORM zz04_log('INT-21 resumo.cabecas = stats.total_live (inclui embarque)', v_x = v_y, v_x || ' x ' || v_y);
  v_n := (SELECT cabecas FROM financeiro_custo_por_lote(v_f) WHERE lote_id = v_l);
  PERFORM zz04_log('INT-21 custo por lote conta ATIVO+QUARENTENA+EM_EMBARQUE = 3', v_n = 3, coalesce(v_n::text, 'sem linha'));

  -- ── INT-24: fechar mês grava o saldo da data-limite ─────────────────────────────────────
  -- ZZ38-5 estava no rebanho em outubro; ZZ38-6 so chegou em 20/11 (nao entra no fechamento de outubro)
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ38-5', v_l, 'ATIVO', 400, DATE '2026-09-01');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, data_entrada) VALUES (v_t, v_f, 'ZZ38-6', v_l, 'ATIVO', 400, DATE '2026-11-20');
  v_n2 := (get_animal_stats(v_t, v_f)->>'total_live')::int;
  BEGIN
    v_txt := NULL;
    PERFORM rebanho_fechar_periodo(v_f, 2026, 10);
    SELECT (resumo->>'cabecas_ativas')::numeric, (resumo->'evolucao'->'totais'->>'saldo_final')::numeric INTO v_x, v_y
      FROM periodos_rebanho WHERE tenant_id = v_t AND fazenda_id = v_f AND ano = 2026 AND mes = 10;
    PERFORM zz04_log('INT-24 cabecas_ativas = saldo final do mês (30/10), não a contagem de hoje', v_x = v_y AND v_x >= 1 AND v_x < v_n2, 'gravou ' || v_x || ', saldo ' || v_y || ', hoje ' || v_n2);
  EXCEPTION WHEN OTHERS THEN
    PERFORM zz04_log('INT-24 fechar mês de 10/2026 (informativo: a evolução do tenant pode não fechar)', false, SQLERRM);
  END;

  -- ── INT-20: idempotência ────────────────────────────────────────────────────────────────
  v_j := registrar_adiantamento_idem('zz38-adi-1', v_parc, 'CLIENTE', 100, v_hoje, v_conta, 'ZZ38', NULL, v_f);
  v_j2 := registrar_adiantamento_idem('zz38-adi-1', v_parc, 'CLIENTE', 100, v_hoje, v_conta, 'ZZ38', NULL, v_f);
  SELECT count(*) INTO v_n FROM adiantamentos WHERE tenant_id = v_t AND descricao = 'ZZ38';
  PERFORM zz04_log('INT-20 adiantamento reenviado vale uma vez', v_n = 1 AND (v_j2->>'duplicado')::boolean AND NOT (v_j->>'duplicado')::boolean
                   AND v_j->>'id' = v_j2->>'id', v_n::text || ' ' || v_j2::text);
  v_j := registrar_adiantamento_idem('zz38-adi-2', v_parc, 'CLIENTE', 50, v_hoje, v_conta, 'ZZ38', NULL, v_f);
  SELECT count(*) INTO v_n FROM adiantamentos WHERE tenant_id = v_t AND descricao = 'ZZ38';
  PERFORM zz04_log('INT-20 chave nova lança de novo', v_n = 2, v_n::text);
  PERFORM zz04_espera('INT-20 chave vazia recusada', $q$SELECT registrar_adiantamento_idem('', '11111111-0000-4000-8000-0000000004f1', 'CLIENTE', 10, current_date, '11111111-0000-4000-8000-0000000004f2')$q$, false, 'Chave');

  v_j := financeiro_criar_parcelado_idem('zz38-par-1', 'PAGAR', jsonb_build_object('descricao', 'ZZ38 parcelado', 'valor_total', 300, 'data_vencimento', v_hoje + 30, 'fazenda_id', v_f, 'parceiro_id', v_parc), 3, 'DIVIDIR');
  v_j2 := financeiro_criar_parcelado_idem('zz38-par-1', 'PAGAR', jsonb_build_object('descricao', 'ZZ38 parcelado', 'valor_total', 300, 'data_vencimento', v_hoje + 30, 'fazenda_id', v_f, 'parceiro_id', v_parc), 3, 'DIVIDIR');
  SELECT count(*) INTO v_n FROM contas_pagar WHERE tenant_id = v_t AND descricao LIKE 'ZZ38 parcelado%';
  PERFORM zz04_log('INT-20 parcelado reenviado gera 3 títulos, não 6', v_n = 3 AND (v_j2->>'duplicado')::boolean, v_n::text);

  BEGIN
    INSERT INTO lotes_compra (tenant_id, fornecedor_id, nota_fiscal, data_compra, quantidade_cabecas) VALUES (v_t, v_parc, 'ZZ38-NF', v_hoje, 1);
    INSERT INTO lotes_compra (tenant_id, fornecedor_id, nota_fiscal, data_compra, quantidade_cabecas) VALUES (v_t, v_parc, 'ZZ38-NF', v_hoje, 1);
    PERFORM zz04_log('INT-20 NF repetida do mesmo fornecedor recusada pelo índice único', false, 'inseriu as duas');
  EXCEPTION WHEN unique_violation THEN
    PERFORM zz04_log('INT-20 NF repetida do mesmo fornecedor recusada pelo índice único', true, NULL);
  END;

  -- ── INT-22: venda de gado concluída sem pedido entra no faturamento ─────────────────────
  v_x := (get_sales_performance(v_t, v_f)->>'faturamento_total')::numeric;
  INSERT INTO romaneios (tenant_id, fazenda_id, codigo, comprador, destino, animais_qtd, valor_estimado, valor_liquido, status, tipo_destino)
    VALUES (v_t, v_f, 'ZZ38-R1', 'ZZ38', 'ZZ38', 2, 1000, 900, 'Concluído', 'ABATE') RETURNING id INTO v_rom;
  v_y := (get_sales_performance(v_t, v_f)->>'faturamento_total')::numeric;
  PERFORM zz04_log('INT-22 romaneio concluído sem pedido soma o líquido (900)', v_y - v_x = 900, (v_y - v_x)::text);
  INSERT INTO pedidos_venda (numero_pedido, quantidade, unidade, valor_total, data_pedido, status, romaneio_id, tenant_id, fazenda_id)
    VALUES ('ZZ38-P1', 2, 'cab', 900, v_hoje, 'delivered', v_rom, v_t, v_f);
  v_x := (get_sales_performance(v_t, v_f)->>'faturamento_total')::numeric;
  PERFORM zz04_log('INT-22 com pedido ligado não conta em dobro', v_x - (v_y - 900) = 900, (v_x - (v_y - 900))::text);

  -- ── INT-28: projeção cai na cotação do mercado e informa a fonte ────────────────────────
  SELECT count(*) INTO v_n FROM financeiro_projecao_vendas(v_f);
  PERFORM zz04_log('INT-28 função devolve preco_fonte', (SELECT count(*) FROM pg_attribute WHERE attrelid = 'public.financeiro_projecao_vendas(uuid)'::regprocedure::oid IS NULL) = 0
                   AND pg_get_function_result('public.financeiro_projecao_vendas(uuid)'::regprocedure) LIKE '%preco_fonte text%', v_n::text || ' linhas');
  UPDATE lotes SET finalidade = 'Engorda', gmd_alvo = 0.9 WHERE id = v_l;
  UPDATE fazendas SET valor_arroba_venda = NULL WHERE id = v_f;
  SELECT preco_fonte, preco_arroba INTO r FROM financeiro_projecao_vendas(v_f) WHERE lote_id = v_l;
  PERFORM zz04_log('INT-28 sem preço na fazenda usa a cotação CEPEA', r.preco_fonte = 'mercado' AND r.preco_arroba = (SELECT value FROM market_quotes WHERE indicator = 'boi_gordo_cepea' ORDER BY date DESC LIMIT 1), coalesce(r.preco_fonte, 'null') || ' ' || coalesce(r.preco_arroba::text, 'null'));
  UPDATE fazendas SET valor_arroba_venda = 300 WHERE id = v_f;
  SELECT preco_fonte, preco_arroba INTO r FROM financeiro_projecao_vendas(v_f) WHERE lote_id = v_l;
  PERFORM zz04_log('INT-28 com preço na fazenda, ela vence', r.preco_fonte = 'fazenda' AND r.preco_arroba = 300, coalesce(r.preco_fonte, 'null'));

  -- ── INT-15: apropriação a animal OU lote, do mesmo tenant ──────────────────────────────
  SELECT id INTO v_prod FROM produtos WHERE tenant_id = v_t AND coalesce(is_storable, true) LIMIT 1;
  v_j := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'produto_id', v_prod, 'deposito_id', v_d, 'quantidade', 1, 'tipo', 'SAIDA',
            'origem_destino', 'ZZ38', 'animal_id', v_a1, 'lote_pecuario_id', v_l, 'fazenda_id', v_f));
  PERFORM zz04_log('INT-15 animal e lote juntos recusados', coalesce((v_j->>'success')::boolean, false) IS NOT TRUE, v_j::text);
  v_j := registrar_movimentacao_estoque(jsonb_build_object('tenant_id', v_t, 'produto_id', v_prod, 'deposito_id', v_d, 'quantidade', 1, 'tipo', 'SAIDA',
            'origem_destino', 'ZZ38', 'lote_pecuario_id', gen_random_uuid(), 'fazenda_id', v_f));
  PERFORM zz04_log('INT-15 lote de outro tenant/inexistente recusado', coalesce((v_j->>'success')::boolean, false) IS NOT TRUE, v_j::text);
END $c$;

SELECT public.zz04_fim();
