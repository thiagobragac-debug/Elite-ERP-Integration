-- PCT-16 (ajuste do merge com PCT-15/22/34). Definições vivas de 15/12/2026.
-- 1) Rateio de despesas: o bezerro nascido na fazenda passa a receber a partir da desmama REAL (animais.data_desmama),
--    a mesma regra de custo_animais_resumo (20261230170000). Sem isso, a parte dele caía num período que o motor zera.
-- 2) DRE: a perda em trânsito entre fazendas (transferencias_estoque, PCT-34) não gera movimentação de estoque;
--    passa a aparecer em "Perdas", no dia do recebimento, na fazenda de origem.

CREATE OR REPLACE VIEW public.vw_custo_despesa_animal WITH (security_invoker = true) AS
 WITH g AS (
         SELECT d.tenant_id,
            d.mes,
            d.categoria_id,
            d.lote_id,
            d.fazenda_id,
            d.valor
           FROM vw_despesas_rateadas_mes d
        ), alvo AS (
         SELECT DISTINCT g_1.tenant_id,
            g_1.mes,
            g_1.lote_id,
            g_1.fazenda_id,
            (g_1.mes + '1 mon'::interval - '1 day'::interval)::date AS mes_fim
           FROM g g_1
        ), par AS MATERIALIZED (
         SELECT t.tenant_id,
            fn_pecuaria_parametro(t.tenant_id, 'diasDesmama'::text, 90::numeric, 365::numeric, 205::numeric)::integer AS desmama,
            fn_pecuaria_parametro(t.tenant_id, 'rateioDespesasUA'::text, 0::numeric, 1::numeric, 0::numeric) >= 1::numeric AS por_ua
           FROM ( SELECT DISTINCT g_1.tenant_id
                   FROM g g_1) t
        ), bicho AS MATERIALIZED (
         SELECT a.id,
            a.tenant_id,
            a.fazenda_id,
            (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date AS ini,
            COALESCE(a.baixa_data,
                CASE
                    WHEN upper(COALESCE(a.status, ''::text)) = ANY (ARRAY['VENDIDO'::text, 'ABATIDO'::text, 'MORTO'::text, 'DESCARTADO'::text, 'EXTRAVIADO'::text]) THEN (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date
                    ELSE timezone('America/Sao_Paulo'::text, now())::date
                END) AS fim,
                CASE
                    WHEN (lower(COALESCE(a.origem, ''::character varying)::text) = ANY (ARRAY['nascido'::text, 'nascimento'::text])) AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL) THEN COALESCE(a.data_desmama, a.data_nascimento + par.desmama)
                    ELSE NULL::date
                END AS desde,
                CASE
                    WHEN par.por_ua THEN COALESCE(NULLIF(a.peso_atual, 0::numeric), NULLIF(a.peso_inicial, 0::numeric), 450::numeric) / 450.0
                    ELSE 1::numeric
                END AS ua
           FROM par
             JOIN animais a ON a.tenant_id = par.tenant_id AND a.deleted_at IS NULL
        ), pres AS (
         SELECT x.tenant_id,
            x.mes,
            x.lote_id,
            x.fazenda_id,
            x.mes_fim,
            b.id AS animal_id,
            b.desde,
            b.ua,
            es.ini,
            es.fim
           FROM alvo x
             JOIN vw_frota_estadias_lote es ON es.tenant_id = x.tenant_id AND es.lote_id = x.lote_id AND es.ini <= x.mes_fim AND es.fim >= x.mes
             JOIN bicho b ON b.id = es.animal_id
          WHERE x.lote_id IS NOT NULL
        UNION ALL
         SELECT x.tenant_id,
            x.mes,
            x.lote_id,
            x.fazenda_id,
            x.mes_fim,
            b.id,
            b.desde,
            b.ua,
            b.ini,
            b.fim
           FROM alvo x
             JOIN bicho b ON b.tenant_id = x.tenant_id AND (x.fazenda_id IS NULL OR b.fazenda_id = x.fazenda_id) AND b.ini <= x.mes_fim AND b.fim >= x.mes
          WHERE x.lote_id IS NULL
        ), dias AS (
         SELECT p.tenant_id,
            p.mes,
            p.lote_id,
            p.fazenda_id,
            p.animal_id,
            sum(LEAST(p.fim, p.mes_fim) - GREATEST(p.ini, p.mes, p.desde) + 1)::numeric * max(p.ua) AS peso,
            max(LEAST(p.fim, p.mes_fim)) AS ate
           FROM pres p
          WHERE LEAST(p.fim, p.mes_fim) >= GREATEST(p.ini, p.mes, p.desde)
          GROUP BY p.tenant_id, p.mes, p.lote_id, p.fazenda_id, p.animal_id
        ), parte AS (
         SELECT d.tenant_id,
            d.mes,
            d.lote_id,
            d.fazenda_id,
            d.animal_id,
            d.peso,
            d.ate,
            d.peso / sum(d.peso) OVER (PARTITION BY d.tenant_id, d.mes, d.lote_id, d.fazenda_id) AS fracao
           FROM dias d
        )
 SELECT q.tenant_id,
    q.animal_id,
    g.lote_id AS lote_destino_id,
    g.fazenda_id AS fazenda_destino_id,
    g.mes,
    g.categoria_id,
    q.ate AS data,
    g.valor * q.fracao AS valor
   FROM parte q
     JOIN g ON g.tenant_id = q.tenant_id AND g.mes = q.mes AND NOT g.lote_id IS DISTINCT FROM q.lote_id AND NOT g.fazenda_id IS DISTINCT FROM q.fazenda_id;

CREATE OR REPLACE FUNCTION public.financeiro_dre(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_regime text DEFAULT 'COMPETENCIA'::text, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint, sem_categoria boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    ), transito AS (
        SELECT (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date AS data,
               (i->>'perda_transito')::numeric * COALESCE((i->>'custo_unitario')::numeric, 0) AS v
          FROM public.transferencias_estoque t CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
         WHERE t.tenant_id = v_t AND t.status = 'RECEBIDA' AND COALESCE((i->>'perda_transito')::numeric, 0) > 0
           AND (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR t.origem_fazenda_id = p_fazenda) AND v_cc IS NULL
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
        UNION ALL SELECT 'PERDA', 'Perdas e ajustes de estoque', data, v, false FROM transito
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

NOTIFY pgrst, 'reload schema';
