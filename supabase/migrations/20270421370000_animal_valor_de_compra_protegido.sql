-- BOV-A-10: valor de compra de animal que veio de uma compra não se altera pela ficha (o financeiro e a
-- nota não acompanhariam). Funções do servidor (SECURITY DEFINER) continuam podendo ajustar.
CREATE OR REPLACE FUNCTION public.trg_animal_valor_compra_protegido()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
    IF current_user IN ('authenticated', 'anon')
       AND OLD.lote_compra_id IS NOT NULL
       AND COALESCE(NEW.valor_compra, 0) IS DISTINCT FROM COALESCE(OLD.valor_compra, 0) THEN
        RAISE EXCEPTION 'O valor do animal % veio de uma compra: ajuste pela compra ou pela nota de entrada, não pela ficha.', OLD.brinco
            USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS a02_animal_valor_compra_protegido ON public.animais;
CREATE TRIGGER a02_animal_valor_compra_protegido BEFORE UPDATE OF valor_compra ON public.animais
    FOR EACH ROW EXECUTE FUNCTION public.trg_animal_valor_compra_protegido();
