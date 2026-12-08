-- A baixa respeita o fechamento de período pela DATA DA BAIXA (antes só o vencimento do título era
-- conferido, então dava para pagar/estornar dentro de um mês já fechado). Vale para baixa,
-- conciliação, estorno e ajuste de saldo, pois todos gravam em movimentos_bancarios.
-- (A alçada de aprovação já é imposta no servidor por gatilho existente: título pendente ou
--  recusado na fila não é baixado — conferido em rollback.)

CREATE OR REPLACE FUNCTION public.fn_movimento_bancario_regras() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_status text;
    v_bloq   date;
BEGIN
    SELECT p.status, p.data_bloqueio_automatico INTO v_status, v_bloq
      FROM public.periodos_contabeis p
     WHERE p.tenant_id = NEW.tenant_id AND p.fazenda_id IS NULL
       AND p.ano = extract(year FROM NEW.data)::int AND p.mes = extract(month FROM NEW.data)::int
     LIMIT 1;
    IF v_status = 'FECHADO' THEN
        RAISE EXCEPTION 'PERIOD_CLOSED' USING ERRCODE = '22023';
    END IF;
    IF v_bloq IS NOT NULL AND (now() AT TIME ZONE 'America/Sao_Paulo')::date >= v_bloq THEN
        RAISE EXCEPTION 'AUTO_LOCKED' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_movimento_bancario_regras ON public.movimentos_bancarios;
CREATE TRIGGER trg_movimento_bancario_regras BEFORE INSERT ON public.movimentos_bancarios
    FOR EACH ROW EXECUTE FUNCTION public.fn_movimento_bancario_regras();
