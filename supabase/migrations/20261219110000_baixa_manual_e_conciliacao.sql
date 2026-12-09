-- PCT-01 (complemento) · "Marcar como pago" manual passa pela MESMA regra do webhook + conciliação para o dono.
--
-- 1) fn_saas_baixar_fatura_manual: só SAAS_ADMIN. Aplica plano pendente, validade, reativação e auditoria
--    exatamente como um pagamento confirmado pelo gateway (antes o painel só mudava o status da fatura).
-- 2) saas_webhook_events legível pelo SAAS_ADMIN (tela "Pagamentos não reconhecidos"); ninguém mais.
-- Idempotente: pode rodar de novo.

CREATE OR REPLACE FUNCTION public.fn_saas_baixar_fatura_manual(p_invoice_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
  v_inv public.saas_invoices%ROWTYPE;
  v_r   jsonb;
BEGIN
  IF NOT auth_helpers.is_saas_admin() THEN
    RAISE EXCEPTION 'Somente a administração da plataforma pode dar baixa manual em fatura.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_inv FROM public.saas_invoices WHERE id = p_invoice_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fatura não encontrada.';
  END IF;
  IF v_inv.status IN ('pago', 'estornado') THEN
    RETURN jsonb_build_object('status', 'ja_pago', 'invoice_id', v_inv.id, 'tenant_id', v_inv.tenant_id);
  END IF;

  -- Mesmo caminho do webhook (idempotência, trava, plano, validade, auditoria). A fatura é achada pela referência.
  v_r := public.fn_saas_processar_evento(
    'manual', 'manual:' || p_invoice_id::text, 'pago', ARRAY[]::text[], NULL, NULL,
    p_invoice_id::text, NULL, v_inv.amount,
    jsonb_build_object('origem', 'baixa_manual', 'admin_id', auth.uid())
  );

  UPDATE public.saas_audit_logs
     SET admin_id = auth.uid()
   WHERE target_tenant_id = v_inv.tenant_id
     AND details->>'event_id' = 'manual:' || p_invoice_id::text;
  RETURN v_r;
END;
$fn$;

REVOKE ALL ON FUNCTION public.fn_saas_baixar_fatura_manual(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_saas_baixar_fatura_manual(uuid) TO authenticated, service_role;

-- Conciliação: eventos de pagamento que não acharam fatura. Só o SAAS_ADMIN lê.
GRANT SELECT ON public.saas_webhook_events TO authenticated;
DROP POLICY IF EXISTS saas_webhook_events_saas_admin ON public.saas_webhook_events;
CREATE POLICY saas_webhook_events_saas_admin ON public.saas_webhook_events
  FOR SELECT TO authenticated USING (auth_helpers.is_saas_admin());
