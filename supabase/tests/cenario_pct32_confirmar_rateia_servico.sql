-- PCT-32 SAN-25: rateio ao confirmar manejo pendente. Rodar SEMPRE dentro de BEGIN ... ROLLBACK (termina em RAISE).
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c'; v_l uuid; v_s uuid; v_n int; v_vs numeric; v_c numeric; v_res text := ''; i int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ32 lote rateio', 'ATIVO') RETURNING id INTO v_l;
  FOR i IN 1..10 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, lote_id, peso_atual, data_nascimento)
    VALUES (v_t, v_f, 'ZZ32-R' || i, 'F', 'ATIVO', 'Nelore', v_l, 300, current_date - 700);
  END LOOP;
  INSERT INTO sanidade (tenant_id, fazenda_id, lote_id, tipo, titulo, data_manejo, status, custo_servico)
  VALUES (v_t, v_f, v_l, 'exame', 'ZZ32 exame lote', public.fn_hoje_tenant(), 'PENDENTE', 300) RETURNING id INTO v_s;
  PERFORM rpc_confirm_health_event(v_s, v_t, v_f);
  SELECT count(*), max(valor_servico), max(valor_total_aplicado) INTO v_n, v_vs, v_c FROM sanidade_animais WHERE sanidade_id = v_s;
  v_res := v_res || CASE WHEN v_n = 10 AND v_vs = 30 AND v_c = 30 THEN 'OK' ELSE 'FALHA ' || v_n || '/' || coalesce(v_vs,-1) || '/' || coalesce(v_c,-1) END || ' R$ 300 em lote de 10 = R$ 30 por animal' || E'\n';
  SELECT custo INTO v_c FROM sanidade WHERE id = v_s;
  v_res := v_res || CASE WHEN v_c = 300 THEN 'OK' ELSE 'FALHA ' || coalesce(v_c,-1) END || ' custo total do manejo = 300' || E'\n';
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
