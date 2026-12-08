-- =============================================================================
-- Vendas: barter (troca) - contrapartida em especie do contrato de venda - 2026-12-12
-- O cliente paga (parte do) contrato com produtos/insumos (ex.: milho, racao, bezerro).
-- Cada linha e uma contrapartida combinada; ao RECEBER, entra no estoque pelo custo de
-- referencia. A paridade (vendido x contrapartida) e calculada na tela.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.contratos_barter (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      uuid NOT NULL,
    contrato_id    uuid NOT NULL REFERENCES public.contratos(id) ON DELETE CASCADE,
    produto_id     uuid REFERENCES public.produtos(id),
    descricao      text NOT NULL,
    quantidade     numeric NOT NULL CHECK (quantidade > 0),
    unidade        text NOT NULL,
    valor_unitario numeric NOT NULL CHECK (valor_unitario >= 0),
    data_prevista  date,
    status         text NOT NULL DEFAULT 'PENDENTE' CHECK (status IN ('PENDENTE', 'RECEBIDO', 'CANCELADO')),
    recebido_em    timestamptz,
    deposito_id    uuid,
    observacao     text,
    created_by     uuid DEFAULT auth.uid(),
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_contratos_barter_contrato ON public.contratos_barter (contrato_id);
CREATE INDEX IF NOT EXISTS idx_contratos_barter_tenant ON public.contratos_barter (tenant_id, status);

ALTER TABLE public.contratos_barter ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='contratos_barter' LOOP
        EXECUTE format('DROP POLICY %I ON public.contratos_barter', pol.policyname);
    END LOOP;
    CREATE POLICY contratos_barter_select ON public.contratos_barter FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
    CREATE POLICY contratos_barter_insert ON public.contratos_barter FOR INSERT TO authenticated
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_barter_update ON public.contratos_barter FOR UPDATE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')))
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_barter_delete ON public.contratos_barter FOR DELETE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','delete')));
END
$mig$;

-- Contrato sem aprovacao tambem nao recebe contrapartida.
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
                               ELSE 'notas' END;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_exige_contrato_aprovado ON public.contratos_barter;
CREATE TRIGGER trg_exige_contrato_aprovado BEFORE INSERT ON public.contratos_barter
    FOR EACH ROW EXECUTE FUNCTION public.trg_exige_contrato_aprovado();

-- Contrapartida recebida entrou no estoque: nao muda nem some.
CREATE OR REPLACE FUNCTION public.trg_contratos_barter_protege_recebido()
RETURNS trigger
LANGUAGE plpgsql
AS $f$
BEGIN
    IF OLD.status = 'RECEBIDO' AND (TG_OP = 'DELETE'
       OR NEW.quantidade <> OLD.quantidade OR NEW.valor_unitario <> OLD.valor_unitario
       OR NEW.produto_id IS DISTINCT FROM OLD.produto_id OR NEW.status <> 'RECEBIDO') THEN
        RAISE EXCEPTION 'Contrapartida já recebida entrou no estoque: não pode ser alterada nem removida.';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END
$f$;
DROP TRIGGER IF EXISTS trg_contratos_barter_protege_recebido ON public.contratos_barter;
CREATE TRIGGER trg_contratos_barter_protege_recebido BEFORE UPDATE OR DELETE ON public.contratos_barter
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_barter_protege_recebido();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.contratos_barter;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.contratos_barter
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- Receber a contrapartida: entra no estoque (se tem produto) pelo valor de referencia.
CREATE OR REPLACE FUNCTION public.receber_barter(p_id uuid, p_deposito uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE
    b public.contratos_barter%ROWTYPE;
    c public.contratos%ROWTYPE;
BEGIN
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não pode registrar o recebimento da contrapartida.';
    END IF;
    SELECT * INTO b FROM public.contratos_barter WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Contrapartida não encontrada.';
    END IF;
    IF b.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Esta contrapartida não está pendente (status %).', lower(b.status);
    END IF;
    SELECT * INTO c FROM public.contratos WHERE id = b.contrato_id;

    IF b.produto_id IS NOT NULL THEN
        IF p_deposito IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito onde a contrapartida será recebida.';
        END IF;
        INSERT INTO public.movimentacoes_estoque
            (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, custo_total,
             origem_destino, observacao)
        VALUES (b.tenant_id, c.fazenda_id, b.produto_id, p_deposito, 'ENTRADA', b.quantidade, b.valor_unitario,
                round(b.quantidade * b.valor_unitario, 2),
                'Barter contrato ' || COALESCE(c.numero_contrato, left(c.id::text, 8)) || ' #' || left(b.id::text, 8),
                'Contrapartida em espécie: ' || b.descricao);
    END IF;

    UPDATE public.contratos_barter
       SET status = 'RECEBIDO', recebido_em = now(), deposito_id = p_deposito
     WHERE id = b.id;

    RETURN jsonb_build_object('id', b.id, 'estoque', b.produto_id IS NOT NULL);
END
$f$;
GRANT EXECUTE ON FUNCTION public.receber_barter(uuid, uuid) TO authenticated;
