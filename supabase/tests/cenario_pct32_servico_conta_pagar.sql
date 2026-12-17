-- PCT-32 SAN-25: conta a pagar do custo de serviço. Rodar SEMPRE dentro de BEGIN ... ROLLBACK (o cenário termina em RAISE).
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_s uuid; v_s2 uuid; v_cp uuid; v_st text; v_val numeric; v_msg text; v_res text := ''; 
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  INSERT INTO sanidade (tenant_id, fazenda_id, tipo, titulo, data_manejo, status, custo_servico)
  VALUES (v_t, v_f, 'exame', 'ZZ32 exame brucelose', public.fn_hoje_tenant(), 'REALIZADO', 300) RETURNING id INTO v_s;
  v_cp := sanidade_gerar_conta_pagar(v_s, public.fn_hoje_tenant() + 15);
  SELECT status, valor_total INTO v_st, v_val FROM contas_pagar WHERE id = v_cp;
  v_res := v_res || CASE WHEN v_st = 'PENDENTE' AND v_val = 300 THEN 'OK' ELSE 'FALHA' END || ' título 300 pendente' || E'\n';
  BEGIN PERFORM sanidade_gerar_conta_pagar(v_s, public.fn_hoje_tenant() + 15); v_res := v_res || 'FALHA gerou duas vezes' || E'\n';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || CASE WHEN SQLERRM LIKE '%já tem conta%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END || ' recusa duplicado' || E'\n'; END;
  PERFORM rpc_delete_health_event(v_s, v_t);
  SELECT status INTO v_st FROM contas_pagar WHERE id = v_cp;
  v_res := v_res || CASE WHEN v_st = 'CANCELADO' THEN 'OK' ELSE 'FALHA ' || coalesce(v_st,'nulo') END || ' excluir manejo cancela título' || E'\n';

  INSERT INTO sanidade (tenant_id, fazenda_id, tipo, titulo, data_manejo, status, custo_servico)
  VALUES (v_t, v_f, 'exame', 'ZZ32 exame 2', public.fn_hoje_tenant(), 'REALIZADO', 120) RETURNING id INTO v_s2;
  v_cp := sanidade_gerar_conta_pagar(v_s2, public.fn_hoje_tenant() + 5);
  PERFORM set_config('app.fin_baixa', '1', true);
  UPDATE contas_pagar SET status = 'PAGO', valor_baixado = 120, valor_pago = 120 WHERE id = v_cp;
  PERFORM set_config('app.fin_baixa', '', true);
  BEGIN PERFORM rpc_delete_health_event(v_s2, v_t); v_res := v_res || 'FALHA excluiu com título baixado' || E'\n';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || CASE WHEN SQLERRM LIKE '%já foi baixada%' THEN 'OK' ELSE 'FALHA ' || SQLERRM END || ' título baixado impede exclusão' || E'\n'; END;
  BEGIN PERFORM set_config('request.jwt.claims', '', true); PERFORM sanidade_gerar_conta_pagar(v_s2, current_date); v_res := v_res || 'FALHA anon' || E'\n';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || 'OK sem sessão é negado' || E'\n'; END;
  RAISE EXCEPTION E'RESULTADO (rollback)\n%', v_res;
END
$cenario$;
