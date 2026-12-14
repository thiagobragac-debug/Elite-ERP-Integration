-- PCT-28 (repasse do PCT-24): o custo por hora/km soma as saídas de estoque lançadas para a máquina.
-- Coluna nova no fim da visão: insumos_estoque. Idempotente.

CREATE OR REPLACE VIEW public.vw_frota_custo_maquina WITH (security_invoker = true) AS
 WITH base AS (
         SELECT m.id AS maquina_id,
            m.tenant_id,
            m.fazenda_id,
            m.nome,
            m.tipo_medidor,
            m.status,
            fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
            m.valor_compra,
            public.fn_frota_depreciacao_unidade(m.id) AS deprec_unidade,
            COALESCE(m.vida_util_uso, d.vida_util_uso) AS vida_util_uso,
            COALESCE(m.valor_residual_pct, d.valor_residual_pct) AS residual_pct,
            (CASE WHEN fn_maquina_usa_km(m.tipo_medidor) THEN m.quilometragem_atual ELSE m.horimetro_atual END
              - COALESCE(m.medidor_aquisicao, 0)) AS uso_desde_compra,
            timezone('America/Sao_Paulo'::text, now())::date AS hoje,
            365 AS dias_janela
           FROM maquinas m
           CROSS JOIN LATERAL public.fn_frota_depreciacao_padrao(m.tipo, m.tipo_medidor) d
        ), ext AS (
         SELECT b.*,
            n.leituras,
            i.data AS t0,
            i.valor_medidor AS m0,
            f_1.data AS t1,
            f_1.valor_medidor AS m1
           FROM base b
             CROSS JOIN LATERAL ( SELECT count(*) AS leituras
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela)) n
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela)
                  ORDER BY a.data, a.valor_medidor, a.created_at
                 LIMIT 1) i ON true
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL AND a.data > (b.hoje - b.dias_janela)
                  ORDER BY a.data DESC, a.valor_medidor DESC, a.created_at DESC
                 LIMIT 1) f_1 ON true
        ), calc AS (
         SELECT e.*,
                CASE WHEN e.leituras >= 2 THEN e.t1 - e.t0 ELSE NULL::integer END AS dias_trecho,
                CASE WHEN e.leituras >= 2 THEN e.m1 - e.m0 ELSE NULL::numeric END AS uso_trecho,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(a.valor_total) AS sum
                       FROM abastecimentos a
                      WHERE a.maquina_id = e.maquina_id AND (a.data > e.t0 OR a.data = e.t0 AND a.valor_medidor > e.m0) AND a.data <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS combustivel,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(a.litros) AS sum
                       FROM abastecimentos a
                      WHERE a.maquina_id = e.maquina_id AND (a.data > e.t0 OR a.data = e.t0 AND a.valor_medidor > e.m0) AND a.data <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS litros,
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(o.custo) AS sum
                       FROM manutencao_frota o
                      WHERE o.maquina_id = e.maquina_id AND o.status <> 'cancelled'::text AND o.data_inicio > e.t0 AND o.data_inicio <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS manutencao,
                -- PCT-24 -> PCT-28: saídas de estoque lançadas para a máquina (graxa, filtro, insumo avulso) no mesmo trecho.
                -- Fora: estornadas, peças de OS (a manutenção já lança) e combustível (já está nos abastecimentos).
                CASE
                    WHEN e.leituras >= 2 THEN COALESCE(( SELECT sum(s.quantidade * COALESCE(s.custo_unitario, 0)) AS sum
                       FROM movimentacoes_estoque s
                      WHERE s.maquina_id = e.maquina_id AND s.tipo = 'SAIDA'::text AND s.deleted_at IS NULL
                        AND COALESCE(s.observacao, '') NOT LIKE 'manutencao_item:%'
                        AND COALESCE(s.observacao, '') NOT LIKE 'abastecimento_id:%'
                        AND COALESCE(s.observacao, '') NOT LIKE 'estorno_de:%'
                        AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x WHERE x.tenant_id = s.tenant_id AND x.observacao = ('estorno_de:' || s.id::text))
                        AND s.data_movimentacao > e.t0 AND s.data_movimentacao <= e.t1), 0::numeric)
                    ELSE 0::numeric
                END AS insumos
           FROM ext e
        ), fin AS (
         SELECT c.*,
                -- FRO-03: depreciação por hora/km × uso do trecho (0 se a máquina já está toda depreciada)
                CASE
                    WHEN c.leituras >= 2 THEN c.deprec_unidade * GREATEST(COALESCE(c.uso_trecho, 0), 0)
                    ELSE 0::numeric
                END AS deprec,
                CASE
                    WHEN c.leituras < 3 THEN 'POUCAS_LEITURAS'::text
                    WHEN c.dias_trecho < 30 THEN 'TRECHO_CURTO'::text
                    WHEN COALESCE(c.uso_trecho, 0::numeric) <
                    CASE WHEN c.usa_km THEN 1000 ELSE 50 END::numeric THEN 'USO_BAIXO'::text
                    ELSE NULL::text
                END AS motivo
           FROM calc c
        )
 SELECT maquina_id,
    tenant_id,
    fazenda_id,
    nome AS maquina_nome,
    status AS maquina_status,
    usa_km,
    dias_janela,
    round(combustivel, 2) AS combustivel,
    round(litros, 1) AS litros,
    round(manutencao, 2) AS manutencao,
    round(deprec, 2) AS depreciacao,
    round(combustivel + manutencao + insumos + deprec, 2) AS custo_total,
    leituras,
        CASE
            WHEN leituras >= 2 AND COALESCE(uso_trecho, 0::numeric) > 0::numeric THEN uso_trecho
            ELSE NULL::numeric
        END AS uso,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + insumos + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_por_unidade,
        CASE
            WHEN motivo IS NULL THEN round((combustivel + manutencao + insumos) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_variavel_por_unidade,
        CASE
            WHEN motivo IS NULL AND NOT usa_km THEN round((combustivel + manutencao + insumos + deprec) / uso_trecho, 2)
            ELSE NULL::numeric
        END AS custo_hora,
        CASE WHEN leituras >= 2 THEN t0 ELSE NULL::date END AS data_ini_trecho,
        CASE WHEN leituras >= 2 THEN t1 ELSE NULL::date END AS data_fim_trecho,
    dias_trecho,
    motivo AS motivo_sem_custo,
    -- novos (PCT-28)
    round(deprec_unidade, 4) AS depreciacao_por_unidade,
    (deprec_unidade = 0 AND COALESCE(valor_compra, 0) > 0
       AND COALESCE(vida_util_uso, 0) > 0 AND uso_desde_compra >= vida_util_uso) AS depreciada,
    vida_util_uso,
    residual_pct AS valor_residual_pct,
    round(insumos, 2) AS insumos_estoque
   FROM fin f;
