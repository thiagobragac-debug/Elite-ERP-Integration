-- Cenário PCT-03b: o servidor (RLS) limita o super admin ao cliente do acesso de suporte vigente.
-- Não deixa nada no banco: o DO termina em RAISE EXCEPTION com o relatório (rollback).
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261221200000_suporte_sessao_no_servidor.sql; \
--    cat supabase/tests/cenario_pct03b_suporte_rls.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. Dados de teste com prefixo ZZ03.
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (tenant Elite Agro)
  v_own   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';  -- Elite Agro (tenant do super admin)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_a     uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- cliente A (tenant "123")
  v_b     uuid := '388eaf5c-7ad2-4f37-814d-c31a1eeb1e12';  -- cliente B
  v_novo  uuid;
  v_res text := ''; v_n int; v_ok boolean; v_txt text;
BEGIN
  -- dados dos três clientes (como dono do banco)
  INSERT INTO animais (tenant_id, brinco) VALUES (v_own, 'ZZ03-OWN'), (v_a, 'ZZ03-A'), (v_b, 'ZZ03-B');
  INSERT INTO audit_logs (tenant_id, action, entity, description) VALUES (v_a, 'INSERT', 'zz03', 'ZZ03 linha de auditoria do cliente A');

  ------------------------------------------------ 1 · super admin SEM sessão
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT count(*) INTO v_n FROM animais WHERE brinco LIKE 'ZZ03-%';
  v_res := v_res || E'\n[sem sessão] lê só o próprio cliente em animais (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-OWN';
  v_res := v_res || E'\n[sem sessão] o próprio cliente continua acessível: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  UPDATE animais SET brinco = 'ZZ03-A-X' WHERE brinco = 'ZZ03-A';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[sem sessão] não altera animal de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  DELETE FROM animais WHERE brinco = 'ZZ03-B';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[sem sessão] não apaga animal de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  v_ok := false;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_a, 'ZZ03-A-NOVO');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\n[sem sessão] não grava animal em outro cliente: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN
    UPDATE animais SET tenant_id = v_a WHERE brinco = 'ZZ03-OWN';
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\n[sem sessão] não empurra linha do próprio cliente para outro: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM profiles WHERE tenant_id = v_a;
  v_res := v_res || E'\n[sem sessão] não lê usuários (profiles) de outro cliente (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles WHERE id = v_super;
  v_res := v_res || E'\n[sem sessão] lê o próprio perfil: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  -- painel do dono segue funcionando
  SELECT count(*) INTO v_n FROM tenants;
  v_res := v_res || E'\n[painel] lê todos os clientes em tenants (>1): ' || CASE WHEN v_n > 1 THEN 'OK (' || v_n || ')' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM saas_plans;
  v_res := v_res || E'\n[painel] lê planos (>0): ' || CASE WHEN v_n > 0 THEN 'OK (' || v_n || ')' ELSE 'FALHA' END;
  PERFORM count(*) FROM saas_invoices;
  PERFORM count(*) FROM saas_tenant_addons;
  v_res := v_res || E'\n[painel] lê faturas e adicionais por cliente: OK';
  SELECT count(*) INTO v_n FROM audit_logs WHERE tenant_id = v_a AND entity = 'zz03';
  v_res := v_res || E'\n[sem sessão] não lê direto a auditoria de outro cliente (0; PCT-03d): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  DELETE FROM audit_logs WHERE tenant_id = v_a AND entity = 'zz03';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[sem sessão] não apaga auditoria de cliente antigo (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- provisionamento de cliente novo pelo painel (sem sessão)
  INSERT INTO tenants (nome, plano, is_template) VALUES ('ZZ03 cliente novo', 'trial', false) RETURNING id INTO v_novo;
  INSERT INTO perfis_usuario (tenant_id, nome, descricao, permissoes)
  VALUES (v_novo, 'ZZ03 perfil', 'teste', '["all"]'::jsonb);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[provisionar] cria perfil em cliente novo: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  DELETE FROM categorias_sistema WHERE tenant_id = v_novo;
  DELETE FROM perfis_usuario WHERE tenant_id = v_novo;
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[provisionar] apaga perfis de cliente novo (>=1): ' || CASE WHEN v_n >= 1 THEN 'OK (' || v_n || ')' ELSE 'FALHA ' || v_n END;
  DELETE FROM audit_logs WHERE tenant_id = v_novo;
  v_res := v_res || E'\n[provisionar] apaga auditoria de cliente novo: OK';

  v_ok := false;
  BEGIN
    INSERT INTO perfis_usuario (tenant_id, nome, descricao, permissoes) VALUES (v_a, 'ZZ03 intruso', 'x', '["all"]'::jsonb);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\n[sem sessão] não cria perfil em cliente antigo: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ 2 · COM sessão vigente no cliente A
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado conferir lançamento');

  SELECT fn_suporte_sessao_vigente(v_a) INTO v_ok;
  v_res := v_res || E'\n[sessão A] fn_suporte_sessao_vigente(A) = true: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  SELECT fn_suporte_sessao_vigente(v_b) INTO v_ok;
  v_res := v_res || E'\n[sessão A] fn_suporte_sessao_vigente(B) = false: ' || CASE WHEN NOT v_ok THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-A';
  v_res := v_res || E'\n[sessão A] lê animal do cliente A: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-B';
  v_res := v_res || E'\n[sessão A] continua sem ler o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-OWN';
  v_res := v_res || E'\n[sessão A] o próprio cliente segue acessível: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  UPDATE animais SET brinco = 'ZZ03-A-EDIT' WHERE brinco = 'ZZ03-A';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[sessão A] altera animal do cliente A (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  INSERT INTO animais (tenant_id, brinco) VALUES (v_a, 'ZZ03-A-NOVO');
  v_res := v_res || E'\n[sessão A] grava animal no cliente A: OK';
  v_ok := false;
  BEGIN
    INSERT INTO animais (tenant_id, brinco) VALUES (v_b, 'ZZ03-B-NOVO');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\n[sessão A] não grava animal no cliente B: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  SELECT count(*) INTO v_n FROM saas_suporte_sessoes WHERE motivo = 'ZZ03 chamado conferir lançamento';
  v_res := v_res || E'\n[sessão A] super admin lê a própria sessão (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  v_ok := false;
  BEGIN
    INSERT INTO saas_suporte_sessoes (admin_id, tenant_id, motivo, expira_em) VALUES (v_super, v_b, 'ZZ03 forjada', now() + interval '1 hour');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\n[sessão A] não forja sessão gravando direto na tabela: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ 3 · abrir B fecha A
  PERFORM fn_suporte_iniciar_acesso(v_b, 'ZZ03 chamado conferir outro cliente');
  SELECT count(*) INTO v_n FROM animais WHERE brinco LIKE 'ZZ03-A%';
  v_res := v_res || E'\n[sessão B] A deixa de ser visível (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-B';
  v_res := v_res || E'\n[sessão B] B passa a ser visível (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  RESET ROLE;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE action_type = 'IMPERSONATE_END' AND target_tenant_id = v_a AND details ->> 'origem' = 'substituido';
  v_res := v_res || E'\n[sessão B] cliente A registra o fim por substituição (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ 4 · prazo vencido
  UPDATE saas_suporte_sessoes SET inicio = now() - interval '2 hours', expira_em = now() - interval '1 hour' WHERE tenant_id = v_b AND admin_id = v_super;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-B';
  v_res := v_res || E'\n[expirou] não lê mais o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  UPDATE animais SET brinco = 'ZZ03-B-X' WHERE brinco = 'ZZ03-B';
  GET DIAGNOSTICS v_n = ROW_COUNT;
  v_res := v_res || E'\n[expirou] não altera o cliente B (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM animais WHERE brinco = 'ZZ03-OWN';
  v_res := v_res || E'\n[expirou] o próprio cliente segue acessível: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ 5 · encerrar
  PERFORM fn_suporte_iniciar_acesso(v_a, 'ZZ03 chamado reabrir cliente A');
  SELECT count(*) INTO v_n FROM animais WHERE brinco LIKE 'ZZ03-A%';
  v_res := v_res || E'\n[reaberta A] volta a ler o cliente A (2): ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  SELECT count(*) INTO v_n FROM animais WHERE brinco LIKE 'ZZ03-A%';
  v_res := v_res || E'\n[encerrada] não lê mais o cliente A (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT fn_suporte_sessao_vigente(v_a) INTO v_ok;
  v_res := v_res || E'\n[encerrada] fn_suporte_sessao_vigente(A) = false: ' || CASE WHEN NOT v_ok THEN 'OK' ELSE 'FALHA' END;
  PERFORM fn_suporte_encerrar_acesso(v_a, 'manual');
  PERFORM fn_suporte_encerrar_acesso(v_own, 'manual');
  RESET ROLE;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE action_type = 'IMPERSONATE_END' AND target_tenant_id = v_a AND details ->> 'origem' = 'manual';
  v_res := v_res || E'\n[encerrada] encerrar de novo não grava outro fim (1): ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE action_type = 'IMPERSONATE_END' AND target_tenant_id = v_own;
  v_res := v_res || E'\n[encerrada] encerrar cliente em que nunca entrou não grava fim (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ 6 · cliente comum não ganha nada com a sessão do suporte
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM fn_suporte_iniciar_acesso(v_b, 'ZZ03 sessão aberta durante o teste do ADMIN');
  RESET ROLE;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM animais WHERE brinco LIKE 'ZZ03-%';
  v_res := v_res || E'\n[ADMIN do cliente A] vê só os animais do cliente dele (2: ZZ03-A-EDIT e ZZ03-A-NOVO): ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM saas_suporte_sessoes WHERE motivo = 'ZZ03 chamado conferir lançamento';
  v_res := v_res || E'\n[ADMIN do cliente A] não lê saas_suporte_sessoes (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT fn_suporte_sessao_vigente(v_b) INTO v_ok;
  v_res := v_res || E'\n[ADMIN do cliente A] fn_suporte_sessao_vigente = false: ' || CASE WHEN NOT v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  ------------------------------------------------ 7 · nenhuma tabela com tenant_id ficou de fora
  SELECT string_agg(c.relname, ', ') INTO v_txt
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
   WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p') AND c.relname NOT LIKE 'saas\_%'
     AND NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname = 'public' AND p.tablename = c.relname
                       AND p.policyname LIKE 'suporte\_restringe\_super\_admin%' AND p.permissive = 'RESTRICTIVE');
  v_res := v_res || E'\n[cobertura] tabelas com tenant_id sem a restritiva: ' || CASE WHEN v_txt IS NULL THEN 'OK (nenhuma)' ELSE 'FALHA (' || v_txt || ')' END;

  RAISE EXCEPTION E'CENARIO PCT-03b (rollback):%', v_res;
END
$cenario$;
