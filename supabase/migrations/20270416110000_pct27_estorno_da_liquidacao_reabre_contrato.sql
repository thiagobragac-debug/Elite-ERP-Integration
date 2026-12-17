-- PCT-27 (achado da validação ao vivo): estornar a baixa do título "Liquidação antecipada" deixava
-- um contas a pagar PENDENTE dentro de contrato já LIQUIDADO, sem como cancelá-lo.
-- Agora o estorno desfaz a liquidação inteira: cancela o título de liquidação, reabre as parcelas
-- que a liquidação cancelou e volta o contrato para ATIVO. A baixa e o estorno continuam no extrato.
CREATE OR REPLACE FUNCTION public.tr_financiamento_estorno_liquidacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    f record;
BEGIN
    IF NEW.financiamento_id IS NULL
       OR upper(COALESCE(OLD.status, '')) <> 'PAGO' OR upper(COALESCE(NEW.status, '')) <> 'PENDENTE'
       OR NEW.descricao NOT LIKE 'Liquidação antecipada — %' THEN
        RETURN NEW;
    END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = NEW.financiamento_id AND tenant_id = NEW.tenant_id FOR UPDATE;
    IF NOT FOUND OR f.status <> 'LIQUIDADO' THEN RETURN NEW; END IF;

    PERFORM set_config('app.origem_titulo', '1', true);
    UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE id = NEW.id;
    -- parcelas que a liquidação cancelou (num contrato liquidado só ela cancela parcela)
    UPDATE public.contas_pagar SET status = 'PENDENTE'
     WHERE financiamento_id = f.id AND tenant_id = f.tenant_id AND id <> NEW.id
       AND upper(COALESCE(status, '')) = 'CANCELADO' AND descricao NOT LIKE 'Liquidação antecipada — %';
    PERFORM set_config('app.origem_titulo', '', true);
    UPDATE public.financiamentos SET status = 'ATIVO', liquidado_em = NULL, liquidado_valor = NULL WHERE id = f.id;
    RETURN NULL;
END $function$;

REVOKE ALL ON FUNCTION public.tr_financiamento_estorno_liquidacao() FROM PUBLIC, anon;

DROP TRIGGER IF EXISTS tr_financiamento_estorno_liquidacao ON public.contas_pagar;
CREATE TRIGGER tr_financiamento_estorno_liquidacao AFTER UPDATE OF status ON public.contas_pagar
    FOR EACH ROW WHEN (OLD.financiamento_id IS NOT NULL AND OLD.status IS DISTINCT FROM NEW.status)
    EXECUTE FUNCTION public.tr_financiamento_estorno_liquidacao();
