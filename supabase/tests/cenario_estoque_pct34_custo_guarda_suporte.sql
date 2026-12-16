-- Cenário PCT-34: fn_custo_medio_em_info exige sessão de suporte vigente (PCT-03c) para ler outro cliente.
-- Termina em RAISE (rollback). Ensaio: concatenar a migration 20270130110000 antes deste arquivo, dentro de BEGIN/ROLLBACK.
-- Depende de PCT-03b/03c aplicados (fn_suporte_iniciar_acesso, saas_suporte_sessoes). Cliente de teste: tenant "123".
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (tenant Elite Agro)
  v_own   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';  -- Elite Agro
  v_a     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- cliente A (tenant "123")
  v_res text := ''; v_r text; v_n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  -- 1 · super admin SEM sessão: recusado no outro cliente, passa no próprio
  BEGIN
    PERFORM * FROM public.fn_custo_medio_em_info(v_a, gen_random_uuid(), NULL, current_date);
    v_r := 'rodou';
  EXCEPTION WHEN OTHERS THEN v_r := SQLERRM; END;
  v_res := v_res || E'\n[sem sessão] cliente A é recusado: ' || CASE WHEN v_r ~* '^acesso negado' THEN 'OK' ELSE 'FALHA ' || v_r END;

  BEGIN
    PERFORM * FROM public.fn_custo_medio_em_info(v_own, gen_random_uuid(), NULL, current_date);
    v_r := 'rodou';
  EXCEPTION WHEN OTHERS THEN v_r := SQLERRM; END;
  v_res := v_res || E'\n[sem sessão] o próprio cliente passa: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;

  -- 2 · com sessão de suporte vigente no cliente A: passa
  PERFORM public.fn_suporte_iniciar_acesso(v_a, 'ZZ34 chamado conferir custo medio');
  BEGIN
    PERFORM * FROM public.fn_custo_medio_em_info(v_a, gen_random_uuid(), NULL, current_date);
    v_r := 'rodou';
  EXCEPTION WHEN OTHERS THEN v_r := SQLERRM; END;
  v_res := v_res || E'\n[com sessão] cliente A passa: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;

  -- 3 · sessão vencida: volta a recusar
  RESET ROLE;
  UPDATE saas_suporte_sessoes SET inicio = now() - interval '2 hours', expira_em = now() - interval '1 hour' WHERE tenant_id = v_a AND admin_id = v_super;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN
    PERFORM * FROM public.fn_custo_medio_em_info(v_a, gen_random_uuid(), NULL, current_date);
    v_r := 'rodou';
  EXCEPTION WHEN OTHERS THEN v_r := SQLERRM; END;
  v_res := v_res || E'\n[expirou] cliente A volta a ser recusado: ' || CASE WHEN v_r ~* '^acesso negado' THEN 'OK' ELSE 'FALHA ' || v_r END;
  RESET ROLE;

  -- 4 · a regra de saldo <= 0 e o filtro de terceiros continuam na definição
  SELECT count(*) INTO v_n FROM pg_proc p
   WHERE p.oid = 'public.fn_custo_medio_em_info(uuid,uuid,uuid,date)'::regprocedure
     AND pg_get_functiondef(p.oid) LIKE '%v_qtd <= 0%'
     AND pg_get_functiondef(p.oid) LIKE '%fn_deposito_de_terceiros%'
     AND pg_get_functiondef(p.oid) NOT LIKE '%is_saas_admin%';
  v_res := v_res || E'\n[definição] regra de saldo, filtro de terceiros e guarda de suporte juntos: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION 'RESULTADO PCT-34 guarda de suporte:%', v_res;
END
$cenario$;
