-- EST-20: leitura de temperatura por depósito com faixa permitida. (Quarentena de lote não incluída.)

ALTER TABLE public.depositos
    ADD COLUMN IF NOT EXISTS temp_min numeric,
    ADD COLUMN IF NOT EXISTS temp_max numeric;

CREATE TABLE IF NOT EXISTS public.depositos_temperaturas (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id uuid REFERENCES public.fazendas(id),
    deposito_id uuid NOT NULL REFERENCES public.depositos(id) ON DELETE CASCADE,
    temperatura numeric NOT NULL CHECK (temperatura BETWEEN -90 AND 90),
    lida_em timestamptz NOT NULL DEFAULT now(),
    observacao text,
    created_by uuid DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS depositos_temperaturas_dep_idx ON public.depositos_temperaturas (deposito_id, lida_em DESC);
ALTER TABLE public.depositos_temperaturas ENABLE ROW LEVEL SECURITY;

-- leituras são registro de auditoria: só se inclui e consulta
CREATE POLICY depositos_temperaturas_select ON public.depositos_temperaturas FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('logistica', 'read'));
CREATE POLICY depositos_temperaturas_insert ON public.depositos_temperaturas FOR INSERT TO authenticated
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('logistica', 'write')
        AND EXISTS (SELECT 1 FROM public.depositos d WHERE d.id = deposito_id AND d.tenant_id = depositos_temperaturas.tenant_id));
CREATE POLICY restricao_fazenda ON public.depositos_temperaturas AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
        OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
REVOKE ALL ON public.depositos_temperaturas FROM anon;
GRANT SELECT, INSERT ON public.depositos_temperaturas TO authenticated;
