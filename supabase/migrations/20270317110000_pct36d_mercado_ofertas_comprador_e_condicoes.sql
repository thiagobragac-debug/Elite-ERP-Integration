-- PCT-36c (MER-11): oferta ligada ao cadastro de parceiros e com as condições que mudam o valor do preço:
-- padrão do animal, preço com ou sem a contribuição sobre a comercialização (retenção), distância até o frigorífico
-- e escala de abate (dias de espera). Só colunas novas e uma trava de cliente; não recria nenhuma função viva.
-- O comprador continua em texto (obrigatório) mesmo com parceiro: o nome digitado fica no histórico se o cadastro mudar.
ALTER TABLE public.market_ofertas
    ADD COLUMN IF NOT EXISTS parceiro_id uuid REFERENCES public.parceiros(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS padrao text,
    ADD COLUMN IF NOT EXISTS livre_de_retencao boolean NOT NULL DEFAULT true,
    ADD COLUMN IF NOT EXISTS distancia_km numeric(8, 1),
    ADD COLUMN IF NOT EXISTS escala_dias integer;
ALTER TABLE public.market_ofertas DROP CONSTRAINT IF EXISTS market_ofertas_padrao_valido;
ALTER TABLE public.market_ofertas ADD CONSTRAINT market_ofertas_padrao_valido
    CHECK (padrao IS NULL OR padrao IN ('COMUM', 'CHINA', 'OUTRO'));
ALTER TABLE public.market_ofertas DROP CONSTRAINT IF EXISTS market_ofertas_distancia_valida;
ALTER TABLE public.market_ofertas ADD CONSTRAINT market_ofertas_distancia_valida
    CHECK (distancia_km IS NULL OR (distancia_km >= 0 AND distancia_km <= 5000));
ALTER TABLE public.market_ofertas DROP CONSTRAINT IF EXISTS market_ofertas_escala_valida;
ALTER TABLE public.market_ofertas ADD CONSTRAINT market_ofertas_escala_valida
    CHECK (escala_dias IS NULL OR (escala_dias >= 0 AND escala_dias <= 180));
CREATE INDEX IF NOT EXISTS market_ofertas_parceiro_idx ON public.market_ofertas (tenant_id, parceiro_id) WHERE parceiro_id IS NOT NULL;

-- o parceiro precisa ser do mesmo cliente da oferta (a chave estrangeira sozinha deixaria apontar para outro cliente)
CREATE OR REPLACE FUNCTION public.fn_market_oferta_parceiro_do_cliente()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.parceiro_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.parceiros p WHERE p.id = NEW.parceiro_id AND p.tenant_id = NEW.tenant_id
    ) THEN
        RAISE EXCEPTION 'O comprador escolhido não pertence a este cliente.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_market_oferta_parceiro_do_cliente ON public.market_ofertas;
CREATE TRIGGER tg_market_oferta_parceiro_do_cliente BEFORE INSERT OR UPDATE OF parceiro_id, tenant_id ON public.market_ofertas
    FOR EACH ROW EXECUTE FUNCTION public.fn_market_oferta_parceiro_do_cliente();
