-- =============================================================================
-- Contratos de venda: aprovação por alçada - 2026-12-12
--
-- Cada empresa define um VALOR DE CORTE (vendas_config.contrato_alcada_valor). Vazio ou zero
-- = sem aprovação (comportamento anterior). Contrato de venda com valor_total >= corte nasce
-- PENDENTE; só quem tem a ação 'approve' em comercial_pedidos decide, e quem pediu não
-- aprova o próprio contrato. Mudar valor/volume/preço/cliente reabre a aprovação.
-- Contrato pendente ou rejeitado não aceita fixação de preço nem nota vinculada.
--
-- As regras ficam no servidor (triggers + RPC): o navegador não consegue se aprovar.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.vendas_config (
    tenant_id             uuid PRIMARY KEY,
    contrato_alcada_valor numeric(14,2) CHECK (contrato_alcada_valor IS NULL OR contrato_alcada_valor >= 0),
    updated_by            uuid,
    updated_at            timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.vendas_config ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS vendas_config_select ON public.vendas_config;
CREATE POLICY vendas_config_select ON public.vendas_config FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
-- sem policy de escrita: só pela função definir_alcada_contrato

ALTER TABLE public.contratos
    ADD COLUMN IF NOT EXISTS aprovacao text NOT NULL DEFAULT 'APROVADO'
        CHECK (aprovacao IN ('APROVADO', 'PENDENTE', 'REJEITADO')),
    ADD COLUMN IF NOT EXISTS aprovacao_solicitada_por uuid,
    ADD COLUMN IF NOT EXISTS aprovacao_solicitada_em  timestamptz,
    ADD COLUMN IF NOT EXISTS aprovado_por             uuid,
    ADD COLUMN IF NOT EXISTS aprovado_em              timestamptz,
    ADD COLUMN IF NOT EXISTS aprovacao_motivo         text;

-- Define (ou limpa) a alçada da empresa. Só quem pode aprovar.
CREATE OR REPLACE FUNCTION public.definir_alcada_contrato(p_valor numeric)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $f$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF v_tenant IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'approve') THEN
        RAISE EXCEPTION 'Seu perfil não pode definir a alçada de aprovação de contratos.';
    END IF;
    IF p_valor IS NOT NULL AND p_valor < 0 THEN
        RAISE EXCEPTION 'A alçada não pode ser negativa.';
    END IF;
    INSERT INTO public.vendas_config AS c (tenant_id, contrato_alcada_valor, updated_by, updated_at)
    VALUES (v_tenant, NULLIF(p_valor, 0), auth.uid(), now())
    ON CONFLICT (tenant_id) DO UPDATE
        SET contrato_alcada_valor = NULLIF(p_valor, 0), updated_by = auth.uid(), updated_at = now();
    RETURN jsonb_build_object('alcada', NULLIF(p_valor, 0));
END
$f$;
GRANT EXECUTE ON FUNCTION public.definir_alcada_contrato(numeric) TO authenticated;

-- Regra de entrada e de reabertura ---------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_contratos_aprovacao()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $f$
DECLARE
    v_corte numeric;
    v_exige boolean := false;
BEGIN
    -- A decisão (aprovar/rejeitar) passa pela RPC, que liga esta marca só na transação.
    IF TG_OP = 'UPDATE' AND current_setting('app.decisao_contrato', true) = 'on' THEN
        RETURN NEW;
    END IF;

    IF NEW.cliente_id IS NOT NULL THEN
        SELECT contrato_alcada_valor INTO v_corte FROM public.vendas_config WHERE tenant_id = NEW.tenant_id;
        v_exige := COALESCE(v_corte, 0) > 0 AND COALESCE(NEW.valor_total, 0) >= v_corte;
    END IF;

    IF TG_OP = 'INSERT' THEN
        NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        IF v_exige THEN
            NEW.aprovacao := 'PENDENTE';
            NEW.aprovacao_solicitada_por := auth.uid();
            NEW.aprovacao_solicitada_em := now();
        ELSE
            NEW.aprovacao := 'APROVADO';
            NEW.aprovacao_solicitada_por := NULL; NEW.aprovacao_solicitada_em := NULL;
        END IF;
        RETURN NEW;
    END IF;

    -- UPDATE comum: os campos de aprovação não mudam por aqui.
    NEW.aprovacao := OLD.aprovacao;
    NEW.aprovacao_solicitada_por := OLD.aprovacao_solicitada_por;
    NEW.aprovacao_solicitada_em  := OLD.aprovacao_solicitada_em;
    NEW.aprovado_por := OLD.aprovado_por;
    NEW.aprovado_em  := OLD.aprovado_em;
    NEW.aprovacao_motivo := OLD.aprovacao_motivo;

    -- Mudou o que se aprova (valor, volume, preço, cliente): recalcula a situação.
    IF NEW.valor_total IS DISTINCT FROM OLD.valor_total
       OR NEW.quantidade IS DISTINCT FROM OLD.quantidade
       OR NEW.preco_unitario IS DISTINCT FROM OLD.preco_unitario
       OR NEW.unidade IS DISTINCT FROM OLD.unidade
       OR NEW.produto_nome IS DISTINCT FROM OLD.produto_nome
       OR NEW.moeda IS DISTINCT FROM OLD.moeda
       OR NEW.cliente_id IS DISTINCT FROM OLD.cliente_id THEN
        IF v_exige THEN
            NEW.aprovacao := 'PENDENTE';
            NEW.aprovacao_solicitada_por := auth.uid();
            NEW.aprovacao_solicitada_em := now();
            NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        ELSE
            NEW.aprovacao := 'APROVADO';
            NEW.aprovacao_solicitada_por := NULL; NEW.aprovacao_solicitada_em := NULL;
            NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        END IF;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_contratos_aprovacao ON public.contratos;
CREATE TRIGGER trg_contratos_aprovacao BEFORE INSERT OR UPDATE ON public.contratos
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_aprovacao();

-- Aprovar / rejeitar --------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.decidir_contrato(p_id uuid, p_aprovar boolean, p_motivo text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $f$
DECLARE c public.contratos%ROWTYPE;
BEGIN
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'approve') THEN
        RAISE EXCEPTION 'Seu perfil não pode aprovar contratos.';
    END IF;
    SELECT * INTO c FROM public.contratos WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR NOT (c.tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin()) THEN
        RAISE EXCEPTION 'Contrato não encontrado.';
    END IF;
    IF c.aprovacao <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O contrato não está pendente de aprovação.';
    END IF;
    IF c.aprovacao_solicitada_por IS NOT NULL AND c.aprovacao_solicitada_por = auth.uid() THEN
        RAISE EXCEPTION 'Quem cadastrou o contrato não pode aprová-lo: peça a outra pessoa com permissão de aprovação.';
    END IF;
    IF NOT p_aprovar AND length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo da rejeição (mínimo 5 caracteres).';
    END IF;

    PERFORM set_config('app.decisao_contrato', 'on', true);
    UPDATE public.contratos
       SET aprovacao = CASE WHEN p_aprovar THEN 'APROVADO' ELSE 'REJEITADO' END,
           aprovado_por = auth.uid(), aprovado_em = now(),
           aprovacao_motivo = NULLIF(trim(coalesce(p_motivo, '')), '')
     WHERE id = c.id;
    PERFORM set_config('app.decisao_contrato', 'off', true);

    RETURN jsonb_build_object('id', c.id, 'aprovacao', CASE WHEN p_aprovar THEN 'APROVADO' ELSE 'REJEITADO' END);
END
$f$;
GRANT EXECUTE ON FUNCTION public.decidir_contrato(uuid, boolean, text) TO authenticated;

-- Contrato sem aprovação não recebe fixação nem nota -------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_exige_contrato_aprovado()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE v_aprov text; v_id uuid;
BEGIN
    v_id := CASE TG_TABLE_NAME WHEN 'contratos_fixacoes' THEN NEW.contrato_id ELSE NEW.contrato_id END;
    IF v_id IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT aprovacao INTO v_aprov FROM public.contratos WHERE id = v_id;
    IF v_aprov IS NOT NULL AND v_aprov <> 'APROVADO' THEN
        RAISE EXCEPTION 'O contrato está % e ainda não pode receber %.',
            CASE v_aprov WHEN 'PENDENTE' THEN 'pendente de aprovação' ELSE 'rejeitado' END,
            CASE TG_TABLE_NAME WHEN 'contratos_fixacoes' THEN 'fixações de preço' ELSE 'notas' END;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_exige_contrato_aprovado ON public.contratos_fixacoes;
CREATE TRIGGER trg_exige_contrato_aprovado BEFORE INSERT ON public.contratos_fixacoes
    FOR EACH ROW EXECUTE FUNCTION public.trg_exige_contrato_aprovado();
DROP TRIGGER IF EXISTS trg_exige_contrato_aprovado ON public.notas_saida;
CREATE TRIGGER trg_exige_contrato_aprovado BEFORE INSERT ON public.notas_saida
    FOR EACH ROW EXECUTE FUNCTION public.trg_exige_contrato_aprovado();
