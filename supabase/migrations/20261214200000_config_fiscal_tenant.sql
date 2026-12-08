-- =============================================================================
-- Configuracao fiscal por tenant - 2026-12-14
-- Cada empresa informa o que vale para ela (NENHUM percentual fixo no sistema: quem informa
-- e o cliente/contador). Valores nulos = "nao informado": telas pedem preenchimento manual.
--   * perfil: tipo de pessoa, regime, se usa LCDPR, contador;
--   * Funrural/RAT/SENAR na compra de produtor rural PF e Funrural na venda;
--   * adiantamentos: como entram no LCDPR e se abatem do limite de credito do cliente.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
-- =============================================================================
CREATE TABLE IF NOT EXISTS public.tenant_config_fiscal (
    tenant_id                     uuid PRIMARY KEY REFERENCES public.tenants(id) ON DELETE CASCADE,
    id                            uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE, -- exigido pelo gatilho de auditoria
    tipo_pessoa                   text CHECK (tipo_pessoa IN ('PF', 'PJ')),
    regime_tributario             text CHECK (regime_tributario IN ('simples', 'presumido', 'real')),
    usa_lcdpr                     boolean NOT NULL DEFAULT false,
    funrural_retem_compra         boolean NOT NULL DEFAULT true,
    funrural_aliquota_compra      numeric(7,4) CHECK (funrural_aliquota_compra IS NULL OR (funrural_aliquota_compra >= 0 AND funrural_aliquota_compra <= 100)),
    rat_aliquota_compra           numeric(7,4) CHECK (rat_aliquota_compra IS NULL OR (rat_aliquota_compra >= 0 AND rat_aliquota_compra <= 100)),
    senar_aliquota_compra         numeric(7,4) CHECK (senar_aliquota_compra IS NULL OR (senar_aliquota_compra >= 0 AND senar_aliquota_compra <= 100)),
    funrural_aliquota_venda       numeric(7,4) CHECK (funrural_aliquota_venda IS NULL OR (funrural_aliquota_venda >= 0 AND funrural_aliquota_venda <= 100)),
    adiantamento_lcdpr            text NOT NULL DEFAULT 'DATA_DO_DINHEIRO' CHECK (adiantamento_lcdpr IN ('DATA_DO_DINHEIRO', 'NAO_LANCAR')),
    adiantamento_desconta_limite  boolean NOT NULL DEFAULT true,
    contador_nome                 text,
    contador_email                text,
    observacoes                   text,
    updated_by                    uuid DEFAULT auth.uid(),
    updated_at                    timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.tenant_config_fiscal ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='tenant_config_fiscal' LOOP
        EXECUTE format('DROP POLICY %I ON public.tenant_config_fiscal', pol.policyname);
    END LOOP;
    CREATE POLICY tenant_config_fiscal_select ON public.tenant_config_fiscal FOR SELECT TO authenticated
        USING (auth_helpers.is_saas_admin() OR tenant_id = auth_helpers.get_auth_tenant());
    CREATE POLICY tenant_config_fiscal_insert ON public.tenant_config_fiscal FOR INSERT TO authenticated
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write')));
    CREATE POLICY tenant_config_fiscal_update ON public.tenant_config_fiscal FOR UPDATE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write')))
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write')));
END
$mig$;
GRANT SELECT, INSERT, UPDATE ON public.tenant_config_fiscal TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_tenant_config_fiscal_toca() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'public' AS $$
BEGIN
    NEW.updated_at := now();
    NEW.updated_by := auth.uid();
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_tenant_config_fiscal_toca ON public.tenant_config_fiscal;
CREATE TRIGGER trg_tenant_config_fiscal_toca BEFORE INSERT OR UPDATE ON public.tenant_config_fiscal
    FOR EACH ROW EXECUTE FUNCTION public.fn_tenant_config_fiscal_toca();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.tenant_config_fiscal;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.tenant_config_fiscal
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- O limite de credito respeita a escolha da empresa sobre adiantamentos.
CREATE OR REPLACE FUNCTION public.verificar_credito_cliente(p_cliente uuid, p_valor numeric)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $f$
DECLARE
    v_tenant  uuid := auth_helpers.get_auth_tenant();
    v_limite  numeric;
    v_aberto  numeric;
    v_vencido numeric;
    v_adiant  numeric;
    v_desconta boolean;
BEGIN
    SELECT limite_credito INTO v_limite FROM public.parceiros WHERE id = p_cliente AND tenant_id = v_tenant;
    SELECT COALESCE(SUM(valor_total), 0),
           COALESCE(SUM(valor_total) FILTER (WHERE data_vencimento < CURRENT_DATE), 0)
      INTO v_aberto, v_vencido
      FROM public.contas_receber
     WHERE cliente_id = p_cliente AND status = 'PENDENTE' AND tenant_id = v_tenant;
    SELECT COALESCE(SUM(valor - valor_utilizado), 0) INTO v_adiant
      FROM public.adiantamentos
     WHERE parceiro_id = p_cliente AND tipo = 'CLIENTE' AND status = 'ABERTO' AND tenant_id = v_tenant;
    SELECT COALESCE((SELECT adiantamento_desconta_limite FROM public.tenant_config_fiscal WHERE tenant_id = v_tenant), true)
      INTO v_desconta;
    RETURN jsonb_build_object(
        'limite', v_limite,
        'em_aberto', v_aberto,
        'vencido', v_vencido,
        'adiantamentos', v_adiant,
        'novo', p_valor,
        'excede', v_limite IS NOT NULL
                  AND (CASE WHEN v_desconta THEN GREATEST(v_aberto - v_adiant, 0) ELSE v_aberto END) + COALESCE(p_valor, 0) > v_limite
    );
END
$f$;
GRANT EXECUTE ON FUNCTION public.verificar_credito_cliente(uuid, numeric) TO authenticated;

NOTIFY pgrst, 'reload schema';
