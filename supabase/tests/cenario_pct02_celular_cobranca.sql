-- Cenário PCT-02 · celular de cobrança (o Asaas exige para estornar). Não deixa nada no banco.
-- Ensaio ANTES de aplicar:
--   (echo BEGIN; cat supabase/migrations/20261222200000_pct02_celular_de_cobranca.sql; \
--    cat supabase/tests/cenario_pct02_celular_cobranca.sql; echo ROLLBACK;) > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_t   uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_adm uuid := '0b7047c1-8bd9-49d0-824a-48a3c0ee2f33';  -- ADMIN do tenant "123"
  v_res text := ''; v_ok boolean; v_txt text; v_r jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;

  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('11.222.333/0001-81', NULL, NULL, '{"celular":"123"}'::jsonb); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%celular%'; END;
  v_res := v_res || E'\nCelular curto é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('11.222.333/0001-81', NULL, NULL, '{"celular":"6233334444"}'::jsonb); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%celular%'; END;
  v_res := v_res || E'\nTelefone fixo é recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- só o celular, sem endereço: não cai na validação de endereço incompleto
  v_r := tenant_atualizar_dados_cobranca('11.222.333/0001-81', 'ZZ02 Ltda', NULL, '{"celular":"+55 (62) 99999-8888"}'::jsonb);
  v_res := v_res || E'\nCelular sozinho é aceito (com +55 e máscara) e devolvido em dígitos: ' || CASE WHEN v_r ->> 'celular' = '62999998888' AND v_r -> 'endereco' = 'null'::jsonb THEN 'OK' ELSE 'FALHA ' || v_r::text END;
  RESET ROLE;
  SELECT settings -> 'cobranca' ->> 'celular' INTO v_txt FROM tenants WHERE id = v_t;
  v_res := v_res || E'\nFica em settings.cobranca.celular: ' || CASE WHEN v_txt = '62999998888' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;
  v_res := v_res || E'\nA auditoria marca que há celular, sem gravar o número: '
        || CASE WHEN EXISTS (SELECT 1 FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'DADOS_COBRANCA_ATUALIZADOS'
                              AND details ->> 'com_celular' = 'true' AND details::text NOT LIKE '%99999%') THEN 'OK' ELSE 'FALHA' END;

  -- celular junto com endereço completo: os dois ficam
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_r := tenant_atualizar_dados_cobranca('11.222.333/0001-81', 'ZZ02 Ltda', NULL,
          '{"celular":"62988887777","cep":"74.000-000","rua":"Rua 1","numero":"10","bairro":"Centro","cidade":"Goiânia","uf":"go"}'::jsonb);
  RESET ROLE;
  v_res := v_res || E'\nCelular e endereço completo ficam juntos: '
        || CASE WHEN v_r ->> 'celular' = '62988887777' AND v_r -> 'endereco' ->> 'uf' = 'GO' AND NOT (v_r -> 'endereco' ? 'celular') THEN 'OK' ELSE 'FALHA ' || v_r::text END;

  -- endereço incompleto continua recusado mesmo com celular
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  SET LOCAL ROLE authenticated;
  v_ok := false;
  BEGIN PERFORM tenant_atualizar_dados_cobranca('11.222.333/0001-81', NULL, NULL, '{"celular":"62988887777","cep":"74000000"}'::jsonb); EXCEPTION WHEN OTHERS THEN v_ok := SQLERRM ILIKE '%Endereço incompleto%'; END;
  v_res := v_res || E'\nEndereço incompleto continua recusado: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- sem celular o comportamento antigo vale (celular some)
  v_r := tenant_atualizar_dados_cobranca('11.222.333/0001-81', 'ZZ02 Ltda', NULL, NULL);
  RESET ROLE;
  v_res := v_res || E'\nSem celular informado, o cadastro fica sem celular (comportamento anterior): ' || CASE WHEN v_r -> 'celular' = 'null'::jsonb THEN 'OK' ELSE 'FALHA ' || v_r::text END;

  v_res := v_res || E'\n\nFALHAS: ' || (length(v_res) - length(replace(v_res, ': FALHA', ''))) / length(': FALHA');
  RAISE EXCEPTION E'RELATÓRIO PCT-02 celular de cobrança:%', v_res;
END
$cenario$;
