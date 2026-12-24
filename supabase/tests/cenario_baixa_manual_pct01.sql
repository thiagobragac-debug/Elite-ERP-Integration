-- Cenário PCT-01 (complemento): "Marcar como pago" manual usa a regra do webhook. Termina em RAISE (rollback).
-- Rodar concatenado às migrations se ainda não aplicadas:
--   cat supabase/migrations/20261219100000_*.sql supabase/migrations/20261219110000_*.sql supabase/tests/cenario_baixa_manual_pct01.sql > /tmp/t.sql
--   npx supabase db query --linked -f /tmp/t.sql
DO $cenario$
DECLARE
  v_t   uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_adm uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';  -- SAAS_ADMIN
  v_rec uuid := '96a3e06f-fcf0-4805-a09c-4ef6e280fb42';
  i1 uuid := gen_random_uuid(); i2 uuid := gen_random_uuid();
  v_res text := ''; r jsonb; v_plano text; v_valid timestamptz; v_n int; v_status text;
BEGIN
  UPDATE tenants SET plano = 'Plano Cria', plano_pendente = 'Plano Recria', valid_until = NULL, status = 'pendente' WHERE id = v_t;
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, kind, target_plan_id)
    VALUES (i1, v_t, 'Plano Recria', 397, 'pendente', CURRENT_DATE, 'manual', 'troca_plano', v_rec);

  -- Quem não é SAAS_ADMIN é recusado
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  BEGIN PERFORM fn_saas_baixar_fatura_manual(i1); v_res := v_res || E'\nbaixa manual por não-admin recusada: FALHA';
  EXCEPTION WHEN OTHERS THEN v_res := v_res || E'\nbaixa manual por não-admin recusada: ' || CASE WHEN SQLSTATE = '42501' THEN 'OK' ELSE 'FALHA ' || SQLERRM END; END;

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_adm, 'role', 'authenticated', 'aal', 'aal2')::text, true);
  r := fn_saas_baixar_fatura_manual(i1);
  SELECT plano, valid_until INTO v_plano, v_valid FROM tenants WHERE id = v_t;
  SELECT status INTO v_status FROM saas_invoices WHERE id = i1;
  v_res := v_res || E'\nbaixa manual: fatura paga, plano vira Recria, validade +1 mês, tenant Ativo: ' ||
    CASE WHEN v_status = 'pago' AND v_plano = 'Plano Recria' AND v_valid > now() + interval '27 days'
              AND (SELECT status FROM tenants WHERE id = v_t) = 'Ativo' THEN 'OK' ELSE 'FALHA ' || v_status || '/' || v_plano || '/' || r::text END;
  SELECT count(*) INTO v_n FROM saas_audit_logs WHERE target_tenant_id = v_t AND action_type = 'INVOICE_PAID' AND admin_id = v_adm;
  v_res := v_res || E'\nbaixa manual grava auditoria com o admin: ' || CASE WHEN v_n = 1 THEN 'OK' ELSE 'FALHA ' || v_n END;

  -- Segunda vez: não avança de novo
  r := fn_saas_baixar_fatura_manual(i1);
  v_res := v_res || E'\nbaixa manual repetida: ja_pago e validade igual: ' ||
    CASE WHEN r->>'status' = 'ja_pago' AND (SELECT valid_until FROM tenants WHERE id = v_t) = v_valid THEN 'OK' ELSE 'FALHA ' || r::text END;

  -- Cobrança avulsa (manual) dá baixa sem estender a validade
  INSERT INTO saas_invoices (id, tenant_id, plan_name, amount, status, due_date, gateway, kind)
    VALUES (i2, v_t, 'Treinamento', 300, 'pendente', CURRENT_DATE, 'manual', 'manual');
  PERFORM fn_saas_baixar_fatura_manual(i2);
  v_res := v_res || E'\nbaixa manual de cobrança avulsa não estende a validade: ' ||
    CASE WHEN (SELECT status FROM saas_invoices WHERE id = i2) = 'pago' AND (SELECT valid_until FROM tenants WHERE id = v_t) = v_valid THEN 'OK' ELSE 'FALHA' END;

  RAISE EXCEPTION E'RESULTADO BAIXA MANUAL:%', v_res;
END
$cenario$;
