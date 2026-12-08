-- =============================================================================
-- Vendas: hedge vinculado ao contrato - 2026-12-12
-- Registro (controle interno) das operacoes de protecao de preco feitas para um contrato
-- de venda: futuro B3, NDF, opcao, termo. NAO envia ordem a bolsa nem corretora.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.contratos_hedge (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         uuid NOT NULL,
    contrato_id       uuid NOT NULL REFERENCES public.contratos(id) ON DELETE CASCADE,
    instrumento       text NOT NULL CHECK (instrumento IN ('FUTURO_B3', 'NDF', 'OPCAO_PUT', 'TERMO', 'OUTRO')),
    vencimento        date NOT NULL,
    quantidade_arroba numeric NOT NULL CHECK (quantidade_arroba > 0),
    preco_travado     numeric NOT NULL CHECK (preco_travado > 0),
    corretora         text,
    ativo_referencia  text,
    status            text NOT NULL DEFAULT 'ABERTA' CHECK (status IN ('ABERTA', 'ENCERRADA')),
    preco_encerramento numeric CHECK (preco_encerramento IS NULL OR preco_encerramento > 0),
    encerrada_em      date,
    observacao        text,
    created_by        uuid DEFAULT auth.uid(),
    created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_contratos_hedge_contrato ON public.contratos_hedge (contrato_id);
CREATE INDEX IF NOT EXISTS idx_contratos_hedge_tenant ON public.contratos_hedge (tenant_id, status, vencimento);

ALTER TABLE public.contratos_hedge ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='contratos_hedge' LOOP
        EXECUTE format('DROP POLICY %I ON public.contratos_hedge', pol.policyname);
    END LOOP;
    CREATE POLICY contratos_hedge_select ON public.contratos_hedge FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
    CREATE POLICY contratos_hedge_insert ON public.contratos_hedge FOR INSERT TO authenticated
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_hedge_update ON public.contratos_hedge FOR UPDATE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')))
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_hedge_delete ON public.contratos_hedge FOR DELETE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','delete')));
END
$mig$;

-- Contrato sem aprovacao tambem nao recebe hedge.
CREATE OR REPLACE FUNCTION public.trg_exige_contrato_aprovado()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE v_aprov text;
BEGIN
    IF NEW.contrato_id IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT aprovacao INTO v_aprov FROM public.contratos WHERE id = NEW.contrato_id;
    IF v_aprov IS NOT NULL AND v_aprov <> 'APROVADO' THEN
        RAISE EXCEPTION 'O contrato está % e ainda não pode receber %.',
            CASE v_aprov WHEN 'PENDENTE' THEN 'pendente de aprovação' ELSE 'rejeitado' END,
            CASE TG_TABLE_NAME WHEN 'contratos_fixacoes' THEN 'fixações de preço'
                               WHEN 'contratos_cronograma' THEN 'cronograma de recebimento'
                               WHEN 'contratos_barter' THEN 'contrapartida em espécie'
                               WHEN 'contratos_hedge' THEN 'operações de hedge'
                               ELSE 'notas' END;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_exige_contrato_aprovado ON public.contratos_hedge;
CREATE TRIGGER trg_exige_contrato_aprovado BEFORE INSERT ON public.contratos_hedge
    FOR EACH ROW EXECUTE FUNCTION public.trg_exige_contrato_aprovado();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.contratos_hedge;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.contratos_hedge
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
