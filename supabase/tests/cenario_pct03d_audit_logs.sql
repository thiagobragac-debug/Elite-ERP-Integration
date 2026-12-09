-- Cenário PCT-03d: audit_logs só com sessão de suporte vigente; o painel lê o RESUMO por RPC.
-- Não deixa nada no banco: o DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261221400000_pct03d_audit_logs_so_com_sessao.sql; \
--    cat supabase/tests/cenario_pct03d_audit_logs.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. Dados de teste com prefixo ZZ03.
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (tenant Elite Agro)
  v_own   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';  -- Elite Agro
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_a     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- cliente A (tenant "123")
  v_b     uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- cliente B
  v_novo  uuid;
  v_res text := ''; v_n int; v_ok boolean; v_cols text;
BEGIN
  INSERT INTO audit_logs (tenant_id, action, entity, description, old_data, new_data)
  VALUES (v_own, 'UPDATE', 'zz03', 'ZZ03 auditoria do proprio cliente', '{"segredo":"own"}', '{"segredo":"own2"}'),
         (v_a,   'UPDATE', 'zz03', 'ZZ03 auditoria do cliente A',      '{"segredo":"a"}',   '{"segredo":"a2"}'),
         (v_b,   'UPDATE', 'zz03', 'ZZ03 auditoria do cliente B',      '{"segredo":"b"}',   '{"segredo":"b2"}');

  ------------------------------------------------ 1 · super admin SEM sessão
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT count(*) INTO v_n FROM audit_logs WHERE entity = 'zz03';
  v_res := v_res || E'\n[sem sessão] lê direto só a auditoria do próprio cliente (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM audit_logs WHERE tenant_id = v_a AND new_data IS NOT NULL;
  v_res := v_res || E'\n[sem sessão] não lê new_data de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- RPC do painel: todos os clientes, só o resumo
  SELECT count(*) INTO v_n FROM fn_saas_auditoria_global(200) WHERE entity = 'zz03';
  v_res := v_res || E'\n[painel] RPC devolve o resumo dos 3 clientes (3): ' || CASE WHEN v_n = 3 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT string_agg(a.attname, ',') INTO v_cols
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace,
         LATERAL unnest(COALESCE(p.proargnames, '{}')) WITH ORDINALITY AS a(attname, ord)
   WHERE n.nspname = 'public' AND p.proname = 'fn_saas_auditoria_global'
     AND (a.attname IN ('old_data', 'new_data', 'description'));
  v_res := v_res || E'\n[painel] RPC não expõe old_data/new_data/description: ' || CASE WHEN v_cols IS NULL THEN 'OK' ELSE 'FALHA (' || v_cols || ')' END;
  SELECT count(*) INTO v_n FROM fn_saas_auditoria_global(200, v_a) WHERE entity = 'zz03';
  v_res := v_res || E'\n[painel] RPC filtra por cliente (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM fn_saas_auditoria_global(1);
  v_res := v_res || E'\n[painel] RPC respeita o limite (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  UPDATE audit_logs SET description = 'ZZ03 adulterada' WHERE tenant_id = v_a AND entity = 'zz03';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[sem sessão] não altera auditoria de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  DELETE FROM audit_logs WHERE tenant_id = v_a AND entity = 'zz03';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[sem sessão] não apaga auditoria de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- provisionamento de cliente novo (sem sessão): lê e apaga a auditoria dele
  INSERT INTO tenants (nome, plano, is_template) VALUES ('ZZ03 cliente novo', 'trial', false) RETURNING id INTO v_novo;
  RESET ROLE;
  INSERT INTO audit_logs (tenant_id, action, entity, description) VALUES (v_novo, 'INSERT', 'zz03', 'ZZ03 clone do cliente novo');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  DELETE FROM audit_logs WHERE tenant_id = v_novo AND entity = 'zz03';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[provisionar] apaga a auditoria do cliente novo (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ 2 · COM sessão no cliente A
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 conferir auditoria do cliente');
  SELECT count(*) INTO v_n FROM audit_logs WHERE tenant_id = v_a AND entity = 'zz03' AND new_data IS NOT NULL;
  v_res := v_res || E'\n[sessão A] lê direto a auditoria do cliente A, com conteúdo (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM audit_logs WHERE tenant_id = v_b AND entity = 'zz03';
  v_res := v_res || E'\n[sessão A] continua sem ler o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  SELECT count(*) INTO v_n FROM audit_logs WHERE tenant_id = v_a AND entity = 'zz03';
  v_res := v_res || E'\n[encerrada] volta a não ler o cliente A (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  RESET ROLE;

  ------------------------------------------------ 3 · cliente comum
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM audit_logs WHERE entity = 'zz03';
  v_res := v_res || E'\n[ADMIN do cliente A] lê só a auditoria do cliente dele (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_ok := false;
  BEGIN
    PERFORM * FROM fn_saas_auditoria_global(10);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\n[ADMIN do cliente A] é recusado na RPC do painel: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  RAISE EXCEPTION E'CENARIO PCT-03d (rollback):%', v_res;
END
$cenario$;
