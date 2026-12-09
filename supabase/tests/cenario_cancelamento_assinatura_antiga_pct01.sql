-- Cenário PCT-01: cancelamento da assinatura ANTIGA (troca de plano) não marca o tenant; o da vigente marca.
-- Termina em RAISE (rollback). Rodar concatenado à migration 20261219130000 se ainda não aplicada.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_res text := ''; r jsonb; v_flag text;
BEGIN
  UPDATE tenants SET settings = '{}'::jsonb,
         gateway_ids = jsonb_build_object('pagarme', jsonb_build_object('customerId', 'cus_T'),
                         'assinatura', jsonb_build_object('gateway', 'pagarme', 'subscriptionId', 'sub_NOVA', 'forma', 'cartao'))
   WHERE id = v_t;

  r := fn_saas_processar_evento('pagarme', 'subscription.canceled:sub_ANTIGA', 'assinatura_cancelada', ARRAY[]::text[],
                                'sub_ANTIGA', 'cus_T', NULL, NULL, NULL, '{}'::jsonb);
  SELECT settings->>'assinatura_cancelada_em' INTO v_flag FROM tenants WHERE id = v_t;
  v_res := v_res || E'\ncancelamento da assinatura antiga é ignorado: ' ||
    CASE WHEN r->>'status' = 'assinatura_antiga' AND v_flag IS NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  r := fn_saas_processar_evento('pagarme', 'subscription.canceled:sub_NOVA', 'assinatura_cancelada', ARRAY[]::text[],
                                'sub_NOVA', 'cus_T', NULL, NULL, NULL, '{}'::jsonb);
  SELECT settings->>'assinatura_cancelada_em' INTO v_flag FROM tenants WHERE id = v_t;
  v_res := v_res || E'\ncancelamento da assinatura vigente marca o tenant: ' ||
    CASE WHEN r->>'status' = 'assinatura_cancelada' AND v_flag IS NOT NULL THEN 'OK' ELSE 'FALHA ' || r::text END;

  RAISE EXCEPTION 'CENARIO_OK%', v_res;
END
$cenario$;
