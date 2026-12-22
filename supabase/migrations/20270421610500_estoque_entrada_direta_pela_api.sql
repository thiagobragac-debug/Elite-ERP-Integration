-- EST-15: o limite de entrada manual também vale para gravação direta pela API, onde a observação e a
-- origem são informadas por quem grava (e poderiam imitar um estorno ou uma compra).
CREATE OR REPLACE FUNCTION public.fn_entrada_direta_exige_aprovador()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE v_limite numeric;
BEGIN
    IF current_user NOT IN ('authenticated', 'anon')
       OR COALESCE(current_setting('tauze.entrada_de_documento', true), '') = '1'
       OR upper(btrim(NEW.tipo)) NOT IN ('ENTRADA', 'IN') THEN
        RETURN NEW;
    END IF;
    SELECT COALESCE(CASE WHEN (t.settings ->> 'estoque_entrada_aprovacao_acima_de') ~ '^[0-9]+([.][0-9]+)?$'
                         THEN (t.settings ->> 'estoque_entrada_aprovacao_acima_de')::numeric END, 0)
      INTO v_limite FROM public.tenants t WHERE t.id = NEW.tenant_id;
    IF COALESCE(v_limite, 0) > 0 AND NEW.quantidade * COALESCE(NEW.custo_unitario, 0) > v_limite
       AND NOT public.fn_pode_modulo('logistica', 'approve') THEN
        RAISE EXCEPTION 'ENTRADA_ACIMA_DO_LIMITE: esta entrada precisa de um aprovador do estoque.';
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS a15_entrada_direta_exige_aprovador ON public.movimentacoes_estoque;
CREATE TRIGGER a15_entrada_direta_exige_aprovador BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_entrada_direta_exige_aprovador();
