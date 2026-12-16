-- PCT-34b (EST-22): get_relatorio_perdas contava como SOBRA de inventário a movimentação de inventário com o tipo
-- legado 'out' (R$ 200 no Elite Agro), porque só 'SAIDA' era reconhecida como falta. Passa a tratar 'out' (e
-- 'CONSUMO') como saída, isto é, falta. Entrada ('ENTRADA', 'in') segue como sobra.
-- Definição viva de 15/12/2026; só a regra de falta/sobra muda (guardas, search_path e demais ramos idênticos).
-- O DRE (financeiro_dre) precisa seguir a mesma regra para continuar batendo em centavos: combinado com o PCT-16.

CREATE OR REPLACE FUNCTION public.get_relatorio_perdas(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data date, categoria text, motivo text, produto_id uuid, produto_nome text, unidade text, deposito_id uuid, deposito_nome text, quantidade numeric, valor numeric, usuario text, detalhe text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar perdas do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    -- perdas e vencimentos lançados como saída
    SELECT m.data_movimentacao, 'PERDA'::text,
           COALESCE(m.motivo, CASE WHEN lower(btrim(COALESCE(m.origem_destino, ''))) ~ '^(vencimento|vencido)' THEN 'VENCIMENTO' ELSE 'PERDA' END),
           m.produto_id, p.nome, p.unidade, m.deposito_id, d.nome,
           m.quantidade, m.quantidade * COALESCE(m.custo_unitario, 0),
           COALESCE(pr.full_name, m.retirado_por, m.responsavel), m.origem_destino
      FROM movimentacoes_estoque m
      JOIN produtos p ON p.id = m.produto_id
      LEFT JOIN depositos d ON d.id = m.deposito_id
      LEFT JOIN profiles pr ON pr.id = m.usuario_id
     WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.origem, '') <> 'INVENTARIO'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND public.fn_saida_e_descarte(m.origem_destino, m.motivo)
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND (p_de IS NULL OR m.data_movimentacao >= p_de)
       AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
       AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    UNION ALL
    -- faltas e sobras de inventário ('out' é o tipo legado de saída)
    SELECT m.data_movimentacao,
           CASE WHEN m.tipo IN ('SAIDA', 'CONSUMO', 'out') THEN 'INVENTARIO_FALTA' ELSE 'INVENTARIO_SOBRA' END::text, 'AJUSTE'::text,
           m.produto_id, p.nome, p.unidade, m.deposito_id, d.nome,
           m.quantidade, m.quantidade * COALESCE(m.custo_unitario, 0),
           COALESCE(pr.full_name, m.responsavel), m.observacao
      FROM movimentacoes_estoque m
      JOIN produtos p ON p.id = m.produto_id
      LEFT JOIN depositos d ON d.id = m.deposito_id
      LEFT JOIN profiles pr ON pr.id = m.usuario_id
     WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
       AND m.origem = 'INVENTARIO'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND (p_de IS NULL OR m.data_movimentacao >= p_de)
       AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
    UNION ALL
    -- perdas em trânsito (diferença entre o enviado e o recebido)
    SELECT t.recebido_em::date, 'TRANSITO'::text, 'PERDA'::text,
           (i ->> 'produto_id')::uuid, i ->> 'nome', i ->> 'unidade', t.origem_deposito_id, d.nome,
           (i ->> 'perda_transito')::numeric, (i ->> 'perda_transito')::numeric * COALESCE((i ->> 'custo_unitario')::numeric, 0),
           pr.full_name, 'Perda em trânsito (transferência ' || left(t.id::text, 8) || ')'
      FROM transferencias_estoque t
      CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
      LEFT JOIN depositos d ON d.id = t.origem_deposito_id
      LEFT JOIN profiles pr ON pr.id = t.recebido_por
     WHERE t.tenant_id = p_tenant_id AND t.status = 'RECEBIDA'
       AND COALESCE((i ->> 'perda_transito')::numeric, 0) > 0
       AND (p_fazenda_id IS NULL OR t.origem_fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR t.origem_deposito_id = p_deposito_id)
       AND (p_de IS NULL OR t.recebido_em::date >= p_de)
       AND (p_ate IS NULL OR t.recebido_em::date <= p_ate)
    ORDER BY 1 DESC, 5;
END;
$function$;
