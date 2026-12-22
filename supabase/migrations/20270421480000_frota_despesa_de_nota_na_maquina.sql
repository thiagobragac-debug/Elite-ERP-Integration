-- EST-29: despesa de nota apropriada a uma máquina entra no custo dela e sai do rateio do rebanho.
ALTER TABLE public.contas_pagar ADD COLUMN IF NOT EXISTS maquina_id uuid REFERENCES public.maquinas(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_maquina ON public.contas_pagar (maquina_id) WHERE maquina_id IS NOT NULL;

CREATE OR REPLACE VIEW public.vw_titulos_rateaveis WITH (security_invoker=true) AS
SELECT id,
    tenant_id,
    fazenda_id,
    lote_id,
    categoria_id,
    COALESCE(valor_original, valor_total) AS valor,
    fn_titulo_competencia(data_emissao, created_at) AS competencia
   FROM contas_pagar c
  WHERE ((upper(COALESCE(status, ''::text)) <> 'CANCELADO'::text) AND (compra_id IS NULL) AND (maquina_id IS NULL) AND (financiamento_id IS NULL) AND (tipo_retencao IS NULL) AND (NOT (EXISTS ( SELECT 1
           FROM categorias_sistema k
          WHERE ((k.id = c.categoria_id) AND (lower(btrim(k.nome)) = 'compra de animais'::text))))) AND (NOT (EXISTS ( SELECT 1
           FROM abastecimentos a
          WHERE (a.conta_pagar_id = c.id)))) AND (NOT (EXISTS ( SELECT 1
           FROM manutencao_frota o
          WHERE (o.conta_pagar_id = c.id)))) AND (NOT (EXISTS ( SELECT 1
           FROM frota_fretes f
          WHERE (f.conta_pagar_id = c.id)))) AND (NOT (EXISTS ( SELECT 1
           FROM notas_entrada_itens i
          WHERE ((i.nota_id = c.nota_entrada_id) AND i.is_storable)))));

CREATE OR REPLACE VIEW public.vw_frota_custo_maquina WITH (security_invoker=true) AS
WITH base AS (
         SELECT m.id AS maquina_id,
            m.tenant_id,
            m.fazenda_id,
            m.nome,
            m.tipo_medidor,
            m.status,
            fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
            m.valor_compra,
            fn_frota_depreciacao_unidade(m.id) AS deprec_unidade,
            COALESCE(m.vida_util_uso, d.vida_util_uso) AS vida_util_uso,
            COALESCE(m.valor_residual_pct, d.valor_residual_pct) AS residual_pct,
            ((
                CASE
                    WHEN fn_maquina_usa_km(m.tipo_medidor) THEN m.quilometragem_atual
                    ELSE m.horimetro_atual
                END + COALESCE(m.medidor_deslocamento, (0)::numeric)) - COALESCE(m.medidor_aquisicao, (0)::numeric)) AS uso_desde_compra,
            (timezone('America/Sao_Paulo'::text, now()))::date AS hoje,
            365 AS dias_janela
           FROM (maquinas m
             CROSS JOIN LATERAL fn_frota_depreciacao_padrao(m.tipo, m.tipo_medidor) d(vida_util_uso, valor_residual_pct))
        ), ext AS (
         SELECT b.maquina_id,
            b.tenant_id,
            b.fazenda_id,
            b.nome,
            b.tipo_medidor,
            b.status,
            b.usa_km,
            b.valor_compra,
            b.deprec_unidade,
            b.vida_util_uso,
            b.residual_pct,
            b.uso_desde_compra,
            b.hoje,
            b.dias_janela,
            n.leituras,
            i.data AS t0,
            i.valor_medidor AS m0,
            f_1.data AS t1,
            f_1.valor_medidor AS m1
           FROM (((base b
             CROSS JOIN LATERAL ( SELECT count(*) AS leituras
                   FROM abastecimentos a
                  WHERE ((a.maquina_id = b.maquina_id) AND (a.valor_medidor IS NOT NULL) AND (a.data > (b.hoje - b.dias_janela)) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at))) n)
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE ((a.maquina_id = b.maquina_id) AND (a.valor_medidor IS NOT NULL) AND (a.data > (b.hoje - b.dias_janela)) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at))
                  ORDER BY a.data, a.valor_medidor, a.created_at
                 LIMIT 1) i ON (true))
             LEFT JOIN LATERAL ( SELECT a.data,
                    a.valor_medidor
                   FROM abastecimentos a
                  WHERE ((a.maquina_id = b.maquina_id) AND (a.valor_medidor IS NOT NULL) AND (a.data > (b.hoje - b.dias_janela)) AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at))
                  ORDER BY a.data DESC, a.valor_medidor DESC, a.created_at DESC
                 LIMIT 1) f_1 ON (true))
        ), calc AS (
         SELECT e.maquina_id,
            e.tenant_id,
            e.fazenda_id,
            e.nome,
            e.tipo_medidor,
            e.status,
            e.usa_km,
            e.valor_compra,
            e.deprec_unidade,
            e.vida_util_uso,
            e.residual_pct,
            e.uso_desde_compra,
            e.hoje,
            e.dias_janela,
            e.leituras,
            e.t0,
            e.m0,
            e.t1,
            e.m1,
                CASE
                    WHEN (e.leituras >= 2) THEN (e.t1 - e.t0)
                    ELSE NULL::integer
                END AS dias_trecho,
                CASE
                    WHEN (e.leituras >= 2) THEN (e.m1 - e.m0)
                    ELSE NULL::numeric
                END AS uso_trecho,
                CASE
                    WHEN (e.leituras >= 2) THEN COALESCE(( SELECT sum(a.valor_total) AS sum
                       FROM abastecimentos a
                      WHERE ((a.maquina_id = e.maquina_id) AND ((a.data > e.t0) OR ((a.data = e.t0) AND (a.valor_medidor > e.m0))) AND (a.data <= e.t1))), (0)::numeric)
                    ELSE (0)::numeric
                END AS combustivel,
                CASE
                    WHEN (e.leituras >= 2) THEN COALESCE(( SELECT sum(a.litros) AS sum
                       FROM abastecimentos a
                      WHERE ((a.maquina_id = e.maquina_id) AND ((a.data > e.t0) OR ((a.data = e.t0) AND (a.valor_medidor > e.m0))) AND (a.data <= e.t1))), (0)::numeric)
                    ELSE (0)::numeric
                END AS litros,
                CASE
                    WHEN (e.leituras >= 2) THEN COALESCE(( SELECT sum(o.custo) AS sum
                       FROM manutencao_frota o
                      WHERE ((o.maquina_id = e.maquina_id) AND (o.status <> 'cancelled'::text) AND (o.data_inicio > e.t0) AND (o.data_inicio <= e.t1))), (0)::numeric)
                    ELSE (0)::numeric
                END AS manutencao,
                CASE
                    WHEN (e.leituras >= 2) THEN COALESCE(( SELECT sum((s.quantidade * COALESCE(s.custo_unitario, (0)::numeric))) AS sum
                       FROM movimentacoes_estoque s
                      WHERE ((s.maquina_id = e.maquina_id) AND (s.tipo = 'SAIDA'::text) AND (s.deleted_at IS NULL) AND (COALESCE(s.observacao, ''::text) !~~ 'manutencao_item:%'::text) AND (COALESCE(s.observacao, ''::text) !~~ 'abastecimento_id:%'::text) AND (COALESCE(s.observacao, ''::text) !~~ 'estorno_de:%'::text) AND (NOT (EXISTS ( SELECT 1
                               FROM movimentacoes_estoque x
                              WHERE ((x.tenant_id = s.tenant_id) AND (x.observacao = ('estorno_de:'::text || (s.id)::text)))))) AND (s.data_movimentacao > e.t0) AND (s.data_movimentacao <= e.t1))), (0)::numeric)
                    ELSE (0)::numeric
                END AS insumos,
                CASE
                    WHEN (e.leituras >= 2) THEN COALESCE(( SELECT sum(COALESCE(cp.valor_original, cp.valor_total)) AS sum
                       FROM contas_pagar cp
                      WHERE ((cp.maquina_id = e.maquina_id) AND (upper(COALESCE(cp.status, ''::text)) <> 'CANCELADO'::text) AND (fn_titulo_competencia(cp.data_emissao, cp.created_at) > e.t0) AND (fn_titulo_competencia(cp.data_emissao, cp.created_at) <= e.t1))), (0)::numeric)
                    ELSE (0)::numeric
                END AS despesas
           FROM ext e
        ), fin AS (
         SELECT c.maquina_id,
            c.tenant_id,
            c.fazenda_id,
            c.nome,
            c.tipo_medidor,
            c.status,
            c.usa_km,
            c.valor_compra,
            c.deprec_unidade,
            c.vida_util_uso,
            c.residual_pct,
            c.uso_desde_compra,
            c.hoje,
            c.dias_janela,
            c.leituras,
            c.t0,
            c.m0,
            c.t1,
            c.m1,
            c.dias_trecho,
            c.uso_trecho,
            c.combustivel,
            c.litros,
            c.manutencao,
            c.insumos,
            c.despesas,
                CASE
                    WHEN (c.leituras >= 2) THEN (c.deprec_unidade * GREATEST(COALESCE(c.uso_trecho, (0)::numeric), (0)::numeric))
                    ELSE (0)::numeric
                END AS deprec,
                CASE
                    WHEN (c.leituras < 3) THEN 'POUCAS_LEITURAS'::text
                    WHEN (c.dias_trecho < 30) THEN 'TRECHO_CURTO'::text
                    WHEN (COALESCE(c.uso_trecho, (0)::numeric) < (
                    CASE
                        WHEN c.usa_km THEN 1000
                        ELSE 50
                    END)::numeric) THEN 'USO_BAIXO'::text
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
    round((((combustivel + manutencao) + insumos + despesas) + deprec), 2) AS custo_total,
    leituras,
        CASE
            WHEN ((leituras >= 2) AND (COALESCE(uso_trecho, (0)::numeric) > (0)::numeric)) THEN uso_trecho
            ELSE NULL::numeric
        END AS uso,
        CASE
            WHEN (motivo IS NULL) THEN round(((((combustivel + manutencao) + insumos + despesas) + deprec) / uso_trecho), 2)
            ELSE NULL::numeric
        END AS custo_por_unidade,
        CASE
            WHEN (motivo IS NULL) THEN round((((combustivel + manutencao) + insumos + despesas) / uso_trecho), 2)
            ELSE NULL::numeric
        END AS custo_variavel_por_unidade,
        CASE
            WHEN ((motivo IS NULL) AND (NOT usa_km)) THEN round(((((combustivel + manutencao) + insumos + despesas) + deprec) / uso_trecho), 2)
            ELSE NULL::numeric
        END AS custo_hora,
        CASE
            WHEN (leituras >= 2) THEN t0
            ELSE NULL::date
        END AS data_ini_trecho,
        CASE
            WHEN (leituras >= 2) THEN t1
            ELSE NULL::date
        END AS data_fim_trecho,
    dias_trecho,
    motivo AS motivo_sem_custo,
    round(deprec_unidade, 4) AS depreciacao_por_unidade,
    ((deprec_unidade = (0)::numeric) AND (COALESCE(valor_compra, (0)::numeric) > (0)::numeric) AND (COALESCE(vida_util_uso, (0)::numeric) > (0)::numeric) AND (uso_desde_compra >= vida_util_uso)) AS depreciada,
    vida_util_uso,
    residual_pct AS valor_residual_pct,
    round(insumos, 2) AS insumos_estoque,
    round(despesas, 2) AS despesas_notas
   FROM fin f;
