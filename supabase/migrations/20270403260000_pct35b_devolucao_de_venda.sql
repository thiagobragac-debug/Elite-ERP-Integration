-- PCT-35b / VEN-13 (decisão do dono: caminho A): devolução de venda, total ou parcial, de nota de produtos.
-- registrar_devolucao_venda(p_nota, p_itens [{item_id, quantidade}], p_motivo):
--   * estoque: ENTRADA (origem DEVOLUCAO_VENDA, motivo DEVOLUCAO) pelo custo da saída original, no depósito de origem;
--   * financeiro: o valor devolvido abate os títulos EM ABERTO da nota (do último vencimento para o primeiro; título com baixa
--     parcial não é mexido); o que não couber (nota já recebida) vira adiantamento do cliente (origem OUTRO, sem movimento bancário);
--   * evento DEVOLUCAO em notas_saida_eventos e linha em notas_saida_devolucoes (impede devolver mais do que foi vendido).
-- Fiscal: NÃO emite nota de devolução/entrada; alinhar com o contador (a emissão segue adiada por decisão do dono).
-- Venda de animais (nota de romaneio) não entra: o desfazimento é pelo estorno do romaneio.
-- Cenário: supabase/tests/cenario_pct35b_devolucao.sql. Nenhuma função viva é reescrita.

ALTER TABLE public.notas_saida_eventos DROP CONSTRAINT IF EXISTS notas_saida_eventos_tipo_check;
ALTER TABLE public.notas_saida_eventos ADD CONSTRAINT notas_saida_eventos_tipo_check
    CHECK (tipo = ANY (ARRAY['AUTORIZACAO', 'CANCELAMENTO', 'CARTA_CORRECAO', 'INUTILIZACAO', 'REJEICAO', 'DEVOLUCAO']));

CREATE TABLE IF NOT EXISTS public.notas_saida_devolucoes (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    uuid NOT NULL,
    nota_id      uuid NOT NULL REFERENCES public.notas_saida(id),
    item_id      uuid NOT NULL REFERENCES public.notas_saida_itens(id),
    devolucao    uuid NOT NULL,                 -- agrupa os itens de uma mesma devolução
    quantidade   numeric NOT NULL CHECK (quantidade > 0),
    valor        numeric NOT NULL CHECK (valor >= 0),
    motivo       text NOT NULL,
    created_by   uuid DEFAULT auth.uid(),
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_nsd_nota ON public.notas_saida_devolucoes (nota_id);
ALTER TABLE public.notas_saida_devolucoes ENABLE ROW LEVEL SECURITY;
CREATE POLICY nsd_select ON public.notas_saida_devolucoes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
REVOKE ALL ON public.notas_saida_devolucoes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.notas_saida_devolucoes TO authenticated;

CREATE OR REPLACE FUNCTION public.registrar_devolucao_venda(p_nota uuid, p_itens jsonb, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    it        public.notas_saida_itens%ROWTYPE;
    x         jsonb;
    t         record;
    v_dev     uuid := gen_random_uuid();
    v_origem  text;
    v_qtd     numeric;
    v_ja      numeric;
    v_valor   numeric;
    v_total   numeric := 0;
    v_resta   numeric;
    v_take    numeric;
    v_abatido numeric := 0;
    v_credito numeric;
    v_fator   numeric;
    v_custo   numeric;
    v_dep     uuid;
    v_mov     numeric;
    v_entradas int := 0;
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar devolução de venda.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo da devolução (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Informe os itens devolvidos.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN RAISE EXCEPTION 'A nota está cancelada: não há o que devolver.'; END IF;
    IF n.romaneio_id IS NOT NULL THEN
        RAISE EXCEPTION 'Nota de venda de animais: o desfazimento é pelo estorno do acerto do romaneio, não por devolução.';
    END IF;
    v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);

    FOR x IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_qtd := round(coalesce((x->>'quantidade')::numeric, 0), 4);
        IF v_qtd <= 0 THEN RAISE EXCEPTION 'A quantidade devolvida deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
        SELECT * INTO it FROM public.notas_saida_itens WHERE id = (x->>'item_id')::uuid AND nota_id = n.id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Item não pertence a esta nota.' USING ERRCODE = '22023'; END IF;
        SELECT COALESCE(sum(d.quantidade), 0) INTO v_ja FROM public.notas_saida_devolucoes d WHERE d.item_id = it.id;
        IF v_ja + v_qtd > it.quantidade THEN
            RAISE EXCEPTION 'DEVOLUCAO_ACIMA: o item "%" foi vendido em % e já teve % devolvido(s); não dá para devolver mais % .',
                COALESCE(it.descricao, '?'), it.quantidade, v_ja, v_qtd;
        END IF;
        v_valor := round(v_qtd * it.total / NULLIF(it.quantidade, 0), 2);
        v_total := v_total + v_valor;
        INSERT INTO public.notas_saida_devolucoes (tenant_id, nota_id, item_id, devolucao, quantidade, valor, motivo)
        VALUES (n.tenant_id, n.id, it.id, v_dev, v_qtd, v_valor, trim(p_motivo));

        -- estoque: só quando a venda baixou estoque deste produto (a baixa é a "saída original" da nota)
        IF it.produto_id IS NOT NULL THEN
            SELECT sum(m.quantidade), sum(m.quantidade * m.custo_unitario) / NULLIF(sum(m.quantidade), 0),
                   (array_agg(m.deposito_id))[1]
              INTO v_mov, v_custo, v_dep
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = n.tenant_id AND m.origem_destino = v_origem AND m.tipo = 'SAIDA' AND m.produto_id = it.produto_id
               AND m.deleted_at IS NULL AND COALESCE(m.motivo, '') <> 'ESTORNO';
            IF v_mov IS NOT NULL AND v_mov > 0 AND it.quantidade > 0 THEN
                v_fator := v_mov / it.quantidade;           -- unidade da nota -> unidade de estoque (embalagem)
                INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        data_movimentacao, origem_destino, responsavel, custo_unitario, origem, motivo, observacao)
                VALUES (n.tenant_id, n.fazenda_id, it.produto_id, v_dep, 'ENTRADA', round(v_qtd * v_fator, 4), public.fn_hoje(),
                        'Devolução de venda: ' || v_origem, 'Sistema', COALESCE(v_custo, 0), 'DEVOLUCAO_VENDA', 'DEVOLUCAO',
                        left(trim(p_motivo), 200));
                v_entradas := v_entradas + 1;
            END IF;
        END IF;
    END LOOP;

    -- financeiro: abate os títulos em aberto, do último vencimento para o primeiro
    v_resta := v_total;
    FOR t IN SELECT c.id, c.valor_total FROM public.contas_receber c
              WHERE c.nota_saida_id = n.id AND c.status = 'PENDENTE' AND COALESCE(c.valor_baixado, 0) = 0
              ORDER BY c.data_vencimento DESC, c.id DESC
    LOOP
        EXIT WHEN v_resta <= 0;
        v_take := least(v_resta, t.valor_total);
        IF v_take >= t.valor_total THEN
            UPDATE public.contas_receber SET status = 'CANCELADO' WHERE id = t.id;
        ELSE
            UPDATE public.contas_receber SET valor_total = round(valor_total - v_take, 2) WHERE id = t.id;
        END IF;
        v_resta := round(v_resta - v_take, 2);
        v_abatido := v_abatido + v_take;
    END LOOP;
    v_credito := round(v_total - v_abatido, 2);
    IF v_credito > 0 THEN
        INSERT INTO public.adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, descricao)
        VALUES (n.tenant_id, n.fazenda_id, n.cliente_id, 'CLIENTE', 'OUTRO', v_credito, public.fn_hoje(),
                left('Crédito de devolução da NF ' || n.numero_nota || ': ' || trim(p_motivo), 200));
    END IF;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'DEVOLUCAO', left(trim(p_motivo) || ' (R$ ' || to_char(v_total, 'FM999G999G990D00') || ')', 500), auth.uid());

    RETURN jsonb_build_object('devolucao', v_dev, 'valor_devolvido', v_total, 'abatido_em_titulos', v_abatido,
                              'credito_do_cliente', v_credito, 'entradas_de_estoque', v_entradas);
END
$function$;

REVOKE ALL ON FUNCTION public.registrar_devolucao_venda(uuid, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_devolucao_venda(uuid, jsonb, text) TO authenticated, service_role;
