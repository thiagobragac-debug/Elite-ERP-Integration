-- PCT-04c: cancelar/excluir nota de saída devolve o estoque para perfil só de Vendas. Rodar depois do _pct04_preambulo.sql.
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_prod uuid; v_dep uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  SELECT d.id INTO v_dep FROM depositos d WHERE d.tenant_id = v_t AND d.deleted_at IS NULL ORDER BY d.created_at LIMIT 1;
  SELECT p.id INTO v_prod FROM produtos p WHERE p.tenant_id = v_t AND p.deleted_at IS NULL ORDER BY p.created_at LIMIT 1;
  PERFORM zz04_adm(format($q$INSERT INTO parceiros (id, tenant_id, nome, is_customer, status) VALUES ('00000000-0000-4000-8000-0000000000f1', %L, 'ZZ04 Cliente', true, 'ATIVO')$q$, v_t));
  PERFORM zz04_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
      VALUES (%L, %L, %L, %L, 'ENTRADA', 50, 10, now(), 'ZZ04 entrada')$q$, v_t, v_f, v_prod, v_dep));
  PERFORM set_config('zz04.prod', v_prod::text, false);
  PERFORM set_config('zz04.dep', v_dep::text, false);
END $prep$;

DO $caso$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_prod uuid := current_setting('zz04.prod')::uuid;
  v_dep uuid := current_setting('zz04.dep')::uuid;
  v_nota uuid; v_origem text; v_saldo0 numeric; v_saldo1 numeric;
  v_reg text := format($q$SELECT registrar_nota_saida(jsonb_build_object('tenant_id','%s','fazenda_id','%s','cliente_id','00000000-0000-4000-8000-0000000000f1','numero_nota','ZZ04-E%%s','serie','1','natureza_operacao','Venda','data_emissao',current_date,'valor_total',1000,'modelo_fiscal','55','status','authorized'),
        '[]'::jsonb, jsonb_build_array(jsonb_build_object('valor_total',1000,'data_vencimento',current_date + 30,'descricao','Parcela 1','metodo_recebimento','Boleto')))$q$, v_t, v_f);
BEGIN
  PERFORM zz04_perfil('{"comercial":["read","write","delete"]}');
  FOR i IN 1..1 LOOP
    PERFORM zz04_espera('EST-NF perfil só de Vendas: registra nota ' || i, format(v_reg, i), true);
    SELECT id INTO v_nota FROM notas_saida WHERE tenant_id = v_t AND numero_nota = 'ZZ04-E' || i LIMIT 1;
    v_origem := 'Nota Fiscal Saída ZZ04-E' || i || ' #' || left(v_nota::text, 8);
    PERFORM zz04_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
        VALUES (%L, %L, %L, %L, 'SAIDA', 5, 10, now(), %L)$q$, v_t, v_f, v_prod, v_dep, v_origem));
    SELECT quantidade INTO v_saldo0 FROM saldos_estoque WHERE produto_id = v_prod AND deposito_id = v_dep;

    PERFORM zz04_espera('EST-NF perfil só de Vendas (sem Estoque): cancela a nota com baixa de estoque',
      format($q$SELECT cancelar_nota_saida('%s', 'cancelamento de teste ZZ04')$q$, v_nota), true);
    SELECT quantidade INTO v_saldo1 FROM saldos_estoque WHERE produto_id = v_prod AND deposito_id = v_dep;
    PERFORM zz04_log('EST-NF ' || i || ': o saldo do depósito voltou (+5)', v_saldo1 = v_saldo0 + 5, 'antes ' || v_saldo0 || ' depois ' || v_saldo1);
    PERFORM zz04_espera_adm('EST-NF ' || i || ': existe o contra-lançamento de entrada',
      format($q$SELECT count(*) FROM movimentacoes_estoque WHERE tenant_id = '%s' AND tipo = 'ENTRADA' AND observacao LIKE 'estorno_de:%%' AND origem_destino LIKE 'Estorno%%' AND produto_id = '%s'$q$, v_t, v_prod), i);
  END LOOP;

  -- Vendas só leitura segue sem estornar
  PERFORM zz04_perfil('{"comercial":["read","write"]}');
  PERFORM zz04_espera('EST-NF Vendas sem exclusão: não estorna movimento da nota direto',
    format($q$SELECT estornar_movimentacoes_por_origem('%s', 'Nota Fiscal Saída ZZ04-X', 'SAIDA')$q$, v_t), true);
  -- movimento que não é de nota de saída: continua exigindo Estoque
  PERFORM zz04_adm(format($q$INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino)
      VALUES (%L, %L, %L, %L, 'SAIDA', 1, 10, now(), 'ZZ04 consumo avulso')$q$, v_t, v_f, v_prod, v_dep));
  PERFORM zz04_perfil('{"comercial":["read","write","delete"]}');
  PERFORM zz04_espera('EST-NF Vendas com exclusão NÃO estorna saída que não é de nota',
    format($q$SELECT estornar_movimentacoes_por_origem('%s', 'ZZ04 consumo avulso', 'SAIDA')$q$, v_t), false, 'permissão para estornar');
  PERFORM zz04_perfil('{"logistica":["read","write","delete"]}');
  PERFORM zz04_espera('EST-NF perfil de Estoque segue estornando movimento avulso',
    format($q$SELECT estornar_movimentacoes_por_origem('%s', 'ZZ04 consumo avulso', 'SAIDA')$q$, v_t), true);

  PERFORM zz04_fim();
END $caso$;
