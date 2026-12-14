-- Cenário PCT-03c: funções SECURITY DEFINER não abrem outro cliente para o super admin sem sessão de suporte vigente.
-- Não deixa nada no banco: o DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261221500000_pct03c_definer_sessao_suporte.sql \
--    supabase/migrations/20261221600000_pct03c2_rpcs_recusam_suporte.sql \
--    supabase/tests/cenario_pct03c_definer_suporte.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. Dados de teste com prefixo ZZ03. Precisa da migration do PCT-03b aplicada.
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (tenant Elite Agro)
  v_own   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';  -- Elite Agro (tenant do super admin)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_a     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- cliente A (tenant "123")
  v_b     uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- cliente B
  v_prod_a uuid; v_prod_o uuid; v_nota_a uuid; v_inv uuid; v_novo uuid;
  v_res text := ''; v_n int; v_n1 int; v_ro2 int; v_cat int; v_cat_own int; v_ok boolean; v_txt text; v_r text; v_memb int; v_memb_own int;
  -- RPCs de dado do cliente; %1$L = tenant alvo. Todas devem negar sem sessão e passar a guarda com sessão/próprio cliente.
  v_cmds text[] := ARRAY[
    'SELECT public.get_finance_summary(%1$L)',
    'SELECT public.get_total_bank_balance(%1$L)',
    'SELECT public.get_company_global_metrics(%1$L)',
    'SELECT public.get_inventory_kpis(%1$L)',
    'SELECT public.get_inventory_dashboard_stats(%1$L)',
    'SELECT public.get_total_inventory_value(%1$L)',
    'SELECT public.get_abc_curve(%1$L)',
    'SELECT public.get_livestock_metrics(%1$L)',
    'SELECT public.get_stock_coverage(%1$L)',
    'SELECT public.get_sales_performance(%1$L)',
    'SELECT public.calculate_ebitda(%1$L)',
    'SELECT public.calculate_cash_flow_summary(%1$L)',
    'SELECT public.calculate_fleet_kpis(%1$L)',
    'SELECT public.get_manutencao_stats(%1$L)',
    'SELECT public.get_fleet_fuel_kpis(%1$L)',
    'SELECT public.get_average_weight_latest(%1$L)',
    'SELECT public.get_average_ecc_latest(%1$L)',
    'SELECT public.get_paddock_support_capacity(%1$L)',
    'SELECT public.get_ia_monte_carlo_projection(%1$L)',
    'SELECT * FROM public.get_certificados_digitais(%1$L)',
    'SELECT * FROM public.get_lotes_estoque(%1$L)',
    'SELECT public.proximo_numero_documento(%1$L, ''pedido_venda'')',
    'SELECT public.rebuild_kardex_fn(%1$L, gen_random_uuid(), gen_random_uuid())',
    'SELECT public.fn_custo_medio_em_info(%1$L, gen_random_uuid(), NULL, current_date)',
    'SELECT public.fn_saldo_do_lote(%1$L, gen_random_uuid(), gen_random_uuid(), NULL)',
    'SELECT public.execute_stock_transfer(%1$L, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 1, ''ZZ03'')',
    'SELECT public.registrar_abastecimento(jsonb_build_object(''tenant_id'', %1$L))',
    'SELECT public.registrar_nota_saida(jsonb_build_object(''tenant_id'', %1$L))',
    'SELECT public.processar_entrada_nfe(jsonb_build_object(''tenant_id'', %1$L))',
    'SELECT public.rpc_excluir_nota_entrada(%1$L, gen_random_uuid())',
    'SELECT public.rpc_registrar_nota_entrada(%1$L, ''{}''::jsonb, ''[]''::jsonb)',
    'SELECT public.excluir_abastecimento(gen_random_uuid(), %1$L)',
    'SELECT public.rpc_soft_delete_pesagem(gen_random_uuid(), %1$L)',
    'SELECT public.salvar_contagem_parcial(gen_random_uuid(), %1$L, ''[]''::jsonb)',
    'SELECT public.execute_audit_count(gen_random_uuid(), %1$L, ''[]''::jsonb)',
    'SELECT public.upsert_certificado_digital(%1$L, NULL, ''ZZ03'', ''0'', ''x'', ''x'', now())',
    'SELECT public.rpc_excluir_parceiro(%1$L, gen_random_uuid())',
    'SELECT public.generate_auto_purchase_request(gen_random_uuid(), %1$L, NULL)',
    'SELECT public.gerar_solicitacao_compra_lote(%1$L, ARRAY[gen_random_uuid()], NULL)',
    'SELECT public.fn_nota_entrada_gerar_titulo(%1$L, gen_random_uuid(), NULL, NULL, ''ZZ03'', 1, current_date, NULL, NULL, NULL)',
    'SELECT public.gerar_conta_pagar_abastecimento(gen_random_uuid(), %1$L, current_date)',
    'SELECT public.gerar_conta_pagar_manutencao(gen_random_uuid(), %1$L, NULL, current_date)',
    'SELECT public.abrir_os_do_plano(gen_random_uuid(), %1$L)',
    'SELECT public.concluir_manutencao_frota(jsonb_build_object(''id'', gen_random_uuid(), ''tenant_id'', %1$L))',
    'SELECT public.transfer_inventory_transaction(%1$L, NULL, gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), 1, 1, now(), ''ZZ03'')'
  ];
  -- 2a parte (migration 20261221600000): RPCs com p_tenant_id que comparavam com get_auth_tenant(). Leituras primeiro
  -- (as v_ro2 primeiras entram na checagem do ADMIN do cliente), depois escritas.
  v_cmds2 text[] := ARRAY[
    'SELECT public.get_animal_stats(%1$L, NULL)',
    'SELECT public.calculate_herd_gmd(%1$L, NULL)',
    'SELECT public.get_animais_em_carencia(%1$L, NULL)',
    'SELECT public.calculate_lotes_gmd(%1$L, ARRAY[gen_random_uuid()])',
    'SELECT public.get_dashboard_carencia_animais(%1$L, NULL, 5)',
    'SELECT public.get_dashboard_custeio(%1$L, NULL)',
    'SELECT public.get_dashboard_gmd(%1$L, NULL, 30)',
    'SELECT public.get_dashboard_resumo(%1$L, NULL)',
    'SELECT public.get_dashboard_silo(%1$L, NULL)',
    'SELECT public.get_herd_total_weight(%1$L, NULL)',
    'SELECT public.get_herd_weekly_performance(%1$L, NULL, 30)',
    'SELECT public.get_lot_weight_performance(%1$L, NULL, NULL)',
    'SELECT public.get_paddock_lotation_summary(%1$L, NULL)',
    'SELECT public.get_reproductive_stats(%1$L, NULL)',
    'SELECT public.get_saldo_insumos_deposito(%1$L, gen_random_uuid(), ARRAY[gen_random_uuid()])',
    'SELECT public.get_sanitary_coverage(%1$L, NULL)',
    'SELECT public.get_silo_autonomy(%1$L, NULL)',
    'SELECT public.get_tratos_resumo(%1$L, NULL, NULL, 5, NULL)',
    'SELECT public.get_finance_summary(''contas_pagar'', %1$L, NULL)',
    'SELECT public.fn_animais_vagas(%1$L)',
    -- escritas
    'SELECT public.liberar_quarentena_vencida(%1$L)',
    'SELECT public.apply_nutrition_feed(''{}''::json, %1$L, gen_random_uuid())',
    'SELECT public.cancel_romaneio(gen_random_uuid(), %1$L, ''ZZ03'')',
    'SELECT public.cancelar_protocolo_reprodutivo(gen_random_uuid(), %1$L, ''ZZ03'')',
    'SELECT public.conclude_romaneio(gen_random_uuid(), ''x'', %1$L)',
    'SELECT public.encerrar_ciclo_confinamento(gen_random_uuid(), %1$L, current_date, 1, ''x'', 1, 1, 1, 1, NULL)',
    'SELECT public.estornar_movimentacao(gen_random_uuid(), %1$L)',
    'SELECT public.estornar_trato(%1$L, gen_random_uuid(), ''ZZ03'')',
    'SELECT public.executar_etapa_protocolo(gen_random_uuid(), %1$L, gen_random_uuid(), current_date, NULL, ARRAY[]::uuid[])',
    'SELECT public.fn_categoria_financeira(%1$L, ''ZZ03 categoria'')',
    'SELECT public.iniciar_protocolo_reprodutivo(%1$L, gen_random_uuid(), gen_random_uuid(), ''ZZ03'', ''x'', current_date, NULL, NULL, NULL, NULL, ''[]''::jsonb, ARRAY[]::uuid[])',
    'SELECT public.process_romaneio_embarque(''{}''::jsonb, %1$L, gen_random_uuid())',
    'SELECT public.register_health_event(''{}''::json, %1$L, gen_random_uuid())',
    'SELECT public.register_pasture_renovation_step(''{}''::json, %1$L, gen_random_uuid())',
    'SELECT public.registrar_acerto_romaneio(gen_random_uuid(), %1$L, ''{}''::jsonb)',
    'SELECT public.rpc_cancelar_compra_animais(%1$L, gen_random_uuid())',
    'SELECT public.rpc_concluir_compra_animais(%1$L, gen_random_uuid())',
    'SELECT public.rpc_confirm_health_event(gen_random_uuid(), %1$L, gen_random_uuid())',
    'SELECT public.rpc_delete_health_event(gen_random_uuid(), %1$L)',
    'SELECT public.rpc_delete_reproduction_event(gen_random_uuid(), %1$L)',
    'SELECT public.rpc_excluir_compra_animais(%1$L, gen_random_uuid())',
    'SELECT public.rpc_registrar_compra_animais(%1$L, ''{}''::jsonb, ''[]''::jsonb)',
    'SELECT public.rpc_soft_delete_pasto(gen_random_uuid(), %1$L)',
    'SELECT public.transit_romaneio(gen_random_uuid(), %1$L)',
    'SELECT public.update_romaneio_dados(gen_random_uuid(), %1$L, ''{}''::jsonb)',
    'SELECT public.registrar_movimentacao_estoque(jsonb_build_object(''tenant_id'', %1$L))',
    'SELECT public.register_reproduction_event(''{}''::jsonb, gen_random_uuid(), ''x'', ''[]''::jsonb, jsonb_build_object(''tenant_id'', %1$L))',
    'SELECT public.relocate_animals_idem(''ZZ03'', ARRAY[gen_random_uuid()], gen_random_uuid(), gen_random_uuid(), current_date, ''x'', %1$L, gen_random_uuid())',
    'SELECT public.rpc_baixar_animal(%1$L, ARRAY[gen_random_uuid()], ''MORTE'', current_date)',
    'SELECT public.rpc_importar_animais(%1$L, gen_random_uuid(), ''[]''::jsonb)'
  ];
BEGIN
  v_n1 := array_length(v_cmds, 1);
  v_ro2 := 20;  -- as 20 primeiras de v_cmds2 sao leituras
  v_cmds := v_cmds || v_cmds2;
  -- auxiliares (somem no rollback): roda cada comando e diz se a guarda de acesso negou
  EXECUTE $f$
    CREATE FUNCTION public.zz03_rodar(p_cmds text[], p_tenant uuid, p_negado boolean) RETURNS text
    LANGUAGE plpgsql AS $g$
    DECLARE c text; r text; neg boolean; falhas text := '';
    BEGIN
      FOREACH c IN ARRAY p_cmds LOOP
        BEGIN
          -- algumas RPCs (estornar_movimentacao, registrar_movimentacao_estoque, relocate_animals_idem) engolem a exceção e
          -- devolvem {"success": false, "error": "Acesso ..."}: lê o retorno para enxergar a negativa
          EXECUTE 'SELECT left(to_jsonb(x)::text, 400) FROM (' || format(c, p_tenant) || ') x LIMIT 1' INTO r;
          r := CASE WHEN r ~* '"error": ?"acesso' THEN substring(r from '"error": ?"([^"]*)') ELSE 'rodou' END;
        EXCEPTION WHEN OTHERS THEN r := SQLERRM; END;
        -- "... não pertence ao tenant da sessão" vem DEPOIS da guarda de acesso (o argumento de teste é aleatório): guarda passou
        neg := r ~* '^(acesso|empresa inv|nota n.o encontrada|permission denied)' AND r !~* 'n.o pertence';
        IF neg IS DISTINCT FROM p_negado THEN
          falhas := falhas || E'\n      - ' || substring(c from 'public\.(\w+)') || ' => ' || left(r, 70);
        END IF;
      END LOOP;
      RETURN falhas;
    END $g$
  $f$;
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.zz03_rodar(text[], uuid, boolean) TO authenticated';
  EXECUTE $f$
    CREATE FUNCTION public.zz03_tenta(p_cmd text) RETURNS text LANGUAGE plpgsql AS $g$
    BEGIN EXECUTE p_cmd; RETURN 'rodou'; EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $g$
  $f$;
  EXECUTE 'GRANT EXECUTE ON FUNCTION public.zz03_tenta(text) TO authenticated';

  -- dados dos clientes (como dono do banco)
  INSERT INTO produtos (tenant_id, nome) VALUES (v_a, 'ZZ03 produto A') RETURNING id INTO v_prod_a;
  INSERT INTO produtos (tenant_id, nome) VALUES (v_own, 'ZZ03 produto próprio') RETURNING id INTO v_prod_o;
  INSERT INTO notas_saida (tenant_id, numero_nota) VALUES (v_a, 'ZZ03-1') RETURNING id INTO v_nota_a;
  INSERT INTO saas_invoices (tenant_id, plan_name, amount, status, due_date) VALUES (v_b, 'ZZ03 plano', 100, 'pendente', current_date) RETURNING id INTO v_inv;
  SELECT count(*) INTO v_memb FROM tenant_membros WHERE user_id = v_adm AND tenant_id = v_a;
  SELECT count(*) INTO v_memb_own FROM tenant_membros WHERE tenant_id = v_own;

  ------------------------------------------------ 1 · super admin SEM sessão: RPCs de dado de outro cliente negam
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  v_txt := public.zz03_rodar(v_cmds, v_a, true);
  v_res := v_res || E'\n[sem sessão] ' || array_length(v_cmds, 1) || ' RPCs negam o cliente A: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(v_cmds, v_b, true);
  v_res := v_res || E'\n[sem sessão] as mesmas negam o cliente B: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(v_cmds, v_own, false);
  v_res := v_res || E'\n[sem sessão] o próprio cliente passa a guarda em todas: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;

  -- retorno de dado: o cliente A não vaza por get_company_global_metrics / lotes / certificados
  v_r := public.zz03_tenta(format('SELECT public.get_company_global_metrics(%L)', v_own));
  v_res := v_res || E'\n[sem sessão] get_company_global_metrics do próprio cliente roda: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;

  -- usuários: fn_usuario_* e profiles_view
  SELECT count(*) INTO v_n FROM fn_usuario_auth_info(v_adm);
  v_res := v_res || E'\n[sem sessão] fn_usuario_auth_info de usuário do cliente A (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_usuario_acesso_info(v_adm);
  v_res := v_res || E'\n[sem sessão] fn_usuario_acesso_info de usuário do cliente A (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_usuario_auth_info(v_super);
  v_res := v_res || E'\n[sem sessão] fn_usuario_auth_info do próprio super admin (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_a;
  v_res := v_res || E'\n[sem sessão] profiles_view não lista usuários do cliente A (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_own;
  v_res := v_res || E'\n[sem sessão] profiles_view lista o próprio cliente (' || v_memb_own || '): ' || CASE WHEN v_n = v_memb_own THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT public.fn_tenant_autorizado(v_a) INTO v_ok;
  v_res := v_res || E'\n[sem sessão] fn_tenant_autorizado(A) = false: ' || CASE WHEN NOT v_ok THEN 'OK' ELSE 'FALHA' END;
  SELECT public.fn_tenant_autorizado(v_own) INTO v_ok;
  v_res := v_res || E'\n[sem sessão] fn_tenant_autorizado(próprio) = true: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- recalcular_custos_animal / cancelar_nota_saida: o tenant vem do registro, não do parâmetro
  v_r := public.zz03_tenta(format('SELECT public.recalcular_custos_animal(%L, current_date, 1)', v_prod_a));
  v_res := v_res || E'\n[sem sessão] recalcular_custos_animal de produto do cliente A nega: ' || CASE WHEN v_r ~* '^acesso' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.recalcular_custos_animal(%L, current_date, 1)', v_prod_o));
  v_res := v_res || E'\n[sem sessão] recalcular_custos_animal de produto próprio passa: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.cancelar_nota_saida(%L, ''ZZ03 motivo do teste'')', v_nota_a));
  v_res := v_res || E'\n[sem sessão] cancelar_nota_saida de nota do cliente A nega: ' || CASE WHEN v_r ~* '^nota n.o encontrada' THEN 'OK' ELSE 'FALHA ' || v_r END;

  -- admin_*: derrubam/alteram usuário de outro cliente
  v_r := public.zz03_tenta(format('SELECT public.admin_remover_membro(%L, %L)', v_adm, v_a));
  v_res := v_res || E'\n[sem sessão] admin_remover_membro no cliente A nega: ' || CASE WHEN v_r ~* '^acesso negado: abra o acesso de suporte' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.admin_redefinir_mfa(%L)', v_adm));
  v_res := v_res || E'\n[sem sessão] admin_redefinir_mfa de usuário do cliente A nega: ' || CASE WHEN v_r ~* '^acesso negado: abra o acesso de suporte' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.suspend_user_account(%L, ''suspend'')', v_adm));
  v_res := v_res || E'\n[sem sessão] suspend_user_account de usuário do cliente A nega: ' || CASE WHEN v_r ~* '^acesso negado: abra o acesso de suporte' THEN 'OK' ELSE 'FALHA ' || v_r END;

  ------------------------------------------------ 2 · painel do dono segue funcionando sem sessão
  v_r := public.zz03_tenta('SELECT public.get_saas_global_metrics()');
  v_res := v_res || E'\n[painel] get_saas_global_metrics roda sem sessão: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta('SELECT * FROM public.fn_saas_auditoria_global(5)');
  v_res := v_res || E'\n[painel] fn_saas_auditoria_global roda sem sessão: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  SELECT public.fn_sou_super_admin() INTO v_ok;
  v_res := v_res || E'\n[painel] fn_sou_super_admin = true: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_r := public.zz03_tenta(format('SELECT public.fn_saas_baixar_fatura_manual(%L)', v_inv));
  v_res := v_res || E'\n[painel] fn_saas_baixar_fatura_manual da fatura do cliente B sem sessão: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  RESET ROLE;
  SELECT status INTO v_txt FROM saas_invoices WHERE id = v_inv;
  v_res := v_res || E'\n[painel] a fatura ficou paga: ' || CASE WHEN v_txt = 'pago' THEN 'OK' ELSE 'FALHA (' || coalesce(v_txt, 'nula') || ')' END;

  ------------------------------------------------ 3 · COM sessão vigente no cliente A
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado conferir dashboard e financeiro');

  v_txt := public.zz03_rodar(v_cmds, v_a, false);
  v_res := v_res || E'\n[sessão A] as RPCs passam a guarda no cliente A: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(v_cmds, v_b, true);
  v_res := v_res || E'\n[sessão A] continuam negando o cliente B: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(v_cmds, v_own, false);
  v_res := v_res || E'\n[sessão A] o próprio cliente segue acessível: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;

  v_r := public.zz03_tenta(format('SELECT public.get_company_global_metrics(%L)', v_a));
  v_res := v_res || E'\n[sessão A] get_company_global_metrics(A) devolve dado: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  SELECT count(*) INTO v_n FROM fn_usuario_auth_info(v_adm);
  v_res := v_res || E'\n[sessão A] fn_usuario_auth_info do usuário do cliente A (' || LEAST(v_memb, 1) || '): ' || CASE WHEN v_n = LEAST(v_memb, 1) THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_usuario_acesso_info(v_adm);
  v_res := v_res || E'\n[sessão A] fn_usuario_acesso_info do usuário do cliente A (' || LEAST(v_memb, 1) || '): ' || CASE WHEN v_n = LEAST(v_memb, 1) THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_a;
  v_res := v_res || E'\n[sessão A] profiles_view lista os usuários do cliente A (' || v_memb || '): ' || CASE WHEN v_n = v_memb THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_b;
  v_res := v_res || E'\n[sessão A] profiles_view não lista o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT public.fn_tenant_autorizado(v_a) INTO v_ok;
  v_res := v_res || E'\n[sessão A] fn_tenant_autorizado(A) = true: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  SELECT public.fn_tenant_autorizado(v_b) INTO v_ok;
  v_res := v_res || E'\n[sessão A] fn_tenant_autorizado(B) = false: ' || CASE WHEN NOT v_ok THEN 'OK' ELSE 'FALHA' END;
  v_r := public.zz03_tenta(format('SELECT public.recalcular_custos_animal(%L, current_date, 1)', v_prod_a));
  v_res := v_res || E'\n[sessão A] recalcular_custos_animal de produto do cliente A passa: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.cancelar_nota_saida(%L, ''ZZ03 motivo do teste'')', v_nota_a));
  v_res := v_res || E'\n[sessão A] cancelar_nota_saida acha a nota do cliente A: ' || CASE WHEN v_r !~* '^nota n.o encontrada' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.admin_remover_membro(gen_random_uuid(), %L)', v_a));
  v_res := v_res || E'\n[sessão A] admin_remover_membro passa a guarda de tenant (para na busca do usuário): ' || CASE WHEN v_r ~* '^usu.rio n.o encontrado' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.admin_remover_membro(gen_random_uuid(), %L)', v_b));
  v_res := v_res || E'\n[sessão A] admin_remover_membro no cliente B segue negado: ' || CASE WHEN v_r ~* '^acesso negado: abra o acesso de suporte' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta('SELECT public.get_saas_global_metrics()');
  v_res := v_res || E'\n[sessão A] painel do dono segue funcionando com sessão aberta: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;

  ------------------------------------------------ 4 · abrir B fecha A
  PERFORM fn_suporte_iniciar_acesso(v_b, 'ZZ03 chamado conferir outro cliente');
  v_txt := public.zz03_rodar(v_cmds, v_a, true);
  v_res := v_res || E'\n[sessão B] o cliente A volta a negar em todas: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(v_cmds, v_b, false);
  v_res := v_res || E'\n[sessão B] o cliente B passa em todas: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  RESET ROLE;

  ------------------------------------------------ 5 · prazo vencido e acesso encerrado
  UPDATE saas_suporte_sessoes SET inicio = now() - interval '2 hours', expira_em = now() - interval '1 hour' WHERE tenant_id = v_b AND admin_id = v_super;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_txt := public.zz03_rodar(v_cmds, v_b, true);
  v_res := v_res || E'\n[expirou] o cliente B volta a negar em todas: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_b;
  v_res := v_res || E'\n[expirou] profiles_view não lista mais o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado reabrir cliente A');
  v_txt := public.zz03_rodar(v_cmds, v_a, false);
  v_res := v_res || E'\n[reaberta A] volta a passar no cliente A: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  v_txt := public.zz03_rodar(v_cmds, v_a, true);
  v_res := v_res || E'\n[encerrada] o cliente A volta a negar em todas: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  RESET ROLE;

  ------------------------------------------------ 6 · ADMIN de cliente comum não ganha nada (nem com sessão do suporte aberta em B)
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_b, 'ZZ03 sessão aberta durante o teste do ADMIN');
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_txt := public.zz03_rodar(v_cmds, v_b, true);
  v_res := v_res || E'\n[ADMIN do cliente A] as RPCs negam o cliente B: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(v_cmds, v_own, true);
  v_res := v_res || E'\n[ADMIN do cliente A] as RPCs negam o cliente do super admin: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  -- posições 1..22 = leituras e a numeração de documentos (sem fn_pode_modulo): o trial do cliente 123 já venceu e
  -- fn_pode_modulo barra as escritas de qualquer usuário dele (posições 23+). Ao inserir comando, manter essa ordem.
  -- proximo_numero_documento fica de fora: desde o PCT-04e a numeração exige o módulo Vendas, que o ADMIN do cliente 123 não tem
  v_txt := public.zz03_rodar(ARRAY(SELECT c FROM unnest(v_cmds[1:22]) c WHERE c NOT LIKE '%proximo_numero_documento%') || v_cmds[v_n1 + 1:v_n1 + v_ro2], v_a, false);
  v_res := v_res || E'\n[ADMIN do cliente A] o próprio cliente segue funcionando (leituras): ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_b;
  v_res := v_res || E'\n[ADMIN do cliente A] profiles_view não lista o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_a;
  v_res := v_res || E'\n[ADMIN do cliente A] profiles_view lista o próprio cliente (' || v_memb || '): ' || CASE WHEN v_n = v_memb THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_usuario_auth_info(v_adm);
  v_res := v_res || E'\n[ADMIN do cliente A] fn_usuario_auth_info do próprio cadastro (' || LEAST(v_memb, 1) || '): ' || CASE WHEN v_n = LEAST(v_memb, 1) THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT public.fn_tenant_autorizado(v_b) INTO v_ok;
  v_res := v_res || E'\n[ADMIN do cliente A] fn_tenant_autorizado(B) = false: ' || CASE WHEN NOT v_ok THEN 'OK' ELSE 'FALHA' END;
  v_r := public.zz03_tenta('SELECT public.get_saas_global_metrics()');
  v_res := v_res || E'\n[ADMIN do cliente A] não usa o painel do dono: ' || CASE WHEN v_r ~* '^acesso' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.suspend_user_account(%L, ''suspend'')', v_super));
  v_res := v_res || E'\n[ADMIN do cliente A] não suspende conta: ' || CASE WHEN v_r ~* '^acesso' THEN 'OK' ELSE 'FALHA ' || v_r END;
  RESET ROLE;

  ------------------------------------------------ 7 · com sessão, as ações administrativas alcançam o usuário do cliente
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado redefinir acesso de usuario');
  v_r := public.zz03_tenta(format('SELECT public.suspend_user_account(%L, ''suspend'')', v_adm));
  v_res := v_res || E'\n[sessão A] suspend_user_account de usuário do cliente A passa: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.admin_redefinir_mfa(%L)', v_adm));
  v_res := v_res || E'\n[sessão A] admin_redefinir_mfa de usuário do cliente A passa a guarda: ' || CASE WHEN v_r !~* '^acesso negado: abra o acesso' THEN 'OK' ELSE 'FALHA ' || v_r END;
  RESET ROLE;

  ------------------------------------------------ 7b · as 4 RPCs do achado do PCT-03b e o "tenant efetivo" das escritas
  -- get_animal_stats, calculate_herd_gmd, get_animais_em_carencia, liberar_quarentena_vencida: P0001 "tenant_id não corresponde
  -- à sessão" mesmo com sessão vigente (comparavam com get_auth_tenant()).
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  v_txt := public.zz03_rodar(ARRAY[v_cmds2[1], v_cmds2[2], v_cmds2[3], v_cmds2[21]], v_a, true);
  v_res := v_res || E'\n[4 RPCs] sem sessão negam o cliente A: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado dashboard e quarentena');
  v_txt := public.zz03_rodar(ARRAY[v_cmds2[1], v_cmds2[2], v_cmds2[3], v_cmds2[21]], v_a, false);
  v_res := v_res || E'\n[4 RPCs] com sessão passam no cliente A: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(ARRAY[v_cmds2[1], v_cmds2[2], v_cmds2[3], v_cmds2[21]], v_b, true);
  v_res := v_res || E'\n[4 RPCs] com sessão no cliente A negam o cliente B: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  v_txt := public.zz03_rodar(ARRAY[v_cmds2[1], v_cmds2[2], v_cmds2[3], v_cmds2[21]], v_own, false);
  v_res := v_res || E'\n[4 RPCs] o próprio cliente do super admin segue passando: ' || CASE WHEN v_txt = '' THEN 'OK' ELSE 'FALHA' || v_txt END;
  -- escrita com sessão cai no cliente da sessão, não no do super admin
  v_r := public.zz03_tenta(format('SELECT public.fn_categoria_financeira(%L, %L)', v_a, 'ZZ03 categoria efetiva'));
  v_res := v_res || E'\n[sessão A] fn_categoria_financeira(A) grava: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  RESET ROLE;
  SELECT count(*) INTO v_cat FROM categorias_sistema WHERE nome = 'ZZ03 categoria efetiva' AND tenant_id = v_a;
  SELECT count(*) INTO v_cat_own FROM categorias_sistema WHERE nome = 'ZZ03 categoria efetiva' AND tenant_id = v_own;
  v_res := v_res || E'\n[sessão A] a categoria ficou no cliente A (1) e não no do super admin (0): ' || CASE WHEN v_cat = 1 AND v_cat_own = 0 THEN 'OK' ELSE 'FALHA ' || v_cat || '/' || v_cat_own END;

  ------------------------------------------------ 8 · painel: provisionar, clonar e apagar demo (sem sessão; por último: clone liga session_replication_role)
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  INSERT INTO tenants (nome, plano, is_template, is_demo) VALUES ('ZZ03 demo novo', 'trial', false, true) RETURNING id INTO v_novo;
  v_r := public.zz03_tenta(format('SELECT public.clone_tenant_from_template(%L, ''ZZ03 demo novo'', NULL, true)', v_novo));
  -- A guarda do painel passa. O corpo do clone já falhava ANTES do PCT-03c em tabela com coluna gerada (custo_total):
  -- aqui só a guarda é conferida (achado de passagem, fora deste escopo).
  v_res := v_res || E'\n[painel] clone_tenant_from_template (4 args) passa a guarda sem sessão: ' || CASE WHEN v_r !~* '^acesso' THEN 'OK (' || left(v_r, 60) || ')' ELSE 'FALHA ' || v_r END;
  v_r := public.zz03_tenta(format('SELECT public.delete_demo_tenant(%L)', v_novo));
  v_res := v_res || E'\n[painel] delete_demo_tenant do cliente demo sem sessão: ' || CASE WHEN v_r = 'rodou' THEN 'OK' ELSE 'FALHA ' || v_r END;
  RESET ROLE;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_novo;
  v_res := v_res || E'\n[painel] o cliente demo foi apagado (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ 9 · nenhuma função DEFINER ficou com o teste de super admin "solto"
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO v_txt
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname IN ('public', 'auth_helpers') AND p.prokind = 'f'
     AND pg_get_functiondef(p.oid) ILIKE '%is_saas_admin%'
     AND pg_get_functiondef(p.oid) NOT ILIKE '%suporte_sessao_vigente%'
     AND pg_get_functiondef(p.oid) NOT ILIKE '%pode_acessar_tenant%'
     AND p.proname NOT IN (
       'is_saas_admin', 'suporte_aplicar_restricao', 'suporte_tenants_vigentes',            -- helpers do PCT-03b
       'get_saas_global_metrics', 'fn_saas_baixar_fatura_manual', 'clone_tenant_from_template', 'delete_demo_tenant',
       'block_ip_address', 'fn_sou_super_admin', 'fn_suporte_iniciar_acesso', 'fn_suporte_encerrar_acesso', -- painel do dono
       'salvar_protocolo_template',                                                          -- template do sistema (global)
       'process_audit_log', 'check_saas_admin_role', 'check_saas_admin_profile_name', 'tenants_protege_colunas',
       'fn_mapa_cotacao_exige_approve', 'fn_solicitacao_compra_exige_approve',                -- gatilhos
       'saas_listar_usuarios_tenant', 'saas_redefinir_mfa_usuario', 'fn_saas_auditoria_global',                       -- painel do dono (PCT-03, lista de usuarios)
       'fn_alcada_audita',                                                                   -- so prefixa '[suporte]' na descricao da auditoria (como process_audit_log); o tenant vem do chamador
       'get_tenant_efetivo');                                                                -- helper do PCT-03e: testa is_saas_admin() de proposito
  v_res := v_res || E'\n[cobertura] funções que ainda testam is_saas_admin() sem sessão fora da lista do painel: ' || CASE WHEN v_txt IS NULL THEN 'OK (nenhuma)' ELSE 'FALHA (' || v_txt || ')' END;

  -- 2a parte: nenhuma função compara p_tenant/p_tenant_id com o tenant do usuário (get_auth_tenant) para NEGAR sem olhar a sessão
  SELECT string_agg(p.oid::regprocedure::text, ', ') INTO v_txt
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.prokind = 'f'
     AND pg_get_functiondef(p.oid) ~* 'p_tenant(_id)?\s+(IS DISTINCT FROM|!=|<>)\s+(v_auth_tenant|v_tenant|v_user_tenant_id|auth_helpers\.get_auth_tenant\(\))'
     AND pg_get_functiondef(p.oid) NOT ILIKE '%pode_acessar_tenant%'
     AND pg_get_functiondef(p.oid) NOT ILIKE '%suporte_sessao_vigente%';
  v_res := v_res || E'\n[cobertura] RPCs que comparam p_tenant com get_auth_tenant() e negam sem olhar a sessão de suporte: ' || CASE WHEN v_txt IS NULL THEN 'OK (nenhuma)' ELSE 'FALHA (' || v_txt || ')' END;

  RAISE EXCEPTION E'CENARIO PCT-03c (rollback):%', v_res;
END
$cenario$;
