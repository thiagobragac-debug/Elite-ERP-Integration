-- Lote 14 (FRO-19, FRO-20, FRO-30). Parte da versão de frota_baixar_maquina da migration 20270502300000, que precisa estar aplicada antes.
do $guarda$
begin
  if md5(pg_get_functiondef('public.frota_baixar_maquina(uuid,date,text,numeric,uuid,date)'::regprocedure)) = '84575f828f7c9df797d154d59054d3ad' then
    raise exception 'Aplique antes a migration 20270502300000 (depreciação da frota e limite do plano).';
  end if;
end
$guarda$;
-- FRO-19: só o último fechamento da bomba sai, e sem ajuste de estoque pendurado nele.
CREATE OR REPLACE FUNCTION public.fn_frota_bomba_exclusao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF OLD.ajuste_movimentacao_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e WHERE e.tenant_id = OLD.tenant_id AND e.observacao = 'estorno_de:' || OLD.ajuste_movimentacao_id::text) THEN
        RAISE EXCEPTION 'BOMBA_COM_AJUSTE: este fechamento gerou um ajuste de estoque. Estorne o ajuste em Estoque, Movimentações, antes de excluir.' USING ERRCODE = 'P0001';
    END IF;
    IF EXISTS (SELECT 1 FROM public.frota_bomba_fechamentos f WHERE f.tenant_id = OLD.tenant_id AND f.deposito_id = OLD.deposito_id AND f.data_inicio > OLD.data_fim) THEN
        RAISE EXCEPTION 'BOMBA_FECHAMENTO_NO_MEIO: há fechamento posterior deste tanque. Só o último pode ser excluído.' USING ERRCODE = 'P0001';
    END IF;
    RETURN OLD;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_frota_bomba_exclusao() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tg_frota_bomba_exclusao ON public.frota_bomba_fechamentos;
CREATE TRIGGER tg_frota_bomba_exclusao BEFORE DELETE ON public.frota_bomba_fechamentos FOR EACH ROW EXECUTE FUNCTION public.fn_frota_bomba_exclusao();

-- FRO-20: o checklist é sempre da fazenda da máquina, e não sai enquanto a ordem de serviço aberta por ele não for resolvida.
CREATE OR REPLACE FUNCTION public.fn_frota_checklist_fazenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.checklist_id = OLD.id AND o.tenant_id = OLD.tenant_id AND o.status IN ('open', 'in_progress', 'waiting_parts')) THEN
            RAISE EXCEPTION 'CHECKLIST_COM_OS: este checklist abriu uma ordem de serviço que ainda está em andamento. Conclua ou cancele a ordem antes de excluir.' USING ERRCODE = 'P0001';
        END IF;
        RETURN OLD;
    END IF;
    NEW.fazenda_id := coalesce((SELECT m.fazenda_id FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id), NEW.fazenda_id);
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_frota_checklist_fazenda() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS a000_frota_checklist_fazenda ON public.frota_checklists;
CREATE TRIGGER a000_frota_checklist_fazenda BEFORE INSERT OR DELETE ON public.frota_checklists FOR EACH ROW EXECUTE FUNCTION public.fn_frota_checklist_fazenda();

-- FRO-30: venda de máquina tem comprador (o título a receber nascia sem devedor).
CREATE OR REPLACE FUNCTION public.frota_baixar_maquina(p_id uuid, p_data date, p_motivo text, p_valor numeric DEFAULT NULL::numeric, p_comprador_id uuid DEFAULT NULL::uuid, p_vencimento date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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
    IF p_motivo = 'VENDA' AND p_comprador_id IS NULL THEN RAISE EXCEPTION 'Informe quem comprou a máquina.'; END IF;
    IF EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.maquina_id = p_id AND lower(coalesce(o.status, '')) NOT IN ('completed', 'cancelled')) THEN
        RAISE EXCEPTION 'Há ordem de serviço aberta para esta máquina: conclua ou cancele antes da baixa.';
    END IF;

    -- valor contábil = compra - depreciação (uso ou tempo, a maior), sem passar do valor residual
    v_uso := greatest(coalesce(CASE WHEN public.fn_maquina_usa_km(v_m.tipo_medidor) THEN v_m.quilometragem_atual ELSE v_m.horimetro_atual END, 0)
             + coalesce(v_m.medidor_deslocamento, 0) - coalesce(v_m.medidor_aquisicao, 0), 0);
    SELECT coalesce(v_m.valor_residual_pct, d.valor_residual_pct, 0),
           v_m.valor_compra * (1 - coalesce(v_m.valor_residual_pct, d.valor_residual_pct, 0) / 100.0)
             * least(v_uso / nullif(coalesce(v_m.vida_util_uso, d.vida_util_uso), 0), 1)
      INTO v_res, v_dep FROM public.fn_frota_depreciacao_padrao(v_m.tipo, v_m.tipo_medidor) d;
    IF v_m.valor_compra IS NOT NULL THEN
        v_dep := greatest(coalesce(v_dep, 0), coalesce((SELECT sum(x.valor * greatest(least(x.fim, p_data) - x.ini + 1, 0) / (x.fim - x.ini + 1))
                                                           FROM public.fn_frota_depreciacao_mensal(v_tenant, p_data, p_id) x), 0));
        v_contabil := round(greatest(v_m.valor_compra - v_dep, v_m.valor_compra * coalesce(v_res, 0) / 100), 2);
    END IF;

    IF p_motivo = 'VENDA' THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: a venda gera um título a receber e seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
        END IF;
        SELECT c.id INTO v_cat FROM public.categorias_sistema c
         WHERE c.tenant_id = v_tenant AND c.modulo = 'financeiro' AND lower(c.nome) = 'venda de imobilizado' LIMIT 1;
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, categoria_id, origem_modulo)
        VALUES (v_tenant, v_m.fazenda_id, p_comprador_id, 'Venda de imobilizado - ' || v_m.nome, round(p_valor, 2),
                coalesce(p_vencimento, p_data), 'PENDENTE', v_cat, 'venda_maquina')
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
