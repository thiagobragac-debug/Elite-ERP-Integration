-- Cenário PCT-33o: conferência das parcelas no servidor (CPA-04) e proteção de lotes_compra (CPA-05). Depois da migration 20270407180000 + preâmbulo.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_id uuid := gen_random_uuid(); v_id2 uuid := gen_random_uuid(); r jsonb; m text; n int; v_lote jsonb; v_an jsonb; v_ct jsonb;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  v_lote := jsonb_build_object('id', v_id, 'fazenda_id', v_f, 'fazenda_destino_id', v_f, 'quantidade_cabecas', 2, 'valor_total', 10000, 'valor_desconto', 500,
    'valor_frete', 300, 'frete_por_conta', 'FOB', 'comissao_corretor', 200, 'data_compra', v_hoje, 'forma_pagamento', 'avista', 'integracao_financeira', 'new');
  v_an := jsonb_build_array(
    jsonb_build_object('brinco','ZZ33O-1','sexo','M','peso_inicial',400,'peso_atual',400,'valor_compra',5000,'origem','COMPRA','status','QUARENTENA','categoria','Boi','fazenda_id',v_f),
    jsonb_build_object('brinco','ZZ33O-2','sexo','M','peso_inicial',400,'peso_atual',400,'valor_compra',5000,'origem','COMPRA','status','QUARENTENA','categoria','Boi','fazenda_id',v_f));
  -- devido = 9500 + 300 + 200 = 10000; contas certas somam 10000
  v_ct := jsonb_build_array(
    jsonb_build_object('fazenda_id',v_f,'descricao','ZZ33O vendedor','valor_total',9500,'data_vencimento',v_hoje,'parcela_num',1,'parcela_total',1),
    jsonb_build_object('fazenda_id',v_f,'descricao','ZZ33O frete','valor_total',300,'data_vencimento',v_hoje),
    jsonb_build_object('fazenda_id',v_f,'descricao','ZZ33O comissao','valor_total',200,'data_vencimento',v_hoje));
  -- uma parcela a menos: recusa e nada gravado
  m := zz04_tenta(format('SELECT rpc_registrar_compra_animais(%L, %L::jsonb, %L::jsonb, NULL, %L::jsonb)', v_t, v_lote::text, v_an::text, (v_ct - 2)::text));
  PERFORM zz04_log('parcela a menos: recusado com mensagem clara', m ILIKE '%não fecham com o valor da compra%', left(m, 120));
  SELECT count(*) INTO n FROM lotes_compra WHERE id = v_id;
  PERFORM zz04_log('e nada fica gravado', n = 0, n::text);
  -- custo por animal que não fecha
  m := zz04_tenta(format('SELECT rpc_registrar_compra_animais(%L, %L::jsonb, %L::jsonb, NULL, %L::jsonb)', v_t, v_lote::text,
        jsonb_set(v_an, '{0,valor_compra}', '4000')::text, v_ct::text));
  PERFORM zz04_log('custo por animal que não soma: recusado', m ILIKE '%custo por animal%', left(m, 120));
  -- fluxo normal passa
  r := rpc_registrar_compra_animais(v_t, v_lote, v_an, NULL, v_ct);
  SELECT count(*) INTO n FROM contas_pagar WHERE compra_id = v_id;
  PERFORM zz04_log('fluxo normal grava compra e 3 contas', n = 3 AND r->>'lote_id' = v_id::text, n::text);

  -- CPA-05: UPDATE direto
  SET LOCAL ROLE authenticated;
  m := zz04_tenta(format('UPDATE lotes_compra SET status = ''CONCLUIDO'' WHERE id = %L', v_id));
  PERFORM zz04_log('status direto para CONCLUIDO recusado', m ILIKE '%status da compra só muda%', left(m, 100));
  m := zz04_tenta(format('UPDATE lotes_compra SET valor_total = 1 WHERE id = %L', v_id));
  PERFORM zz04_log('valor direto com animais/contas recusado', m ILIKE '%já tem animais ou contas%', left(m, 100));
  m := zz04_tenta(format('UPDATE lotes_compra SET status = ''EM_TRANSITO'' WHERE id = %L', v_id));
  PERFORM zz04_log('PENDENTE para EM_TRANSITO segue permitido', m = 'OK', left(m, 100));
  m := zz04_tenta(format('UPDATE lotes_compra SET observacoes = ''ok'' WHERE id = %L', v_id));
  PERFORM zz04_log('observação segue permitida', m = 'OK', left(m, 100));
  RESET ROLE;
  -- RPC de cancelamento continua livre
  PERFORM rpc_cancelar_compra_animais(v_t, v_id);
  PERFORM zz04_log('cancelar pela RPC continua funcionando', (SELECT status FROM lotes_compra WHERE id = v_id) = 'CANCELADO', (SELECT status FROM lotes_compra WHERE id = v_id));
  PERFORM zz04_log('auditoria registra a compra', EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'tr_audit_elite' AND tgrelid = 'public.lotes_compra'::regclass), '');
END $c$;
SELECT public.zz04_fim();
