-- PCT-25d: o acerto pela chegada reajusta a nota de entrada (notas_entrada) da compra de gado.
-- Rodar DEPOIS da migration 20270325100000 (ou concatenada antes dela, para ensaiar sem aplicar):
--   cat supabase/migrations/20270325100000_pct25d_*.sql supabase/tests/cenario_pct25d_acerto_reajusta_nota.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Tenant Elite Agro, dados ZZ25D. É UM ÚNICO bloco DO que SEMPRE termina em RAISE EXCEPTION (relatório das verificações):
-- o erro final desfaz tudo, então nada fica gravado. Sem BEGIN/ROLLBACK a gravar: não remova o RAISE do fim.
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_forn uuid; v_id uuid; v_r jsonb; v_x numeric; v_y numeric; v_txt text; v_animais jsonb; v_nota uuid;
  v_res text := ''; v_falhas int := 0; v_total int := 0;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', '4e46f198-1c90-4356-81cd-9a13492ff61c', 'role', 'authenticated')::text, true);
  INSERT INTO parceiros (tenant_id, nome, tipo_pessoa, produtor_rural, is_supplier, cnpj_cpf)
    VALUES (T, 'ZZ25D Vendedor', 'PF', false, true, '52998224725') RETURNING id INTO v_forn;

  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ25D-A'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;

  -- A) por kg, base DESTINO, com nota: chegada com 2.700 kg (era 3.000 kg x R$ 12 = 36.000) -> 32.400
  v_id := gen_random_uuid();
  v_r := rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ25D-A',
      'valor_total',36000,'peso_total_kg',3000,'forma_negociacao','KG','preco_negociado',12,'preco_arroba',360,'base_peso','DESTINO'),
    v_animais,
    jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'numero_nota','ZZ25D-A','data_emissao',v_hoje,'valor_liquido',36000,'valor_total',36000),
    jsonb_build_array(
      jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ25D A p1','valor_total',18000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',2),
      jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ25D A p2','valor_total',18000,'data_vencimento',v_hoje+60,'parcela_num',2,'parcela_total',2)));
  v_nota := (v_r->>'nota_entrada_id')::uuid;
  SELECT valor_total INTO v_x FROM notas_entrada WHERE id = v_nota;
  v_total := v_total + 1; v_falhas := v_falhas + (v_x IS DISTINCT FROM 36000)::int;
  v_res := v_res || E'\n' || CASE WHEN v_x = 36000 THEN 'OK     ' ELSE 'FALHA  ' END || 'A0 registro: nota nasce com 36.000  -> ' || coalesce(v_x::text,'null');

  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2700, NULL, NULL);
  SELECT n.valor_total, n.valor_liquido INTO v_x, v_y FROM notas_entrada n WHERE n.id = v_nota;
  v_total := v_total + 1; v_falhas := v_falhas + (NOT ((v_r->>'valor_final')::numeric = 32400 AND v_x = 32400 AND v_y = 32400))::int;
  v_res := v_res || E'\n' || CASE WHEN (v_r->>'valor_final')::numeric = 32400 AND v_x = 32400 AND v_y = 32400 THEN 'OK     ' ELSE 'FALHA  ' END
        || 'A1 acerto 36.000 -> 32.400: nota (bruto e líquido) acompanha  -> ' || v_r::text || ' nota ' || coalesce(v_x::text,'null') || '/' || coalesce(v_y::text,'null');
  SELECT valor_total INTO v_x FROM lotes_compra WHERE id = v_id;
  SELECT sum(valor_total) INTO v_y FROM contas_pagar WHERE compra_id = v_id AND fornecedor_id = v_forn;
  v_total := v_total + 1; v_falhas := v_falhas + (NOT (v_x = 32400 AND v_y = 32400))::int;
  v_res := v_res || E'\n' || CASE WHEN v_x = 32400 AND v_y = 32400 THEN 'OK     ' ELSE 'FALHA  ' END || 'A2 lote e parcelas do vendedor continuam batendo com a nota (32.400)  -> ' || v_x::text || ' / ' || v_y::text;
  SELECT observacoes INTO v_txt FROM notas_entrada WHERE id = v_nota;
  v_total := v_total + 1; v_falhas := v_falhas + (NOT (v_txt LIKE '%Valor acertado na chegada%36000.00%32400.00%'))::int;
  v_res := v_res || E'\n' || CASE WHEN v_txt LIKE '%Valor acertado na chegada%36000.00%32400.00%' THEN 'OK     ' ELSE 'FALHA  ' END || 'A3 observação registra de/para  -> ' || replace(coalesce(v_txt,'null'), E'\n', ' | ');

  -- B) negociação por cabeça (base ORIGEM) com peso de chegada: valor não muda, nota intacta
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ25D-B'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  v_r := rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ25D-B','valor_total',36000,'peso_total_kg',3000),
    v_animais,
    jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'numero_nota','ZZ25D-B','data_emissao',v_hoje,'valor_liquido',36000,'valor_total',36000),
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ25D B p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));
  v_nota := (v_r->>'nota_entrada_id')::uuid;
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, 2700, NULL, NULL);
  SELECT valor_total, observacoes INTO v_x, v_txt FROM notas_entrada WHERE id = v_nota;
  v_total := v_total + 1; v_falhas := v_falhas + (NOT (v_x = 36000 AND coalesce(v_txt,'') NOT LIKE '%acertado%' AND NOT (v_r->>'valor_recalculado')::boolean))::int;
  v_res := v_res || E'\n' || CASE WHEN v_x = 36000 AND coalesce(v_txt,'') NOT LIKE '%acertado%' AND NOT (v_r->>'valor_recalculado')::boolean THEN 'OK     ' ELSE 'FALHA  ' END || 'B1 sem acerto de valor: nota fica em 36.000, sem observação  -> ' || v_x::text;

  -- C) valor final informado à mão (p_valor_final): a nota também acompanha
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ25D-C'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  v_r := rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ25D-C','valor_total',36000,'peso_total_kg',3000),
    v_animais,
    jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'numero_nota','ZZ25D-C','data_emissao',v_hoje,'valor_liquido',36000,'valor_total',36000),
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ25D C p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));
  v_nota := (v_r->>'nota_entrada_id')::uuid;
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, NULL, NULL, NULL, 37500);
  SELECT valor_total INTO v_x FROM notas_entrada WHERE id = v_nota;
  v_total := v_total + 1; v_falhas := v_falhas + (v_x IS DISTINCT FROM 37500)::int;
  v_res := v_res || E'\n' || CASE WHEN v_x = 37500 THEN 'OK     ' ELSE 'FALHA  ' END || 'C1 valor final manual 37.500 sobe a nota (aumento também)  -> ' || coalesce(v_x::text,'null');

  -- D) compra sem nota de entrada: acerto segue normal, sem erro
  SELECT jsonb_agg(jsonb_build_object('brinco','ZZ25D-D'||i,'sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id',F,'valor_compra',3600,'categoria','Garrote','status','QUARENTENA'))
    INTO v_animais FROM generate_series(1,10) i;
  v_id := gen_random_uuid();
  PERFORM rpc_registrar_compra_animais(T,
    jsonb_build_object('id',v_id,'fazenda_id',F,'fornecedor_id',v_forn,'data_compra',v_hoje,'quantidade_cabecas',10,'nota_fiscal','ZZ25D-D','valor_total',36000,'peso_total_kg',3000),
    v_animais, NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id',F,'fornecedor_id',v_forn,'descricao','ZZ25D D p1','valor_total',36000,'data_vencimento',v_hoje+30,'parcela_num',1,'parcela_total',1)));
  v_r := rpc_concluir_compra_animais(T, v_id, v_hoje, NULL, NULL, NULL, 35000);
  v_total := v_total + 1; v_falhas := v_falhas + (NOT (v_r->>'valor_final')::numeric = 35000)::int;
  v_res := v_res || E'\n' || CASE WHEN (v_r->>'valor_final')::numeric = 35000 THEN 'OK     ' ELSE 'FALHA  ' END || 'D1 sem nota vinculada: acerto funciona sem erro  -> ' || v_r::text;

  -- E) permissões: nem PUBLIC nem anon executam
  v_total := v_total + 1;
  v_falhas := v_falhas + (has_function_privilege('anon', 'public.rpc_concluir_compra_animais(uuid,uuid,date,numeric,uuid,uuid[],numeric)', 'EXECUTE'))::int;
  v_res := v_res || E'\n' || CASE WHEN NOT has_function_privilege('anon', 'public.rpc_concluir_compra_animais(uuid,uuid,date,numeric,uuid,uuid[],numeric)', 'EXECUTE') THEN 'OK     ' ELSE 'FALHA  ' END || 'E1 anon não executa a RPC';

  -- o erro abaixo é proposital: desfaz tudo (nada fica gravado)
  RAISE EXCEPTION E'\n===== PCT-25d: % verificacoes, % falha(s) =====%\n', v_total, v_falhas, v_res;
END
$t$;
