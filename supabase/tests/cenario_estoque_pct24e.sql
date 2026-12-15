-- Cenário PCT-24e: títulos da nota de entrada com emissão, documento, parcela e grupo. Rollback no fim.
-- Rodar CONCATENADO à migration 20270101170000 enquanto ela não estiver aplicada.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_res_aux text; v_forn uuid; v_nota uuid := gen_random_uuid(); v_res text := ''; r record; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  SELECT id INTO v_forn FROM fornecedores WHERE tenant_id = v_t LIMIT 1;
  INSERT INTO notas_entrada (id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada, valor_total)
    VALUES (v_nota, v_t, v_f, 'ZZ24-123', '1', v_forn, current_date - 3, current_date, 300);
  PERFORM fn_nota_entrada_gerar_titulo(v_t, v_nota, v_f, v_forn, 'ZZ24 parcela 1', 100, current_date + 30, 'Boleto', 'frota', null);
  PERFORM fn_nota_entrada_gerar_titulo(v_t, v_nota, v_f, v_forn, 'ZZ24 parcela 2', 100, current_date + 60, 'Boleto', 'frota', null);
  PERFORM fn_nota_entrada_gerar_titulo(v_t, v_nota, v_f, v_forn, 'ZZ24 parcela 3', 100, current_date + 90, 'Boleto', 'frota', null);
  PERFORM fn_nota_entrada_gerar_titulo(v_t, v_nota, v_f, NULL, 'ZZ24 Funrural', 6, current_date + 40, 'Guia (DARF/GPS)', 'frota', 'FUNRURAL_INSS');
  SELECT count(*) INTO n FROM contas_pagar WHERE nota_entrada_id = v_nota AND tipo_retencao IS NULL AND parcela_total = 3
     AND documento = 'ZZ24-123/1' AND data_emissao = current_date - 3 AND grupo_parcelas = v_nota AND fornecedor_id IS NOT DISTINCT FROM v_forn;
  v_res := v_res || E'\n3 parcelas do fornecedor com documento, emissão, grupo e total 3: ' || CASE WHEN n = 3 THEN 'OK' ELSE 'FALHA ' || n END;
  SELECT string_agg(parcela_num::text, ',' ORDER BY parcela_num) INTO v_res_aux FROM contas_pagar WHERE nota_entrada_id = v_nota AND tipo_retencao IS NULL;
  v_res := v_res || E'\nnumeração 1,2,3: ' || CASE WHEN v_res_aux = '1,2,3' THEN 'OK' ELSE 'FALHA ' || v_res_aux END;
  SELECT * INTO r FROM contas_pagar WHERE nota_entrada_id = v_nota AND tipo_retencao = 'FUNRURAL_INSS';
  v_res := v_res || E'\nretenção é 1 de 1, sem grupo, sem fornecedor, com documento: ' || CASE WHEN r.parcela_num = 1 AND r.parcela_total = 1 AND r.grupo_parcelas IS NULL AND r.fornecedor_id IS NULL AND r.documento = 'ZZ24-123/1' THEN 'OK' ELSE 'FALHA' END;
  RAISE EXCEPTION E'RESULTADO PCT-24e:%', v_res;
END
$cenario$;
