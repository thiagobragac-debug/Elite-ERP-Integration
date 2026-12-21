-- EST-17 (2026-12-21): a reposição (fn_reposicao_item) só contava pedido com status 'ordered'. Pedido PARCIAL (parte já
-- recebida) saía da conta e o item voltava a aparecer como falta total, levando a pedir em dobro. Agora entram
-- 'ordered' e 'partial', e de cada pedido conta-se só o que ainda falta chegar (pedido menos o já recebido em notas de
-- entrada vinculadas, em unidade-base, igual à tela de nota). A grafia 'canceled' do relatório estava certa e não muda.
-- Só esse trecho muda; o resto da função é idêntico à versão viva.

CREATE OR REPLACE FUNCTION public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)
 RETURNS TABLE(saldo numeric, gatilho numeric, alvo numeric, em_aberto numeric, falta numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_min numeric; v_max numeric; v_pp numeric; v_lote numeric;
    v_saldo numeric; v_aberto numeric; v_falta numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    SELECT COALESCE(pf.estoque_minimo, p.estoque_minimo, 0),
           COALESCE(pf.estoque_maximo, p.estoque_maximo),
           COALESCE(pf.ponto_pedido, p.ponto_pedido), p.lote_compra
      INTO v_min, v_max, v_pp, v_lote
      FROM produtos p
      LEFT JOIN produto_parametros_fazenda pf
             ON pf.produto_id = p.id AND pf.fazenda_id = p_fazenda_id AND pf.tenant_id = p.tenant_id
     WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id;
    IF NOT FOUND THEN RETURN; END IF;

    SELECT COALESCE(sum(s.quantidade), 0) INTO v_saldo
      FROM saldos_estoque s JOIN depositos d ON d.id = s.deposito_id
     WHERE s.tenant_id = p_tenant_id AND s.produto_id = p_produto_id AND d.fazenda_id = p_fazenda_id;

    SELECT COALESCE(sum(q), 0) INTO v_aberto FROM (
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0) AS q
          FROM solicitacoes_compra sc, jsonb_array_elements(COALESCE(sc.itens, '[]'::jsonb)) e
         WHERE sc.tenant_id = p_tenant_id AND sc.fazenda_id = p_fazenda_id
           AND sc.status IN ('pending', 'approved')
           AND e->>'produto_id' = p_produto_id::text
           AND NOT EXISTS (SELECT 1 FROM pedidos_compra pc
                            WHERE pc.solicitacao_id = sc.id AND pc.status <> 'canceled')
        UNION ALL
        -- Pedido liberado ou parcial: conta só o que AINDA falta chegar (pedido menos o já recebido em notas
        -- vinculadas, em unidade-base, como a tela de nota de entrada calcula).
        SELECT GREATEST(
                 COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0)
                 - COALESCE((SELECT sum(COALESCE(ni.quantidade_estoque, ni.quantidade * COALESCE(ni.embalagem_fator, 1)))
                               FROM notas_entrada_itens ni JOIN notas_entrada n ON n.id = ni.nota_id
                              WHERE n.pedido_id = pc.id AND ni.produto_id = p_produto_id
                                AND ni.tenant_id = p_tenant_id), 0)
                   / COALESCE(NULLIF(NULLIF(e->>'embalagem_fator', '')::numeric, 0), 1),
                 0)
          FROM pedidos_compra pc, jsonb_array_elements(COALESCE(pc.itens, '[]'::jsonb)) e
         WHERE pc.tenant_id = p_tenant_id AND pc.fazenda_id = p_fazenda_id
           AND pc.status IN ('ordered', 'partial')
           AND e->>'produto_id' = p_produto_id::text
    ) x;

    v_falta := COALESCE(v_max, 2 * v_min) - v_saldo - v_aberto;
    IF v_lote IS NOT NULL AND v_lote > 0 AND v_falta > 0 THEN
        v_falta := ceil(v_falta / v_lote) * v_lote;
    END IF;

    saldo := v_saldo;
    gatilho := COALESCE(NULLIF(v_pp, 0), v_min);
    alvo := COALESCE(v_max, 2 * v_min);
    em_aberto := v_aberto;
    falta := GREATEST(v_falta, 0);
    RETURN NEXT;
END;
$function$;
