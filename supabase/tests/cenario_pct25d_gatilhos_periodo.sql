-- PCT-25d: efeito do período contábil fechado sobre a chegada com acerto de valor (a nota de entrada é reajustada).
-- Tenant Elite Agro, dados ZZ25D2. Bloco único que SEMPRE termina em RAISE EXCEPTION (relatório) = nada fica gravado.
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_forn uuid; v_id uuid; v_r jsonb; v_an jsonb; v_txt text; v_x numeric; v_st text; v_res text := '';
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO parceiros (tenant_id, nome, tipo_pessoa, produtor_rural, is_supplier, cnpj_cpf) VALUES (T,'ZZ25D2 Vendedor','PF',false,true,'52998224725') RETURNING id INTO v_forn;
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ25D2-'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA')) INTO v_an FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  PERFORM rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ25D2','valor_total',36000,'peso_total_kg',3000,'forma_negociacao','KG','preco_negociado',12,'preco_arroba',360,'base_peso','DESTINO'),
    v_an, jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'numero_nota','ZZ25D2','data_emissao',v_hoje,'valor_liquido',36000,'valor_total',36000),
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ25D2 p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));

  -- fecha o mês corrente do tenant (periodo fechado)
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (T, extract(year FROM v_hoje)::int, extract(month FROM v_hoje)::int, 'FECHADO')
    ON CONFLICT DO NOTHING;
  UPDATE periodos_contabeis SET status='FECHADO' WHERE tenant_id=T AND fazenda_id IS NULL AND ano=extract(year FROM v_hoje)::int AND mes=extract(month FROM v_hoje)::int;
  BEGIN
    PERFORM rpc_concluir_compra_animais(T, v_id, v_hoje, 2700, NULL, NULL);
    v_res := v_res || E'\nFALHA  1) chegada com acerto em mês fechado foi aceita';
  EXCEPTION WHEN OTHERS THEN
    v_txt := SQLERRM;
    v_res := v_res || E'\n' || CASE WHEN v_txt LIKE 'PERIOD_CLOSED%' THEN 'OK     ' ELSE 'FALHA  ' END || '1) mês fechado recusa a chegada com acerto  -> ' || v_txt;
  END;
  -- a recusa desfaz tudo: compra segue pendente e valor intacto
  SELECT status, valor_total INTO v_st, v_x FROM lotes_compra WHERE id = v_id;
  v_res := v_res || E'\n' || CASE WHEN v_st='PENDENTE' AND v_x=36000 THEN 'OK     ' ELSE 'FALHA  ' END || '2) compra segue Pendente e em 36.000 após a recusa  -> ' || v_st || '/' || v_x;
  RAISE EXCEPTION E'\n===== PCT-25d periodo: relatorio =====%\n', v_res;
END $t$;
