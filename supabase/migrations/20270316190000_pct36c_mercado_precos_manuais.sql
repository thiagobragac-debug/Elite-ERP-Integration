-- PCT-36c (MER-08): precos que o proprio cliente digita para produtos sem coleta automatica (vaca gorda, boi magro,
-- farelo de soja, dolar). Tabela nova e independente: nao mexe em market_quotes, mercado_cotacoes_cliente nem na lista
-- de indicadores dos alertas. Mesmas travas das demais tabelas do Mercado (tenant, permissao, fazenda, suporte).
CREATE TABLE IF NOT EXISTS public.mercado_precos_manuais (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id  uuid REFERENCES public.fazendas(id) ON DELETE CASCADE,   -- nulo = vale para todas as fazendas
    produto     text NOT NULL,
    date        date NOT NULL,
    value       numeric(12, 2) NOT NULL CHECK (value > 0),
    created_by  uuid DEFAULT auth.uid(),
    created_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT mercado_precos_manuais_produto CHECK (produto IN ('vaca_gorda', 'boi_magro', 'farelo_soja', 'dolar')),
    CONSTRAINT mercado_precos_manuais_unico UNIQUE NULLS NOT DISTINCT (tenant_id, produto, date, fazenda_id)
);
CREATE INDEX IF NOT EXISTS idx_mercado_precos_manuais ON public.mercado_precos_manuais (tenant_id, produto, date DESC);
ALTER TABLE public.mercado_precos_manuais ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS mercado_precos_manuais_select ON public.mercado_precos_manuais;
CREATE POLICY mercado_precos_manuais_select ON public.mercado_precos_manuais FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS mercado_precos_manuais_insert ON public.mercado_precos_manuais;
CREATE POLICY mercado_precos_manuais_insert ON public.mercado_precos_manuais FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('mercado', 'write')));
DROP POLICY IF EXISTS mercado_precos_manuais_delete ON public.mercado_precos_manuais;
CREATE POLICY mercado_precos_manuais_delete ON public.mercado_precos_manuais FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('mercado', 'delete')));
DROP POLICY IF EXISTS restricao_fazenda ON public.mercado_precos_manuais;
CREATE POLICY restricao_fazenda ON public.mercado_precos_manuais AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    WITH CHECK (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.mercado_precos_manuais;
CREATE POLICY suporte_restringe_super_admin ON public.mercado_precos_manuais AS RESTRICTIVE FOR ALL TO authenticated
    USING (NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
    WITH CHECK (NOT (SELECT auth_helpers.is_saas_admin()) OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
           OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));
REVOKE ALL ON public.mercado_precos_manuais FROM PUBLIC, anon;
GRANT SELECT, INSERT, DELETE ON public.mercado_precos_manuais TO authenticated;
GRANT ALL ON public.mercado_precos_manuais TO service_role;
DROP TRIGGER IF EXISTS tr_audit_elite ON public.mercado_precos_manuais;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.mercado_precos_manuais
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- fazenda e data validas e sem futuro
CREATE OR REPLACE FUNCTION public.fn_mercado_preco_manual_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.date > (timezone('America/Sao_Paulo', now()))::date THEN
        RAISE EXCEPTION 'A data do preço está no futuro.' USING ERRCODE = '22023';
    END IF;
    IF NEW.fazenda_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = NEW.fazenda_id AND f.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_mercado_preco_manual_valida ON public.mercado_precos_manuais;
CREATE TRIGGER tg_mercado_preco_manual_valida BEFORE INSERT ON public.mercado_precos_manuais
    FOR EACH ROW EXECUTE FUNCTION public.fn_mercado_preco_manual_valida();
