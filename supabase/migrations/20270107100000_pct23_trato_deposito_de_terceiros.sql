-- PCT-23 × EST-29: trato que sai de depósito de terceiros (depositos.de_terceiros) custa ZERO para o animal.
-- O razão já grava essa saída com custo zero (fn_movimentacao_deposito_terceiros); sem isto, fn_trato_custo_em caía no
-- custo médio do cadastro e o animal recebia um custo que o estoque não registrou.
-- Vale para lançar e para mudar a data (apply_nutrition_feed e alterar_data_trato usam esta função).
-- Depende da 20270106100000_est29 (fn_deposito_de_terceiros) e da 20270106110000_pct23. Parte da definição viva.
CREATE OR REPLACE FUNCTION public.fn_trato_custo_em(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    v_custo numeric;
    v_tem   boolean;
BEGIN
    -- Insumo de outro dono não é custo nosso: igual ao que o razão grava.
    IF public.fn_deposito_de_terceiros(p_deposito_id) THEN
        RETURN 0;
    END IF;
    IF p_data < (timezone('America/Sao_Paulo', now()))::date THEN
        SELECT i.custo_medio, i.tem_historico INTO v_custo, v_tem
          FROM public.fn_custo_medio_em_info(p_tenant_id, p_produto_id, p_deposito_id, p_data) i;
        IF v_tem AND v_custo > 0 THEN
            RETURN v_custo;
        END IF;
    END IF;
    RETURN COALESCE(
        (SELECT NULLIF(s.custo_medio, 0) FROM saldos_estoque s
          WHERE s.produto_id = p_produto_id AND s.deposito_id = p_deposito_id LIMIT 1),
        (SELECT COALESCE(NULLIF(p.custo_medio, 0), NULLIF(p.custo_ultima_compra, 0), NULLIF(p.preco_custo, 0))
           FROM produtos p WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id),
        0);
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_trato_custo_em(uuid, uuid, uuid, date) FROM PUBLIC, anon, authenticated;
