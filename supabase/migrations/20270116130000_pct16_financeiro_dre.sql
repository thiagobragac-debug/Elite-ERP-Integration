-- PCT-16 (REL-02, INT-09): DRE gerencial no servidor, por competência ou caixa, mês a mês.
--
-- COMPETÊNCIA: gado e insumo comprados são estoque/ativo; viram custo quando o animal é vendido (ou morre) e quando o
-- insumo é consumido. Por isso a compra aparece só como informação, fora do resultado.
--   RECEITA        romaneio com acerto: bruto + bonificações, na data do acerto; nota de saída: valor da nota, na emissão;
--                  demais contas a receber: valor original, na emissão.
--   DEDUCAO        Funrural e descontos do acerto; retenções da nota de saída.
--   CUSTO_ANIMAIS  valor de compra dos animais vendidos/abatidos no período.
--   CUSTO_PRODUTOS custo médio do que saiu do estoque por venda.
--   PERDA          valor de compra dos animais mortos; perdas, vencimentos e ajustes de estoque (D-06: linha própria).
--   INSUMO         insumo consumido no período pelo custo médio (trato, vacina, diesel do tanque, peça do almoxarifado).
--   DESPESA        contas a pagar pela emissão, menos a compra de gado, a parte da nota que foi para o estoque e financiamento.
--   FIN_DESPESA / FIN_RECEITA  juros, multas e descontos das baixas; juros do financiamento pela média do contrato.
--   INFO           compras de animais e de insumos do período (não entram na conta).
-- CAIXA: tudo que passou no extrato, agrupado pela categoria do título; a soma bate com o Livro caixa.
-- Fora do DRE: depreciação e variação do valor do rebanho.

CREATE OR REPLACE FUNCTION public.financeiro_dre(
    p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL, p_regime text DEFAULT 'COMPETENCIA', p_centro_custo text DEFAULT NULL)
RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint, sem_categoria boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_r  text := upper(COALESCE(p_regime, 'COMPETENCIA'));
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
    -- venda, morte e compra de gado pertencem ao centro de custo da bovinocultura (o mesmo do título do acerto)
    v_bov boolean;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    IF v_r NOT IN ('COMPETENCIA', 'CAIXA') THEN
        RAISE EXCEPTION 'Regime inválido: use competência ou caixa.' USING ERRCODE = '22023';
    END IF;
    v_bov := v_cc IS NULL OR v_cc = 'bovinocultura';

    IF v_r = 'CAIXA' THEN
        RETURN QUERY
        WITH m AS (
            SELECT mb.data, mb.origem, mb.titulo_tipo, t.cat, t.fin, t.centro,
                   CASE WHEN mb.tipo = 'CREDITO' THEN mb.valor ELSE -mb.valor END AS v,
                   COALESCE(t.faz, b.fazenda_id) AS faz
              FROM public.movimentos_bancarios mb
              JOIN public.contas_bancarias b ON b.id = mb.conta_bancaria_id
              LEFT JOIN LATERAL (
                  SELECT k.nome AS cat, cp.financiamento_id IS NOT NULL AS fin, cp.centro_custo AS centro, cp.fazenda_id AS faz
                    FROM public.contas_pagar cp LEFT JOIN public.categorias_sistema k ON k.id = cp.categoria_id
                   WHERE mb.titulo_tipo = 'PAGAR' AND cp.id = mb.titulo_id
                  UNION ALL
                  SELECT k.nome, false, cr.centro_custo, cr.fazenda_id
                    FROM public.contas_receber cr LEFT JOIN public.categorias_sistema k ON k.id = cr.categoria_id
                   WHERE mb.titulo_tipo = 'RECEBER' AND cr.id = mb.titulo_id
              ) t ON true
             WHERE mb.tenant_id = v_t AND mb.data BETWEEN p_inicio AND p_fim
        )
        SELECT x.g, x.l, date_trunc('month', x.data::timestamp)::date, round(sum(x.v), 2), count(*), bool_or(x.sc)
          FROM (
            SELECT CASE WHEN m.titulo_tipo = 'RECEBER' THEN 'RECEITA'
                        WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'FINANCIAMENTO'
                        WHEN m.titulo_tipo = 'PAGAR' THEN 'DESPESA' ELSE 'OUTROS' END AS g,
                   CASE WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'Parcelas de financiamento'
                        WHEN m.titulo_tipo IN ('RECEBER', 'PAGAR') THEN COALESCE(NULLIF(btrim(m.cat), ''), 'Sem categoria')
                        WHEN m.origem ILIKE 'TRANSF%' THEN 'Transferências entre contas'
                        WHEN m.origem ILIKE 'ADIANT%' THEN 'Adiantamentos'
                        WHEN m.origem = 'SALDO_INICIAL' THEN 'Saldo inicial das contas'
                        ELSE 'Ajustes e liberação de crédito' END AS l,
                   m.data,
                   CASE WHEN m.titulo_tipo = 'PAGAR' THEN -m.v ELSE m.v END AS v,
                   m.titulo_tipo IN ('RECEBER', 'PAGAR') AND NOT COALESCE(m.fin, false) AND m.cat IS NULL AS sc
              FROM m
             WHERE (p_fazenda IS NULL OR m.faz = p_fazenda) AND (v_cc IS NULL OR lower(btrim(m.centro)) = v_cc)
          ) x
         GROUP BY 1, 2, 3
        HAVING round(sum(x.v), 2) <> 0;
        RETURN;
    END IF;

    RETURN QUERY
    WITH rom AS (
        SELECT r.acerto_data AS data, COALESCE(r.valor_bruto, 0) + COALESCE(r.valor_bonificacoes, 0) AS bruto,
               COALESCE(r.valor_funrural, 0) AS funrural, COALESCE(r.valor_descontos, 0) AS descontos
          FROM public.romaneios r
         WHERE r.tenant_id = v_t AND r.acerto_em IS NOT NULL AND r.acerto_data BETWEEN p_inicio AND p_fim
           AND r.status NOT ILIKE 'cancelad%' AND v_bov AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
    ), nota AS (
        -- nota com título: receita pelo valor cheio; as retenções aparecem como dedução
        SELECT COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS data, COALESCE(n.valor_total, 0) AS bruto,
               COALESCE(n.funrural_retido, 0) + COALESCE(n.iss_retido, 0) + COALESCE(n.irrf_retido, 0) + COALESCE(n.csll_retido, 0)
                   + COALESCE(n.pis_retido, 0) + COALESCE(n.cofins_retido, 0) + COALESCE(n.inss_retido, 0) AS retido,
               t.cat
          FROM public.notas_saida n
          JOIN LATERAL (SELECT max(k.nome) AS cat, count(*) AS n, bool_or(v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc) AS cc
                          FROM public.contas_receber c LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
                         WHERE c.nota_saida_id = n.id AND upper(COALESCE(c.status, '')) <> 'CANCELADO') t ON t.n > 0 AND t.cc
         WHERE n.tenant_id = v_t AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled'
           AND COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
    ), receber AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat
          FROM public.contas_receber c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO'
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc)
           AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = c.romaneio_id AND r.acerto_em IS NOT NULL AND r.acerto_data IS NOT NULL)
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.id = c.nota_saida_id AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled')
    ), pagar AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat,
               (c.compra_id IS NOT NULL OR lower(btrim(COALESCE(k.nome, ''))) = 'compra de animais') AS gado,
               -- quanto da nota foi para o estoque (vira custo no consumo)
               COALESCE((SELECT sum(i.valor_total) FILTER (WHERE i.is_storable) / NULLIF(sum(i.valor_total), 0)
                           FROM public.notas_entrada_itens i WHERE i.nota_id = c.nota_entrada_id), 0) AS est
          FROM public.contas_pagar c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.financiamento_id IS NULL
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc)
    ), bicho AS (
        SELECT CASE WHEN upper(a.status) IN ('VENDIDO', 'ABATIDO') THEN COALESCE(r.acerto_data, a.baixa_data) ELSE a.baixa_data END AS data,
               upper(a.status) IN ('VENDIDO', 'ABATIDO') AS venda, COALESCE(a.valor_compra, 0) AS v
          FROM public.animais a
          LEFT JOIN public.romaneios r ON r.id = a.romaneio_id AND r.acerto_em IS NOT NULL
         WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND v_bov AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
           AND upper(COALESCE(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')
    ), mov AS (
        SELECT m.data_movimentacao AS data,
               CASE WHEN m.tipo = 'ENTRADA' THEN -1 ELSE 1 END * m.quantidade * COALESCE(m.custo_unitario, 0) AS v,
               CASE WHEN m.origem = 'VENDA' THEN 'CUSTO_PRODUTOS'
                    WHEN m.origem = 'INVENTARIO' OR m.motivo ILIKE 'ajuste%' OR m.motivo ILIKE 'venc%' OR m.motivo ILIKE 'perda%' OR m.motivo ILIKE 'descarte%'
                      OR m.origem_destino ILIKE 'ajuste de esto%' OR m.origem_destino ILIKE 'vencimento%' OR m.origem_destino ILIKE 'descarte%' THEN 'PERDA'
                    ELSE 'INSUMO' END AS g,
               COALESCE(k.nome, 'Sem categoria do produto') AS cat
          FROM public.movimentacoes_estoque m
          JOIN public.produtos p ON p.id = m.produto_id
          LEFT JOIN public.categorias_sistema k ON k.id = p.categoria_id
         WHERE m.tenant_id = v_t AND m.deleted_at IS NULL AND m.data_movimentacao BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR m.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(m.centro_custo)) = v_cc)
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%' AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND (
                (m.tipo IN ('SAIDA', 'CONSUMO')
                 -- saída estornada não é consumo
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id))
             OR (m.tipo = 'ENTRADA'
                 -- devolução de trato/manejo desfeito e sobra de inventário reduzem o consumo/perda
                 AND (m.observacao LIKE 'estorno_trato_id:%' OR m.origem_destino LIKE '[ESTORNO%' OR m.origem = 'INVENTARIO'
                      OR m.origem_destino ILIKE 'ajuste de esto%')
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id))
           )
    ), baixa AS (
        SELECT b.data, b.titulo_tipo, b.juros_multa, b.desconto
          FROM public.titulos_baixas b
          LEFT JOIN public.contas_pagar cp ON b.titulo_tipo = 'PAGAR' AND cp.id = b.titulo_id
          LEFT JOIN public.contas_receber cr ON b.titulo_tipo = 'RECEBER' AND cr.id = b.titulo_id
         WHERE b.tenant_id = v_t AND NOT b.estornada AND b.data BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR COALESCE(cp.fazenda_id, cr.fazenda_id) = p_fazenda)
           AND (v_cc IS NULL OR lower(btrim(COALESCE(cp.centro_custo, cr.centro_custo))) = v_cc)
    ), fin AS (
        -- o contrato guarda só o total a pagar: o juro é distribuído na proporção de cada parcela (estimativa)
        SELECT c.data_vencimento AS data, COALESCE(c.valor_original, c.valor_total) * GREATEST(f.total_a_pagar - f.valor, 0) / NULLIF(f.total_a_pagar, 0) AS v
          FROM public.contas_pagar c JOIN public.financiamentos f ON f.id = c.financiamento_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.data_vencimento BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc)
    ), tudo AS (
        SELECT 'RECEITA' AS g, 'Venda de Animais' AS l, data, bruto AS v, false AS sc FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Funrural sobre a venda de animais', data, funrural, false FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Descontos do frigorífico', data, descontos, false FROM rom
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, bruto, cat IS NULL FROM nota
        UNION ALL SELECT 'DEDUCAO', 'Retenções nas notas de saída', data, retido, false FROM nota
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, v, cat IS NULL FROM receber
        UNION ALL SELECT 'CUSTO_ANIMAIS', 'Compra dos animais vendidos', data, v, false FROM bicho WHERE venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT 'PERDA', 'Animais mortos, descartados ou extraviados (valor de compra)', data, v, false FROM bicho WHERE NOT venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT g, CASE g WHEN 'PERDA' THEN 'Perdas e ajustes de estoque' WHEN 'CUSTO_PRODUTOS' THEN 'Produtos vendidos (custo médio)' ELSE cat END, data, v, false FROM mov
        UNION ALL SELECT 'DESPESA', COALESCE(cat, 'Sem categoria'), data, v * (1 - est), cat IS NULL AND est < 1 FROM pagar WHERE NOT gado
        UNION ALL SELECT 'INFO', 'Compras de animais no período', data, v, false FROM pagar WHERE gado
        UNION ALL SELECT 'INFO', 'Compras de insumos que foram para o estoque', data, v * est, false FROM pagar WHERE NOT gado AND est > 0
        UNION ALL SELECT 'FIN_DESPESA', 'Juros e multas pagos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', 'Descontos concedidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Juros e multas recebidos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Descontos obtidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', 'Juros de financiamentos (estimado)', data, v, false FROM fin
    )
    SELECT t.g, t.l, date_trunc('month', t.data::timestamp)::date, round(sum(t.v), 2), count(*), bool_or(t.sc)
      FROM tudo t
     WHERE COALESCE(t.v, 0) <> 0
     GROUP BY 1, 2, 3
    HAVING round(sum(t.v), 2) <> 0;
END $function$;

REVOKE ALL ON FUNCTION public.financeiro_dre(date, date, uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_dre(date, date, uuid, text, text) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
