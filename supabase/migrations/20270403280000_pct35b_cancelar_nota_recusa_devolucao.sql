-- PCT-35b / VEN-13 (correção): cancelar_nota_saida recusa nota que já teve devolução.
-- Visto na tela em 17/12/2026: devolução de 40 kg e depois cancelamento da nota estornou os 100 kg da saída, deixando
-- 140 kg de entrada contra 100 de saída (estoque +40). Só acrescenta a recusa; o resto da função é a definição VIVA (md5 abaixo).
-- Depende da 20270403260000 (tabela notas_saida_devolucoes).

DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('public.cancelar_nota_saida(uuid,text)'::regprocedure)) <> '5201064e4ed89e283b425787abb07fdf' THEN
        RAISE EXCEPTION 'cancelar_nota_saida mudou no banco desde a leitura (md5 esperado 5201064e4ed89e283b425787abb07fdf): refazer a partir da definição viva.';
    END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.cancelar_nota_saida(p_nota_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    v_origem  text;
    v_n       int;
    v_pend    int;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar notas de saída.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).';
    END IF;

    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota_id FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN
        RAISE EXCEPTION 'A nota já está cancelada.';
    END IF;
    IF n.estado_fiscal NOT IN ('INTERNA', 'RASCUNHO', 'REJEITADA') THEN
        RAISE EXCEPTION 'Nota com documento fiscal (%): o cancelamento é feito por evento na SEFAZ.', n.estado_fiscal;
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A nota tem título já recebido: estorne o recebimento no Financeiro antes de cancelar.';
    END IF;

    -- PCT-35b (VEN-13): nota com devolução registrada não pode ser cancelada. O cancelamento estorna a saída INTEIRA e
    -- somaria à entrada da devolução (estoque inflado). O que voltou já está no estoque e o valor já abateu os títulos.
    IF EXISTS (SELECT 1 FROM public.notas_saida_devolucoes WHERE nota_id = n.id) THEN
        RAISE EXCEPTION 'DEVOLUCAO_REGISTRADA: a nota já tem devolução; não pode ser cancelada (o estoque devolvido e os títulos abatidos já refletem a venda parcial). Registre a devolução do restante.';
    END IF;

    -- PCT-35b (VEN-09): comissão e frete gerados pela nota saem junto; se já foram pagos, o Financeiro estorna antes.
    IF EXISTS (SELECT 1 FROM public.contas_pagar WHERE nota_saida_id = n.id AND status NOT IN ('PENDENTE', 'CANCELADO')) THEN
        RAISE EXCEPTION 'A nota tem comissão ou frete já pago: estorne o pagamento no Financeiro antes de cancelar.';
    END IF;
    UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE nota_saida_id = n.id AND status = 'PENDENTE';

    IF n.romaneio_id IS NOT NULL THEN
        -- O título pertence ao romaneio: apenas solta o vínculo.
        UPDATE public.contas_receber SET nota_saida_id = NULL WHERE nota_saida_id = n.id;
    ELSE
        SELECT count(*) INTO v_pend FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        UPDATE public.contas_receber SET status = 'CANCELADO'
         WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> v_pend THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não puderam ser cancelados (%/%). Nada foi alterado.', v_n, v_pend;
        END IF;
        v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);
        IF EXISTS (SELECT 1 FROM public.movimentacoes_estoque
                    WHERE tenant_id = n.tenant_id AND origem_destino = v_origem AND tipo = 'SAIDA') THEN
            -- O estorno é parte do cancelamento (permissão já checada acima: comercial_pedidos:write).
            PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
            PERFORM public.estornar_movimentacoes_por_origem(n.tenant_id, v_origem, 'SAIDA');
            PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        END IF;
    END IF;

    UPDATE public.notas_saida
       SET status = 'canceled', estado_fiscal = 'CANCELADA', cancelada_em = now(), cancelamento_motivo = trim(p_motivo)
     WHERE id = n.id;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'CANCELAMENTO', trim(p_motivo), auth.uid());

    IF n.pedido_id IS NOT NULL THEN
        UPDATE public.pedidos_venda
           SET status = CASE WHEN romaneio_id IS NOT NULL THEN 'canceled' ELSE 'pending' END
         WHERE id = n.pedido_id AND tenant_id = n.tenant_id AND status = 'delivered'
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida o
                            WHERE o.pedido_id = n.pedido_id AND o.id <> n.id AND o.status <> 'canceled');
        GET DIAGNOSTICS v_n = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('id', n.id, 'cancelada', true);
END
$function$;
