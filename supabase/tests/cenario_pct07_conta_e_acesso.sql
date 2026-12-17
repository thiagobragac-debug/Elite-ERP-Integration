-- Cenário PCT-07 (SAAS-13, ADM-03, ADM-04, ADM-05). Não deixa nada no banco.
-- Ensaio ANTES de aplicar a migration (ela entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261221110000_conta_e_acesso_pct07.sql; \
--    cat supabase/tests/cenario_pct07_conta_e_acesso.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_super uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN (Elite Agro)
  v_adm   uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_t_a   uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_t_qa  uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';  -- QA COMPRAS
  v_op    uuid := '8ab0c0fb-008b-4299-8e89-8630bee225e2';  -- QA operador (USER)
  v_leit  uuid := '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466';  -- QA leitura (USER)
  v_apr   uuid := '2da449b6-3691-4ff4-9a6f-74fa1c179ce7';  -- QA aprovador (USER)
  v_res text := ''; v_n int; v_b boolean; v_j jsonb; v_t uuid; v_txt text; v_ok boolean; v_cods text[];
  v_msg text; v_base int;
BEGIN
  ------------------------------------------------ carga inicial
  SELECT count(*) INTO v_n FROM profiles p
   WHERE p.tenant_id IS NOT NULL AND upper(p.role) <> 'SAAS_ADMIN'
     AND NOT EXISTS (SELECT 1 FROM tenant_membros m WHERE m.user_id = p.id AND m.tenant_id = p.tenant_id);
  v_res := v_res || E'\nTodo perfil com organização tem pertença (faltando 0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ várias organizações
  INSERT INTO tenant_membros (user_id, tenant_id, role) VALUES (v_adm, v_t_qa, 'USER');   -- ZZ07: o admin da "123" também é do QA
  SELECT count(*) INTO v_base FROM tenant_membros WHERE tenant_id = v_t_qa;   -- inclui o visitante; outras sessões podem ter criado usuários no QA
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;

  SELECT count(*) INTO v_n FROM minhas_organizacoes();
  v_res := v_res || E'\nminhas_organizacoes devolve 2: ' || CASE WHEN v_n = 2 THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM minhas_organizacoes() WHERE atual AND tenant_id = v_t_a;
  v_res := v_res || E'\nOrganização atual é a "123": ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;

  PERFORM trocar_organizacao(v_t_qa);
  SELECT auth_helpers.get_auth_tenant() INTO v_t;
  v_res := v_res || E'\nDepois de trocar, get_auth_tenant() = QA: ' || CASE WHEN v_t = v_t_qa THEN 'OK' ELSE 'FALHA' END;
  SELECT auth_helpers.get_user_role() INTO v_txt;
  v_res := v_res || E'\nPapel na organização QA = USER: ' || CASE WHEN v_txt = 'USER' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_t_qa;
  v_res := v_res || E'\nLista de usuários do QA traz todos os membros + o admin visitante (' || v_base || '): ' || CASE WHEN v_n = v_base THEN 'OK' ELSE 'FALHA ' || v_n END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_t_a;
  v_res := v_res || E'\nLista de usuários não mostra outra organização (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  PERFORM trocar_organizacao(v_t_a);
  SELECT auth_helpers.get_user_role() INTO v_txt;
  v_res := v_res || E'\nVolta para "123" como ADMIN: ' || CASE WHEN v_txt = 'ADMIN' THEN 'OK' ELSE 'FALHA ' || v_txt END;

  -- quem ficou na organização "inativa" continua listado
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_t_qa;
  v_res := v_res || E'\nAdmin com outra organização ativa não enxerga a lista do QA (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;

  v_ok := false;
  BEGIN PERFORM trocar_organizacao('388eaf5c-7ad2-4f37-814d-c31a1eeb1e12');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nTrocar para organização sem pertença é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  RESET ROLE;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_leit, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_t_qa;
  v_res := v_res || E'\nUsuário do QA vê na lista o admin que está com outra organização ativa (' || v_base || '): ' || CASE WHEN v_n = v_base THEN 'OK' ELSE 'FALHA ' || v_n END;
  RESET ROLE;

  ------------------------------------------------ papel e segundo administrador
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM admin_atualizar_membro(v_op, NULL, NULL, '{}', 'ADMIN');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nUsuário sem permissão de usuários não promove ninguém: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;

  -- o aprovador do QA vira administrador (promovido pelo dono do SaaS no banco) e promove o operador
  UPDATE tenant_membros SET role = 'ADMIN' WHERE user_id = v_apr AND tenant_id = v_t_qa;
  SELECT role INTO v_txt FROM profiles WHERE id = v_apr;
  v_res := v_res || E'\nPromoção na pertença chega ao perfil ativo: ' || CASE WHEN v_txt = 'ADMIN' THEN 'OK' ELSE 'FALHA ' || v_txt END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM admin_atualizar_membro(v_op, NULL, NULL, '{}', 'ADMIN');
  SELECT role INTO v_txt FROM tenant_membros WHERE user_id = v_op AND tenant_id = v_t_qa;
  v_res := v_res || E'\nAdministrador promove o 2º administrador: ' || CASE WHEN v_txt = 'ADMIN' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  SELECT role INTO v_txt FROM profiles WHERE id = v_op;
  v_res := v_res || E'\n...e o perfil do promovido acompanha: ' || CASE WHEN v_txt = 'ADMIN' THEN 'OK' ELSE 'FALHA ' || v_txt END;

  v_ok := false;
  BEGIN PERFORM admin_atualizar_membro(v_apr, NULL, NULL, '{}', 'USER');
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nNinguém altera o próprio tipo de acesso: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_ok := false;
  BEGIN PERFORM admin_atualizar_membro(v_leit, '00000000-0000-0000-0000-0000000000aa', NULL, '{}', NULL);
  EXCEPTION WHEN invalid_parameter_value THEN v_ok := true; END;
  v_res := v_res || E'\nPerfil de outra organização é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- rebaixar um administrador com outro ainda ativo: pode
  PERFORM admin_atualizar_membro(v_op, NULL, NULL, '{}', 'USER');
  SELECT role INTO v_txt FROM tenant_membros WHERE user_id = v_op AND tenant_id = v_t_qa;
  v_res := v_res || E'\nRebaixar administrador com outro ativo: ' || CASE WHEN v_txt = 'USER' THEN 'OK' ELSE 'FALHA ' || v_txt END;
  RESET ROLE;

  ------------------------------------------------ último administrador protegido
  -- desde o PCT-03c o dono do SaaS só remove membro de cliente com sessão de suporte vigente
  INSERT INTO saas_suporte_sessoes (admin_id, tenant_id, motivo, expira_em) VALUES (v_super, v_t_qa, 'cenario PCT-07', now() + interval '1 hour');
  v_ok := false;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM admin_remover_membro(v_apr, v_t_qa);
  EXCEPTION WHEN SQLSTATE 'P0001' THEN v_ok := true; v_msg := SQLERRM; END;
  v_res := v_res || E'\nRemover o ÚLTIMO administrador é recusado (' || coalesce(left(v_msg, 40), '') || '…): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  RESET ROLE;
  v_res := v_res || E'\nfn_outro_admin_ativo(QA, aprovador) = false: ' || CASE WHEN NOT fn_outro_admin_ativo(v_t_qa, v_apr) THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ remoção: organização inativa x única
  -- o operador também é membro de "123" (organização inativa dele)
  INSERT INTO tenant_membros (user_id, tenant_id, role) VALUES (v_op, v_t_a, 'USER');
  INSERT INTO saas_suporte_sessoes (admin_id, tenant_id, motivo, expira_em) VALUES (v_super, v_t_a, 'cenario PCT-07', now() + interval '1 hour');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  v_j := admin_remover_membro(v_op, v_t_a);
  RESET ROLE;
  SELECT tenant_id INTO v_t FROM profiles WHERE id = v_op;
  v_res := v_res || E'\nRemover de organização inativa não mexe na ativa e não apaga o login: '
    || CASE WHEN v_t = v_t_qa AND (v_j->>'login_removido') = 'false' AND EXISTS (SELECT 1 FROM auth.users WHERE id = v_op) THEN 'OK' ELSE 'FALHA ' || v_j::text END;

  SET LOCAL ROLE authenticated;
  v_j := admin_remover_membro(v_leit, v_t_qa);   -- única organização dele
  RESET ROLE;
  DELETE FROM saas_suporte_sessoes WHERE motivo = 'cenario PCT-07';  -- as sessões abertas acima só serviram para as remoções
  v_res := v_res || E'\nRemover quem só tem uma organização apaga cadastro e login: '
    || CASE WHEN (v_j->>'login_removido') = 'true' AND NOT EXISTS (SELECT 1 FROM auth.users WHERE id = v_leit)
            AND NOT EXISTS (SELECT 1 FROM profiles WHERE id = v_leit) THEN 'OK' ELSE 'FALHA ' || v_j::text END;

  ------------------------------------------------ inativar vale só na organização
  -- o admin visitante (v_adm) é membro do QA e de "123". Inativa no QA estando ativo em "123": login segue.
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  PERFORM admin_set_user_ban(v_adm, true);
  RESET ROLE;
  SELECT NOT ativo INTO v_b FROM tenant_membros WHERE user_id = v_adm AND tenant_id = v_t_qa;
  v_res := v_res || E'\nInativar no QA marca só a pertença do QA: ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT (banned_until IS NULL) INTO v_b FROM auth.users WHERE id = v_adm;
  v_res := v_res || E'\n...e o login continua liberado (tem outra organização): ' || CASE WHEN v_b THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_t_qa AND id = v_adm AND status = 'inactive';
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM profiles_view WHERE tenant_id = v_t_qa AND id = v_adm AND status = 'inactive';
  RESET ROLE;
  v_res := v_res || E'\nLista do QA mostra o visitante como inativo: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ MFA opcional (SAAS-13)
  -- admin da "123" (já tinha fator do guard antigo; aqui começa sem) lê o tenant mesmo em aal1
  DELETE FROM auth.mfa_factors WHERE user_id = v_adm;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t_a;
  RESET ROLE;
  v_res := v_res || E'\nADMIN sem fator lê o tenant em aal1: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- cadastra um fator verificado: em aal1 o tenant passa a ser barrado, em aal2 libera
  INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at, updated_at, secret)
  VALUES (gen_random_uuid(), v_adm, 'ZZ07', 'totp', 'verified', now(), now(), 'ZZ07SECRET');
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t_a;
  RESET ROLE;
  v_res := v_res || E'\nCom fator verificado, aal1 é barrado (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t_a;
  RESET ROLE;
  v_res := v_res || E'\nCom fator verificado, aal2 lê o tenant: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- códigos de recuperação
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM mfa_gerar_codigos_recuperacao();
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nGerar códigos exige aal2: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_cods := mfa_gerar_codigos_recuperacao();
  SELECT mfa_codigos_restantes() INTO v_n;
  RESET ROLE;
  v_res := v_res || E'\nGera 8 códigos (formato XXXXX-XXXXX): ' || CASE WHEN array_length(v_cods, 1) = 8 AND v_cods[1] ~ '^[0-9A-F]{5}-[0-9A-F]{5}$' AND v_n = 8 THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM mfa_codigos_recuperacao WHERE codigo_hash = replace(v_cods[1], '-', '');
  v_res := v_res || E'\nO código não fica guardado em texto (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;

  -- perdeu o celular: sessão aal1 + código errado 5x bloqueia; o certo, depois do desbloqueio, entra
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  v_j := mfa_usar_codigo_recuperacao('AAAAA-BBBBB');
  v_res := v_res || E'\nCódigo errado é recusado: ' || CASE WHEN v_j->>'motivo' = 'invalido' THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  FOR v_n IN 1..4 LOOP v_j := mfa_usar_codigo_recuperacao('AAAAA-BBBBB'); END LOOP;
  v_j := mfa_usar_codigo_recuperacao(v_cods[1]);
  v_res := v_res || E'\nApós 5 erros, até o código certo fica bloqueado 15 min: ' || CASE WHEN v_j->>'motivo' = 'bloqueado' THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  RESET ROLE;
  DELETE FROM mfa_recuperacao_tentativas WHERE user_id = v_adm;   -- passa o bloqueio

  SET LOCAL ROLE authenticated;
  v_j := mfa_usar_codigo_recuperacao(lower(v_cods[1]));           -- minúsculas também valem
  RESET ROLE;
  v_res := v_res || E'\nCódigo certo desliga o MFA: ' || CASE WHEN (v_j->>'ok') = 'true' AND NOT EXISTS (SELECT 1 FROM auth.mfa_factors WHERE user_id = v_adm) THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t_a;
  v_j := mfa_usar_codigo_recuperacao(v_cods[2]);
  RESET ROLE;
  v_res := v_res || E'\nSem beco sem saída: em aal1 o admin volta a ler o tenant: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nSem fator, código de recuperação não faz nada (sem_mfa): ' || CASE WHEN v_j->>'motivo' = 'sem_mfa' THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  SELECT count(*) INTO v_n FROM audit_logs WHERE action = 'MFA_RECUPERADO' AND user_id = v_adm AND created_at >= now() - interval '1 minute';
  v_res := v_res || E'\nRecuperação fica na auditoria: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- tenant que exige MFA: ADMIN sem fator em aal1 é barrado
  UPDATE tenant_security_settings SET mfa_required = true WHERE tenant_id = v_t_a;
  SET LOCAL ROLE authenticated;
  SELECT count(*) INTO v_n FROM tenants WHERE id = v_t_a;
  RESET ROLE;
  v_res := v_res || E'\nmfa_required=true: ADMIN sem fator em aal1 é barrado (0): ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA ' || v_n END;
  UPDATE tenant_security_settings SET mfa_required = false WHERE tenant_id = v_t_a;

  -- outro administrador redefine o MFA de quem perdeu celular E códigos
  INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at, updated_at, secret)
  VALUES (gen_random_uuid(), v_op, 'ZZ07', 'totp', 'verified', now(), now(), 'ZZ07SECRET2');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  -- quem tem acesso a 2 organizações não é redefinido por apenas uma delas
  v_ok := false;
  RESET ROLE;
  INSERT INTO tenant_membros (user_id, tenant_id, role) VALUES (v_op, v_t_a, 'USER');
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM admin_redefinir_mfa(v_op);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  DELETE FROM tenant_membros WHERE user_id = v_op AND tenant_id = v_t_a;
  v_res := v_res || E'\nPessoa com 2 organizações não é redefinida por uma só: ' || CASE WHEN v_ok AND EXISTS (SELECT 1 FROM auth.mfa_factors WHERE user_id = v_op) THEN 'OK' ELSE 'FALHA' END;
  SET LOCAL ROLE authenticated;
  PERFORM admin_redefinir_mfa(v_op);
  v_ok := false;
  BEGIN PERFORM admin_redefinir_mfa(v_apr);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nAdmin redefine o MFA do colega sem SQL: ' || CASE WHEN NOT EXISTS (SELECT 1 FROM auth.mfa_factors WHERE user_id = v_op) THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nNão redefine o próprio MFA por aqui: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM admin_redefinir_mfa(v_super);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nNão redefine o MFA do dono do SaaS / de outra organização: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- dono do SaaS: SEM sessão de suporte não redefine o MFA de pessoa de outro cliente (42501)
  INSERT INTO auth.mfa_factors (id, user_id, friendly_name, factor_type, status, created_at, updated_at, secret)
  VALUES (gen_random_uuid(), v_op, 'ZZ07', 'totp', 'verified', now(), now(), 'ZZ07SECRET3');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_super, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  v_ok := false;
  SET LOCAL ROLE authenticated;
  BEGIN PERFORM admin_redefinir_mfa(v_op);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nDono do SaaS sem sessão de suporte NÃO redefine o MFA do cliente: ' || CASE WHEN v_ok AND EXISTS (SELECT 1 FROM auth.mfa_factors WHERE user_id = v_op) THEN 'OK' ELSE 'FALHA' END;
  -- com sessão de suporte vigente: redefine e a trilha cai no tenant DA PESSOA, não no do dono
  INSERT INTO saas_suporte_sessoes (admin_id, tenant_id, motivo, expira_em) VALUES (v_super, v_t_qa, 'ZZ07 teste', now() + interval '10 minutes');
  SET LOCAL ROLE authenticated;
  PERFORM admin_redefinir_mfa(v_op);
  RESET ROLE;
  SELECT count(*) INTO v_n FROM audit_logs WHERE action = 'MFA_REDEFINIDO' AND entity_id = v_op AND user_id = v_super AND tenant_id = v_t_qa AND created_at >= now() - interval '1 minute';
  v_res := v_res || E'\nDono do SaaS redefine o MFA do cliente e a trilha cai no tenant dele: ' || CASE WHEN v_n = 1 AND NOT EXISTS (SELECT 1 FROM auth.mfa_factors WHERE user_id = v_op) THEN 'OK' ELSE 'FALHA ' || v_n END;

  ------------------------------------------------ política de senha, sessões
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_apr, 'role', 'authenticated', 'aal', 'aal1')::text, true);
  SET LOCAL ROLE authenticated;
  v_j := politica_senha_do_meu_tenant();
  SELECT count(*) INTO v_n FROM minhas_sessoes();
  PERFORM encerrar_outras_sessoes();
  RESET ROLE;
  v_res := v_res || E'\nPolítica de senha devolve as 3 chaves: ' || CASE WHEN v_j ?& ARRAY['min_8_chars','special_chars','num_letters'] THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nSessões e encerrar outras rodam sem erro: OK';

  RAISE EXCEPTION E'RELATÓRIO PCT-07:%', v_res;
END;
$cenario$;
