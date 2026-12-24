-- Lote 7 / V-12: gado comprado que ainda não chegou. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte: BEGIN; + migration 20270429100000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  l uuid := '51cba3dd-5754-4fad-9603-3d05bc3c4a79';
  v uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid();
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  rel text := ''; falhas int := 0; a1 uuid; antes int; j jsonb; msg text;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated"}', true);
  CREATE TEMP TABLE zz(n text, obt text, esp text) ON COMMIT DROP;
  antes := public.fn_animais_no_rebanho(t);
  INSERT INTO zz SELECT 'compra em aberto que já existia passou a A_CHEGAR', count(*)::text, '0' FROM animais a JOIN lotes_compra c ON c.id = a.lote_compra_id
    WHERE a.deleted_at IS NULL AND a.status = 'QUARENTENA' AND c.status IN ('PENDENTE', 'EM_TRANSITO');

  PERFORM public.rpc_registrar_compra_animais(t,
    jsonb_build_object('id', c1, 'fazenda_id', f, 'fornecedor_id', v, 'data_compra', hoje - 5, 'quantidade_cabecas', 3, 'peso_total_kg', 600,
                       'valor_total', 9000, 'status', 'PENDENTE', 'exige_quarentena', false, 'categoria_predominante', 'Garrote'),
    (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZZ7A' || i, 'sexo', 'M', 'peso_inicial', 200, 'peso_atual', 200, 'fazenda_id', f, 'lote_id', l,
                                         'valor_compra', 3000, 'status', 'QUARENTENA', 'origem', 'COMPRA')) FROM generate_series(1, 3) i));
  INSERT INTO zz SELECT 'compra pendente nasce A_CHEGAR mesmo com a tela mandando QUARENTENA', string_agg(DISTINCT status, ','), 'A_CHEGAR' FROM animais WHERE lote_compra_id = c1;
  INSERT INTO zz SELECT 'não entra na conta do rebanho/plano', (public.fn_animais_no_rebanho(t) - antes)::text, '0';
  INSERT INTO zz SELECT 'painel conta a caminho', ((public.get_animal_stats(t, NULL)->>'arriving')::int >= 3)::text, 'true';
  INSERT INTO zz SELECT 'não conta como presença no lote', count(*)::text, '0' FROM vw_frota_estadias_lote e JOIN animais a ON a.id = e.animal_id WHERE a.lote_compra_id = c1;
  INSERT INTO zz SELECT 'brinco reservado', public.fn_brinco_ocupado(t, f, 'zz7a1')::text, 'true';
  SELECT id INTO a1 FROM animais WHERE lote_compra_id = c1 AND brinco = 'ZZ7A1';
  BEGIN
    INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (t, f, a1, 210, hoje); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 38); END;
  INSERT INTO zz VALUES ('pesar antes de chegar é recusado', msg, 'O animal ZZ7A1 ainda não chegou à faze');
  BEGIN
    PERFORM public.rpc_baixar_animal(t, ARRAY[a1], 'MORTE', hoje, NULL, 'teste'); msg := 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN msg := 'RECUSOU'; END;
  INSERT INTO zz VALUES ('baixa antes de chegar é recusada', msg, 'RECUSOU');

  j := public.rpc_concluir_compra_animais(t, c1, hoje - 1, NULL, NULL, ARRAY[a1], p_gta_numero => 'GTA-ZZ1');
  INSERT INTO zz SELECT 'chegada: 2 vivos ATIVO, 1 MORTO', string_agg(status, ',' ORDER BY brinco), 'MORTO,ATIVO,ATIVO' FROM animais WHERE lote_compra_id = c1;
  INSERT INTO zz SELECT 'chegada: agora conta no rebanho', (public.fn_animais_no_rebanho(t) - antes)::text, '2';
  INSERT INTO zz SELECT 'entrada passa a ser a data da chegada', string_agg(DISTINCT data_entrada::text, ','), (hoje - 1)::text FROM animais WHERE lote_compra_id = c1 AND status = 'ATIVO';

  PERFORM public.rpc_registrar_compra_animais(t,
    jsonb_build_object('id', c2, 'fazenda_id', f, 'fornecedor_id', v, 'data_compra', hoje - 2, 'quantidade_cabecas', 2, 'peso_total_kg', 400,
                       'valor_total', 6000, 'exige_quarentena', true, 'dias_quarentena', 10),
    (SELECT jsonb_agg(jsonb_build_object('brinco', 'ZZ7B' || i, 'sexo', 'F', 'peso_inicial', 200, 'peso_atual', 200, 'fazenda_id', f,
                                         'valor_compra', 3000, 'origem', 'COMPRA')) FROM generate_series(1, 2) i));
  INSERT INTO zz SELECT 'compra sem situação informada também nasce A_CHEGAR', string_agg(DISTINCT status, ','), 'A_CHEGAR' FROM animais WHERE lote_compra_id = c2;
  PERFORM public.rpc_concluir_compra_animais(t, c2, hoje, p_gta_numero => 'GTA-ZZ2');
  INSERT INTO zz SELECT 'chegada com quarentena sanitária: QUARENTENA', string_agg(DISTINCT status, ','), 'QUARENTENA' FROM animais WHERE lote_compra_id = c2;

  -- desfazer compra em aberto
  c2 := gen_random_uuid();
  PERFORM public.rpc_registrar_compra_animais(t,
    jsonb_build_object('id', c2, 'fazenda_id', f, 'fornecedor_id', v, 'data_compra', hoje, 'quantidade_cabecas', 1, 'peso_total_kg', 200, 'valor_total', 3000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ7C1', 'sexo', 'F', 'peso_inicial', 200, 'fazenda_id', f, 'valor_compra', 3000)));
  j := public.fn_compra_desfazer_efeitos(t, c2);
  INSERT INTO zz SELECT 'desfazer compra em aberto', j->>'animais_removidos', '1';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'OK    ' ELSE 'FALHA ' END || n || ' = ' || coalesce(obt, 'nulo') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || esp || ')' ELSE '' END, E'\n')
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s))\n%', falhas, rel;
END $caso$;
