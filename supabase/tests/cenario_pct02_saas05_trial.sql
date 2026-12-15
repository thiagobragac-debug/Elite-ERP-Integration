-- Cenário PCT-02 · SAAS-05 (teste grátis com data de fim). Não deixa nada no banco.
-- Ensaio ANTES de aplicar (as duas migrations do PCT-02 entram na mesma transação e são desfeitas):
--   (echo BEGIN; cat supabase/migrations/20261222100000_pct02_status_do_cliente_e_inadimplencia.sql \
--      supabase/migrations/20261222110000_pct02_trial_data_fim.sql; cat supabase/tests/cenario_pct02_saas05_trial.sql; \
--    echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicadas, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_t     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_res text := ''; v_n int; v_b boolean; v_fim timestamptz; v_id uuid; v_ok boolean; v_err text;
BEGIN
  ------------------------------------------------ cadastro e preenchimento
  SELECT count(*) INTO v_n FROM tenants WHERE plano ILIKE '%trial%' AND trial_ends_at IS NULL;
  v_res := v_res || E'\nNenhum tenant em teste ficou sem data de fim (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  INSERT INTO tenants (nome, plano) VALUES ('ZZ02 teste novo', 'Plano Prenhez (Trial 14 Dias)') RETURNING id, trial_ends_at INTO v_id, v_fim;
  v_res := v_res || E'\nCliente novo em teste: fim = agora + 14 dias: '
        || CASE WHEN v_fim BETWEEN now() + interval '13 days 23 hours' AND now() + interval '14 days 1 hour' THEN 'OK' ELSE 'FALHA ' || coalesce(v_fim::text,'NULL') END;
  INSERT INTO tenants (nome, plano) VALUES ('ZZ02 pago novo', 'Plano Engorda') RETURNING id, trial_ends_at INTO v_id, v_fim;
  v_res := v_res || E'\nCliente novo em plano pago: sem data de fim: ' || CASE WHEN v_fim IS NULL THEN 'OK' ELSE 'FALHA' END;
  INSERT INTO tenants (nome, plano, trial_ends_at) VALUES ('ZZ02 teste estendido', 'Plano Prenhez (Trial 14 Dias)', now() + interval '30 days') RETURNING trial_ends_at INTO v_fim;
  v_res := v_res || E'\nData informada no cadastro (dono) é respeitada: ' || CASE WHEN v_fim > now() + interval '29 days' THEN 'OK' ELSE 'FALHA' END;

  -- plano pago que o dono troca para teste: prazo novo de 14 dias, mesmo com data velha guardada
  UPDATE tenants SET plano = 'Plano Engorda', trial_ends_at = now() - interval '60 days' WHERE id = v_t;
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)' WHERE id = v_t RETURNING trial_ends_at INTO v_fim;
  v_res := v_res || E'
Pago -> teste (troca pelo dono): prazo novo de 14 dias: '
        || CASE WHEN v_fim BETWEEN now() + interval '13 days 23 hours' AND now() + interval '14 days 1 hour' THEN 'OK' ELSE 'FALHA ' || coalesce(v_fim::text,'NULL') END;

  ------------------------------------------------ servidor: teste vencido
  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', status = 'ativo', trial_ends_at = now() - interval '1 day' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nTeste vencido: escrita recusada: ' || CASE WHEN NOT v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT fn_pode_modulo('bovinocultura', 'read') INTO v_b;
  v_res := v_res || E'\nTeste vencido: leitura liberada: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT fn_pode_modulo('admin_config', 'write') INTO v_b;
  v_res := v_res || E'\nTeste vencido: admin_* liberado (assinatura, perfil): ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-TRIAL');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nTeste vencido: INSERT em animais negado pela política: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN
    UPDATE tenants SET trial_ends_at = now() + interval '1 year' WHERE id = v_t;
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nADMIN do cliente não estende o próprio teste: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ servidor: teste em curso, pago, sem data
  UPDATE tenants SET trial_ends_at = now() + interval '1 day' WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nTeste com 1 dia restante: escrita liberada: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  v_ok := true;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_t, 'ZZ02-TRIAL-OK');
  EXCEPTION WHEN OTHERS THEN v_ok := false; v_err := SQLERRM; END;
  v_res := v_res || E'\nTeste com 1 dia restante: INSERT em animais passa: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA ' || v_err END;
  RESET ROLE;

  UPDATE tenants SET plano = 'Plano Engorda', trial_ends_at = now() - interval '30 days' WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nPlano pago com data de teste antiga: escrita liberada: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  UPDATE tenants SET plano = 'Plano Prenhez (Trial 14 Dias)', trial_ends_at = NULL WHERE id = v_t;
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nTeste sem data gravada (legado) não bloqueia: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ dono do SaaS
  UPDATE tenants SET trial_ends_at = now() - interval '1 day' WHERE id = v_t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT fn_pode_modulo('bovinocultura', 'write') INTO v_b;
  v_res := v_res || E'\nDono do SaaS passa em fn_pode_modulo com o teste do cliente vencido: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  UPDATE tenants SET trial_ends_at = now() + interval '7 days' WHERE id = v_t;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\nDono do SaaS pode prorrogar o teste de um cliente: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  RAISE EXCEPTION E'RELATÓRIO PCT-02 / SAAS-05 (rollback):%\n\nFALHAS: %', v_res,
    (SELECT count(*) FROM regexp_matches(v_res, 'FALHA', 'g'));
END
$cenario$;
