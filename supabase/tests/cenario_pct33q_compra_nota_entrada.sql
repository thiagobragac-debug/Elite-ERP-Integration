-- Cenário PCT-33q: CPA-08. Depois da migration 20270419200000 + _pct04_preambulo.sql.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_forn uuid; v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_id uuid := gen_random_uuid(); v_id2 uuid := gen_random_uuid(); v_nid uuid; v_nid2 uuid; r jsonb; m text; n int; x numeric; v_an jsonb; v_lote jsonb; v_ct jsonb;
  v_chave text; v_base text := '3526121234567800019955001000000123100000012';
  v_soma int := 0; v_peso int := 2; i int; v_dv int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  SELECT id INTO v_forn FROM parceiros WHERE tenant_id = v_t LIMIT 1;
  -- chave válida montada com o DV correto
  FOR i IN REVERSE 43..1 LOOP v_soma := v_soma + substr(v_base || '0', i, 1)::int * v_peso; v_peso := CASE WHEN v_peso = 9 THEN 2 ELSE v_peso + 1 END; END LOOP;
  v_dv := 11 - (v_soma % 11); IF v_dv >= 10 THEN v_dv := 0; END IF;
  v_chave := v_base || v_dv::text;
  PERFORM zz04_log('fn_chave_nfe_valida: chave certa passa, errada não', fn_chave_nfe_valida(v_chave) AND NOT fn_chave_nfe_valida(substr(v_chave,1,43) || ((v_dv+1)%10)::text) AND NOT fn_chave_nfe_valida('123'), v_chave);
  v_lote := jsonb_build_object('id', v_id, 'fazenda_id', v_f, 'fazenda_destino_id', v_f, 'fornecedor_id', v_forn, 'quantidade_cabecas', 2, 'valor_total', 10000, 'valor_desconto', 1000,
    'data_compra', v_hoje, 'nota_fiscal', 'ZZ33Q1', 'forma_pagamento', 'avista', 'integracao_financeira', 'new', 'categoria_predominante', 'Boi');
  v_an := jsonb_build_array(
    jsonb_build_object('brinco','ZZ33Q-1','sexo','M','peso_inicial',400,'peso_atual',400,'valor_compra',4500,'origem','COMPRA','status','QUARENTENA','categoria','Boi','fazenda_id',v_f),
    jsonb_build_object('brinco','ZZ33Q-2','sexo','M','peso_inicial',400,'peso_atual',400,'valor_compra',4500,'origem','COMPRA','status','QUARENTENA','categoria','Boi','fazenda_id',v_f));
  v_ct := jsonb_build_array(jsonb_build_object('fazenda_id',v_f,'fornecedor_id',v_forn,'descricao','ZZ33Q','valor_total',9000,'data_vencimento',v_hoje,'parcela_num',1,'parcela_total',1));
  -- chave inválida recusada
  m := zz04_tenta(format('SELECT rpc_registrar_compra_animais(%L, %L::jsonb, %L::jsonb, %L::jsonb, %L::jsonb)', v_t, v_lote::text, v_an::text,
        jsonb_build_object('fazenda_id',v_f,'fornecedor_id',v_forn,'numero_nota','ZZ33Q1','data_emissao',v_hoje,'valor_total',10000,'tipo_documento','NFE','chave_acesso','12345678901234567890123456789012345678901234')::text, v_ct::text));
  PERFORM zz04_log('chave de acesso inválida recusada', m ILIKE '%chave de acesso%', left(m,100));
  -- compra com nota
  r := rpc_registrar_compra_animais(v_t, v_lote, v_an,
        jsonb_build_object('fazenda_id',v_f,'fornecedor_id',v_forn,'numero_nota','ZZ33Q1','serie','1','data_emissao',v_hoje,'valor_total',10000,'valor_liquido',10000,'tipo_documento','NFE','chave_acesso',v_chave), v_ct);
  v_nid := (r->>'nota_entrada_id')::uuid;
  SELECT valor_liquido INTO x FROM notas_entrada WHERE id = v_nid;
  PERFORM zz04_log('desconto de R$ 1.000: líquido da nota = bruto − 1.000', x = 9000, x::text);
  SELECT count(*) INTO n FROM notas_entrada WHERE id = v_nid AND tipo_documento = 'NFE' AND serie = '1' AND chave_xml = v_chave AND desconto = 1000 AND modelo_fiscal = '55';
  PERFORM zz04_log('tipo, série, chave e desconto gravados', n = 1, n::text);
  SELECT count(*) INTO n FROM notas_entrada_itens WHERE nota_id = v_nid AND quantidade = 2 AND valor_total = 9000 AND descricao LIKE 'Bovinos - 2 cab.%';
  PERFORM zz04_log('item único "Bovinos - 2 cab." com o líquido', n = 1, n::text);
  -- compra vinculando uma nota já lançada em outro módulo (nota avulsa do mesmo fornecedor)
  INSERT INTO notas_entrada (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada, valor_total, valor_liquido)
    VALUES (v_t, v_f, v_forn, 'ZZ33Q-AVULSA', v_hoje, v_hoje, 9000, 9000) RETURNING id INTO v_nid2;
  m := zz04_tenta(format('SELECT rpc_registrar_compra_animais(%L, %L::jsonb, %L::jsonb, %L::jsonb, ''[]''::jsonb)', v_t,
        (v_lote || jsonb_build_object('id', v_id2, 'nota_fiscal', 'ZZ33Q2', 'integracao_financeira', 'existing'))::text,
        jsonb_set(jsonb_set(v_an, '{0,brinco}', '"ZZ33Q-3"'), '{1,brinco}', '"ZZ33Q-4"')::text,
        jsonb_build_object('nota_existente_id', gen_random_uuid())::text));
  PERFORM zz04_log('nota existente inexistente recusada', m ILIKE '%não existe ou não é deste fornecedor%', left(m,100));
  r := rpc_registrar_compra_animais(v_t, v_lote || jsonb_build_object('id', v_id2, 'nota_fiscal', 'ZZ33Q2', 'integracao_financeira', 'existing'),
        jsonb_set(jsonb_set(v_an, '{0,brinco}', '"ZZ33Q-3"'), '{1,brinco}', '"ZZ33Q-4"'), jsonb_build_object('nota_existente_id', v_nid2), '[]'::jsonb);
  SELECT count(*) INTO n FROM lotes_compra WHERE id = v_id2 AND nota_entrada_id = v_nid2 AND NOT nota_entrada_propria;
  PERFORM zz04_log('NF já lançada vincula a nota escolhida (não própria)', n = 1, n::text);
  PERFORM rpc_cancelar_compra_animais(v_t, v_id2);
  SELECT count(*) INTO n FROM notas_entrada WHERE id = v_nid2;
  PERFORM zz04_log('cancelar a compra que só vinculou não apaga a nota', n = 1, n::text);
  PERFORM rpc_cancelar_compra_animais(v_t, v_id);
  SELECT count(*) INTO n FROM notas_entrada WHERE id = v_nid;
  PERFORM zz04_log('cancelar a compra dona remove a nota e os itens', n = 0 AND NOT EXISTS (SELECT 1 FROM notas_entrada_itens WHERE nota_id = v_nid), n::text);
END $c$;
SELECT public.zz04_fim();
