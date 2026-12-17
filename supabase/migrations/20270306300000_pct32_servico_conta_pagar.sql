-- PCT-32 SAN-25: "Gerar conta a pagar" do custo de serviço de um manejo sanitário.
--  * sanidade.conta_pagar_id liga o manejo ao título;
--  * sanidade_gerar_conta_pagar(): cria o título (categoria "Serviços veterinários", fornecedor = prestador) uma única vez;
--  * excluir o manejo cancela o título se ainda não foi baixado; se já foi baixado, recusa.
-- Função nova (não mexe em register_health_event / rpc_delete_health_event).
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS conta_pagar_id uuid REFERENCES public.contas_pagar(id);

CREATE OR REPLACE FUNCTION public.sanidade_gerar_conta_pagar(p_sanidade_id uuid, p_vencimento date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_s public.sanidade%ROWTYPE;
    v_tenant uuid;
    v_cat uuid;
    v_id uuid;
BEGIN /*pct05-fazenda*/
    v_tenant := auth_helpers.get_tenant_efetivo();
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write')
       OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode gerar contas a pagar de manejos sanitários.';
    END IF;
    IF p_vencimento IS NULL THEN
        RAISE EXCEPTION 'Informe o vencimento da conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO v_s FROM public.sanidade WHERE id = p_sanidade_id AND tenant_id = v_tenant AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Manejo sanitário não encontrado.' USING ERRCODE = '23503';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_s.fazenda_id);
    IF COALESCE(v_s.custo_servico, 0) <= 0 THEN
        RAISE EXCEPTION 'Este manejo não tem custo de serviço para gerar conta a pagar.' USING ERRCODE = '22023';
    END IF;
    IF v_s.conta_pagar_id IS NOT NULL THEN
        RAISE EXCEPTION 'Este manejo já tem conta a pagar gerada.' USING ERRCODE = '22023';
    END IF;
    v_cat := public.fn_categoria_financeira(v_tenant, 'Serviços veterinários', '#14b8a6');
    INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao)
    VALUES (v_tenant, v_s.fazenda_id, v_s.prestador_id, left('Serviço sanitário: ' || COALESCE(v_s.titulo, 'manejo'), 200),
            v_s.custo_servico, p_vencimento, 'PENDENTE', v_cat, v_s.data_manejo)
    RETURNING id INTO v_id;
    UPDATE public.sanidade SET conta_pagar_id = v_id WHERE id = v_s.id;
    RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.sanidade_gerar_conta_pagar(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_gerar_conta_pagar(uuid, date) TO authenticated;

-- Excluir o manejo: cancela o título em aberto; título já baixado impede a exclusão.
CREATE OR REPLACE FUNCTION public.fn_sanidade_exclusao_conta_pagar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_cp public.contas_pagar%ROWTYPE;
BEGIN
    IF OLD.conta_pagar_id IS NULL OR NEW.deleted_at IS NULL OR OLD.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;
    SELECT * INTO v_cp FROM public.contas_pagar WHERE id = OLD.conta_pagar_id FOR UPDATE;
    IF FOUND THEN
        IF upper(COALESCE(v_cp.status, '')) = 'PAGO' OR COALESCE(v_cp.valor_baixado, 0) > 0 OR COALESCE(v_cp.valor_pago, 0) > 0 THEN
            RAISE EXCEPTION 'A conta a pagar deste manejo já foi baixada; estorne o pagamento no financeiro antes de excluir o manejo.' USING ERRCODE = '22023';
        END IF;
        UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE id = v_cp.id AND upper(COALESCE(status, '')) <> 'CANCELADO';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_sanidade_exclusao_conta_pagar ON public.sanidade;
CREATE TRIGGER trg_sanidade_exclusao_conta_pagar BEFORE UPDATE OF deleted_at ON public.sanidade
    FOR EACH ROW EXECUTE FUNCTION public.fn_sanidade_exclusao_conta_pagar();
