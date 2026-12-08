-- Ofertas de compra por praça/frigorífico, lançadas à mão pela equipe (não há fonte automática).
-- Servem para comparar o que o mercado local paga com o indicador CEPEA no Intelligence Hub.

CREATE TABLE IF NOT EXISTS public.market_ofertas (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    comprador      text NOT NULL,                          -- frigorífico, comprador ou praça
    praca          text,                                   -- cidade/região (opcional)
    categoria      text NOT NULL DEFAULT 'BOI_GORDO',
    preco          numeric(12, 2) NOT NULL,
    unidade        text NOT NULL DEFAULT 'R$/@',
    prazo_dias     integer NOT NULL DEFAULT 0,             -- prazo de pagamento
    data_oferta    date NOT NULL DEFAULT current_date,
    validade       date,                                   -- até quando vale a oferta
    observacao     text,
    created_by     uuid DEFAULT auth.uid(),
    created_at     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT market_ofertas_preco_positivo CHECK (preco > 0),
    CONSTRAINT market_ofertas_prazo_valido CHECK (prazo_dias >= 0 AND prazo_dias <= 365),
    CONSTRAINT market_ofertas_categoria_valida CHECK (categoria IN ('BOI_GORDO', 'VACA_GORDA', 'NOVILHA', 'BEZERRO', 'MILHO')),
    CONSTRAINT market_ofertas_unidade_valida CHECK (unidade IN ('R$/@', 'R$/cab.', 'R$/saca')),
    CONSTRAINT market_ofertas_validade_valida CHECK (validade IS NULL OR validade >= data_oferta)
);

CREATE INDEX IF NOT EXISTS market_ofertas_tenant_data_idx
    ON public.market_ofertas (tenant_id, data_oferta DESC);

ALTER TABLE public.market_ofertas ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS market_ofertas_tenant ON public.market_ofertas;
CREATE POLICY market_ofertas_tenant ON public.market_ofertas
    FOR ALL TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant())
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant());

REVOKE ALL ON public.market_ofertas FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.market_ofertas TO authenticated;
