-- =============================================================================
-- Excluir/desfazer uma compra deixava no lote destino o fornecedor, a NF, a finalidade
-- e a data de início gravados por ela (achado na validação pela UI, 2026-12-07).
-- Agora, se o lote voltar a ficar vazio, esses campos são limpos quando ainda forem
-- iguais aos da compra. IDEMPOTENTE. NUNCA aplicar com `supabase db push`.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.fn_compra_desfazer_efeitos(p_tenant_id uuid, p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_prefixo   text := 'Compra de animais #' || upper(left(p_lote_id::text, 8));
    v_fora      int;
    v_pagas     int;
    v_contas    int;
    v_animais   int;
    v_pesagens  int := 0;
    v_ldest     uuid;
    v_lcusto    numeric;
    v_lqtd      int;
    v_lpeso     numeric;
BEGIN
    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) desta compra já foram vendidos, abatidos, movimentados ou baixados. Não é possível desfazer a compra.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_pagas
      FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'))
       AND upper(coalesce(c.status, '')) = 'PAGO';
    IF v_pagas > 0 THEN
        RAISE EXCEPTION 'Existem parcelas desta compra já pagas. Estorne o pagamento no Financeiro primeiro.'
            USING ERRCODE = 'P0001';
    END IF;

    DELETE FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'));
    GET DIAGNOSTICS v_contas = ROW_COUNT;

    -- Pesagens de entrada/chegada geradas pela compra (e qualquer outra dos animais da compra)
    UPDATE public.pesagens p
       SET deleted_at = now()
     WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
       AND p.animal_id IN (SELECT a.id FROM public.animais a
                            WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id);
    GET DIAGNOSTICS v_pesagens = ROW_COUNT;

    UPDATE public.animais a
       SET deleted_at = now(), status = 'EXCLUIDO'
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL;
    GET DIAGNOSTICS v_animais = ROW_COUNT;

    -- Desfaz o que a compra somou no lote destino
    SELECT c.lote_destino_id, c.lote_custo_aplicado, c.lote_qtd_aplicada, c.lote_peso_aplicado_kg
      INTO v_ldest, v_lcusto, v_lqtd, v_lpeso
      FROM public.lotes_compra c
     WHERE c.id = p_lote_id AND c.tenant_id = p_tenant_id;

    IF v_ldest IS NOT NULL AND coalesce(v_lqtd, 0) > 0 THEN
        UPDATE public.lotes l
           SET custo_total_aquisicao = CASE WHEN l.custo_total_aquisicao IS NULL THEN NULL
                                            ELSE greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0) END,
               custo_por_cabeca      = CASE WHEN l.custo_total_aquisicao IS NOT NULL
                                             AND coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                            THEN round(greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            ELSE NULL END,
               peso_entrada          = CASE WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                             AND coalesce(l.peso_entrada, 0) > 0 AND coalesce(v_lpeso, 0) > 0
                                            THEN round(greatest(l.peso_entrada * l.quantidade_recebida - v_lpeso, 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd <= 0 THEN 0
                                            ELSE l.peso_entrada END,
               quantidade_recebida   = greatest(coalesce(l.quantidade_recebida, 0) - v_lqtd, 0)
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id;

        -- Lote que voltou a ficar vazio: limpa os dados descritivos que ESTA compra gravou
        -- (só se ainda forem iguais aos da compra; nunca apaga o que foi digitado à mão).
        UPDATE public.lotes l
           SET nf_numero  = CASE WHEN l.nf_numero  IS NOT DISTINCT FROM lc.nota_fiscal THEN NULL ELSE l.nf_numero END,
               finalidade = CASE WHEN l.finalidade IS NOT DISTINCT FROM lc.finalidade  THEN NULL ELSE l.finalidade END,
               data_inicio = CASE WHEN l.data_inicio IS NOT DISTINCT FROM lc.data_compra THEN NULL ELSE l.data_inicio END,
               fornecedor = CASE WHEN l.fornecedor IS NOT DISTINCT FROM
                                      (SELECT pa.nome FROM public.parceiros pa WHERE pa.id = lc.fornecedor_id)
                                 THEN NULL ELSE l.fornecedor END
          FROM public.lotes_compra lc
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id
           AND lc.id = p_lote_id AND lc.tenant_id = p_tenant_id
           AND coalesce(l.quantidade_recebida, 0) = 0;

        UPDATE public.lotes_compra
           SET lote_custo_aplicado = NULL, lote_qtd_aplicada = NULL, lote_peso_aplicado_kg = NULL
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    RETURN jsonb_build_object(
        'contas_removidas', v_contas,
        'animais_removidos', v_animais,
        'pesagens_removidas', v_pesagens
    );
END;
$function$;
