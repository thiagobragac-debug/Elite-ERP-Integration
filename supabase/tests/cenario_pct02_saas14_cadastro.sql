-- Cenário PCT-02 · SAAS-14 (cadastro grava os dados de cobrança; CPF/CNPJ validado no banco). Não deixa nada no banco.
-- Ensaio ANTES de aplicar (a migration entra na mesma transação e é desfeita):
--   (echo BEGIN; cat supabase/migrations/20261222150000_pct02_cadastro_e_dados_de_cobranca.sql; \
--    cat supabase/tests/cenario_pct02_saas14_cadastro.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_t      uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_adm    uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_outro  uuid;
  v_u1 uuid := gen_random_uuid(); v_u2 uuid := gen_random_uuid(); v_u3 uuid := gen_random_uuid();
  v_res text := ''; v_ok boolean; v_txt text; v_n int; v_r jsonb; v_tt record;
BEGIN
  ------------------------------------------------ dígito verificador
  v_res := v_res || E'\nCPF válido passa (com e sem máscara): '
        || CASE WHEN fn_documento_valido('529.982.247-25') AND fn_documento_valido('52998224725') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nCPF com dígito errado, repetido ou curto é recusado: '
        || CASE WHEN NOT fn_documento_valido('529.982.247-26') AND NOT fn_documento_valido('11111111111')
                 AND NOT fn_documento_valido('123') AND NOT fn_documento_valido(NULL) AND NOT fn_documento_valido('') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nCNPJ válido passa: ' || CASE WHEN fn_documento_valido('11.222.333/0001-81') THEN 'OK' ELSE 'FALHA' END;
  v_res := v_res || E'\nCNPJ com dígito errado ou repetido é recusado: '
        || CASE WHEN NOT fn_documento_valido('11.222.333/0001-82') AND NOT fn_documento_valido('00000000000000') THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ cadastro novo
  INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    VALUES (v_u1, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.cad1@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb),
           (v_u2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.cad2@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb),
           (v_u3, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'zz02.cad3@example.com', 'x', now(), now(), now(), '{}'::jsonb, '{}'::jsonb);
  DELETE FROM profiles WHERE id IN (v_u1, v_u2, v_u3);
  PERFORM set_config('request.jwt.claims', '{"role":"service_role"}', true);   -- o cadastro só aceita o serviço ou o próprio usuário
  PERFORM register_new_tenant(v_u1, 'zz02.cad1@example.com', 'ZZ02 Um', 'ZZ02 Fazenda Um', NULL, '529.982.247-25', '(11) 91234-5678', 'Goiânia', 'go');
  SELECT t.* INTO v_tt FROM tenants t JOIN profiles p ON p.tenant_id = t.id WHERE p.id = v_u1;
  v_res := v_res || E'\nO cadastro grava o e-mail da empresa: ' || CASE WHEN v_tt.email = 'zz02.cad1@example.com' THEN 'OK' ELSE 'FALHA ' || coalesce(v_tt.email, 'NULL') END;
  v_res := v_res || E'\nO cadastro grava o CPF informado (só dígitos) quando é válido: ' || CASE WHEN v_tt.document = '52998224725' THEN 'OK' ELSE 'FALHA ' || coalesce(v_tt.document, 'NULL') END;
  SELECT u.telefone || '|' || u.estado INTO v_txt FROM unidades u WHERE u.tenant_id = v_tt.id LIMIT 1;
  v_res := v_res || E'\nWhatsApp e UF vão para a matriz (UF em maiúsculas): ' || CASE WHEN v_txt = '(11) 91234-5678|GO' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;
  v_res := v_res || E'\nCadastro nasce em teste grátis com fim do teste gravado: '
        || CASE WHEN v_tt.plano ILIKE '%trial%' AND v_tt.trial_ends_at IS NOT NULL AND v_tt.status = 'ativo' THEN 'OK' ELSE 'FALHA' END;

  PERFORM register_new_tenant(v_u2, 'zz02.cad2@example.com', 'ZZ02 Dois', 'ZZ02 Fazenda Dois', NULL, '123.456.789-00', NULL, NULL, NULL);
  SELECT t.* INTO v_tt FROM tenants t JOIN profiles p ON p.tenant_id = t.id WHERE p.id = v_u2;
  v_res := v_res || E'\nDocumento inválido no cadastro não é gravado (a empresa nasce sem CPF/CNPJ, sem erro): '
        || CASE WHEN v_tt.document IS NULL AND v_tt.email = 'zz02.cad2@example.com' THEN 'OK' ELSE 'FALHA ' || coalesce(v_tt.document, 'NULL') END;

  v_ok := false;
  BEGIN PERFORM register_new_tenant(v_u3, 'zz02.cad3@example.com', 'ZZ02 Tres', 'ZZ02 Fazenda Tres', NULL, NULL, '123', NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%WhatsApp%'; END;
  v_res := v_res || E'\nWhatsApp sem DDD é recusado no servidor: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM register_new_tenant(v_u3, 'zz02.cad3@example.com', 'ZZ02 Tres', 'ZZ02 Fazenda Tres', NULL, NULL, NULL, NULL, 'Goias');
  EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%UF%'; END;
  v_res := v_res || E'\nUF que não tem 2 letras é recusada no servidor: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  SELECT count(*) INTO v_n FROM profiles WHERE id = v_u3;
  v_res := v_res || E'\nCadastro recusado não deixa empresa nem perfil pela metade: ' || CASE WHEN v_n = 0 THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM register_new_tenant(v_u1, 'zz02.cad1@example.com', 'ZZ02 Um', 'Outra', NULL, NULL, NULL, NULL, NULL);
  EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  v_res := v_res || E'\nQuem já tem empresa não cria outra (regra anterior continua): ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  ------------------------------------------------ dados de cobrança do cliente
  UPDATE tenants SET document = NULL WHERE id = v_t;
  SELECT id INTO v_outro FROM tenants WHERE id <> v_t AND NOT coalesce(is_demo, false) LIMIT 1;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('111.111.111-11'); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%CPF ou CNPJ válido%'; END;
  v_res := v_res || E'\nCPF inválido é recusado ao salvar os dados de cobrança: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('11.222.333/0001-81', 'ZZ02 Ltda', 'sem-arroba'); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%e-mail%'; END;
  v_res := v_res || E'\nE-mail financeiro inválido é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('11.222.333/0001-81', 'ZZ02 Ltda', NULL, '{"cep":"74000000","rua":"Rua 1"}'::jsonb); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%Endereço incompleto%'; END;
  v_res := v_res || E'\nEndereço incompleto é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_r := tenant_atualizar_dados_cobranca('11.222.333/0001-81', '  ZZ02 Agro Ltda ', 'Financeiro@Zz02.com ',
          '{"cep":"74.000-000","rua":"Rua das Flores","numero":"100","bairro":"Centro","cidade":"Goiânia","uf":"go"}'::jsonb);
  RESET ROLE;
  SELECT document, email, settings -> 'cobranca' INTO v_tt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nCNPJ válido é gravado só com dígitos: ' || CASE WHEN v_tt.document = '11222333000181' THEN 'OK' ELSE 'FALHA ' || coalesce(v_tt.document, 'NULL') END;
  v_res := v_res || E'\nE-mail financeiro é normalizado: ' || CASE WHEN v_tt.email = 'financeiro@zz02.com' THEN 'OK' ELSE 'FALHA ' || coalesce(v_tt.email, 'NULL') END;
  SELECT settings -> 'cobranca' ->> 'razao_social' || '|' || (settings -> 'cobranca' -> 'endereco' ->> 'cep') || '|' || (settings -> 'cobranca' -> 'endereco' ->> 'uf') INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nRazão social e endereço ficam em settings.cobranca (CEP em dígitos, UF em maiúsculas): ' || CASE WHEN v_txt = 'ZZ02 Agro Ltda|74000000|GO' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;
  v_res := v_res || E'\nA auditoria registra a alteração sem o documento inteiro: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'DADOS_COBRANCA_ATUALIZADOS'
                              AND details ->> 'documento_final' = '81' AND details ->> 'tipo' = 'CNPJ' AND details::text NOT LIKE '%11222333%') THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('529.982.247-25', NULL, NULL, NULL, v_outro); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nAdmin de um cliente não mexe nos dados de cobrança de outro: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  PERFORM set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  SET LOCAL ROLE anon;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('529.982.247-25'); EXCEPTION WHEN insufficient_privilege THEN v_ok := true; END;
  RESET ROLE;
  v_res := v_res || E'\nVisitante sem login não chama a função: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATORIO:%', v_res;
END
$cenario$;
