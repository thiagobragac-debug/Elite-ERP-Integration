-- FRO-04: baixa de máquina (venda, sucata, perda total, devolução, doação) como processo, com valor contábil, resultado e,
-- na venda, título a receber.
ALTER TABLE public.maquinas
    ADD COLUMN IF NOT EXISTS data_baixa date,
    ADD COLUMN IF NOT EXISTS motivo_baixa text CHECK (motivo_baixa IS NULL OR motivo_baixa IN ('VENDA', 'SUCATA', 'PERDA_TOTAL', 'DEVOLUCAO', 'DOACAO')),
    ADD COLUMN IF NOT EXISTS valor_baixa numeric,
    ADD COLUMN IF NOT EXISTS valor_contabil_baixa numeric,
    ADD COLUMN IF NOT EXISTS baixa_conta_receber_id uuid REFERENCES public.contas_receber(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.frota_baixar_maquina(p_id uuid, p_data date, p_motivo text, p_valor numeric DEFAULT NULL,
                                                       p_comprador_id uuid DEFAULT NULL, p_vencimento date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_m public.maquinas%ROWTYPE;
    v_uso numeric; v_dep numeric; v_res numeric; v_contabil numeric; v_tit uuid; v_cat uuid;
BEGIN
    SELECT * INTO v_m FROM public.maquinas WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Máquina não encontrada.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_m.fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode dar baixa em máquinas.' USING ERRCODE = '42501';
    END IF;
    IF v_m.data_baixa IS NOT NULL THEN RAISE EXCEPTION 'Esta máquina já teve baixa em %.', to_char(v_m.data_baixa, 'DD/MM/YYYY'); END IF;
    IF p_motivo IS NULL OR p_motivo NOT IN ('VENDA', 'SUCATA', 'PERDA_TOTAL', 'DEVOLUCAO', 'DOACAO') THEN
        RAISE EXCEPTION 'Informe o motivo da baixa.';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN RAISE EXCEPTION 'A data da baixa é obrigatória e não pode ser futura.'; END IF;
    IF coalesce(p_valor, 0) < 0 THEN RAISE EXCEPTION 'O valor não pode ser negativo.'; END IF;
    IF p_motivo = 'VENDA' AND coalesce(p_valor, 0) <= 0 THEN RAISE EXCEPTION 'Informe o valor da venda.'; END IF;
    IF EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.maquina_id = p_id AND lower(coalesce(o.status, '')) NOT IN ('completed', 'cancelled')) THEN
        RAISE EXCEPTION 'Há ordem de serviço aberta para esta máquina: conclua ou cancele antes da baixa.';
    END IF;

    -- valor contábil = compra - depreciação pelo uso, sem passar do valor residual
    v_uso := greatest(coalesce(CASE WHEN public.fn_maquina_usa_km(v_m.tipo_medidor) THEN v_m.quilometragem_atual ELSE v_m.horimetro_atual END, 0)
             + coalesce(v_m.medidor_deslocamento, 0) - coalesce(v_m.medidor_aquisicao, 0), 0);
    v_dep := public.fn_frota_depreciacao_unidade(p_id);
    SELECT coalesce(v_m.valor_residual_pct, d.valor_residual_pct, 0) INTO v_res FROM public.fn_frota_depreciacao_padrao(v_m.tipo, v_m.tipo_medidor) d;
    IF v_m.valor_compra IS NOT NULL THEN
        v_contabil := round(greatest(v_m.valor_compra - coalesce(v_dep, 0) * v_uso, v_m.valor_compra * coalesce(v_res, 0) / 100), 2);
    END IF;

    IF p_motivo = 'VENDA' THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: a venda gera um título a receber e seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
        END IF;
        SELECT c.id INTO v_cat FROM public.categorias_sistema c
         WHERE c.tenant_id = v_tenant AND c.modulo = 'financeiro' AND lower(c.nome) = 'venda de imobilizado' LIMIT 1;
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, categoria_id)
        VALUES (v_tenant, v_m.fazenda_id, p_comprador_id, 'Venda de imobilizado - ' || v_m.nome, round(p_valor, 2),
                coalesce(p_vencimento, p_data), 'PENDENTE', v_cat)
        RETURNING id INTO v_tit;
    END IF;

    UPDATE public.maquinas
       SET status = 'inactive', data_baixa = p_data, motivo_baixa = p_motivo, valor_baixa = p_valor,
           valor_contabil_baixa = v_contabil, baixa_conta_receber_id = v_tit
     WHERE id = p_id AND tenant_id = v_tenant;

    RETURN jsonb_build_object('valor_contabil', v_contabil,
        'resultado', CASE WHEN p_motivo = 'VENDA' AND v_contabil IS NOT NULL THEN round(p_valor - v_contabil, 2) END,
        'conta_receber_id', v_tit);
END $function$;

CREATE OR REPLACE FUNCTION public.frota_desfazer_baixa(p_id uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_m public.maquinas%ROWTYPE; v_t public.contas_receber%ROWTYPE;
BEGIN
    SELECT * INTO v_m FROM public.maquinas WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR v_m.data_baixa IS NULL THEN RAISE EXCEPTION 'Esta máquina não tem baixa para desfazer.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_m.fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode desfazer a baixa.' USING ERRCODE = '42501';
    END IF;
    IF v_m.baixa_conta_receber_id IS NOT NULL THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: a baixa tem título a receber e seu perfil não pode alterar o Financeiro.' USING ERRCODE = '42501';
        END IF;
        SELECT * INTO v_t FROM public.contas_receber WHERE id = v_m.baixa_conta_receber_id FOR UPDATE;
        IF FOUND THEN
            IF upper(coalesce(v_t.status, '')) = 'RECEBIDO' OR coalesce(v_t.valor_baixado, 0) > 0 THEN
                RAISE EXCEPTION 'O título da venda já foi recebido: estorne o recebimento antes de desfazer a baixa.';
            END IF;
            UPDATE public.contas_receber SET status = 'CANCELADO' WHERE id = v_t.id;
        END IF;
    END IF;
    UPDATE public.maquinas SET status = 'active', data_baixa = NULL, motivo_baixa = NULL, valor_baixa = NULL,
           valor_contabil_baixa = NULL, baixa_conta_receber_id = NULL
     WHERE id = p_id AND tenant_id = v_tenant;
END $function$;

REVOKE ALL ON FUNCTION public.frota_baixar_maquina(uuid, date, text, numeric, uuid, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.frota_desfazer_baixa(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_baixar_maquina(uuid, date, text, numeric, uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.frota_desfazer_baixa(uuid) TO authenticated;
