-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — custo por hora/km no MESMO período do uso medido (PCT-11 · FRO-01)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: combustível + oficina + depreciação de até 365 dias eram divididos pelo uso entre as
-- duas leituras de medidor da janela (às vezes só 2 meses), e o combustível do primeiro
-- abastecimento com leitura — que repôs o gasto ANTERIOR à leitura — entrava na conta. Trator de
-- R$ 300.000 com 3 leituras saía a R$ 342/h; o certo é ~R$ 36/h de combustível + depreciação.
--
-- Agora o custo é do TRECHO MEDIDO: da primeira à última leitura de medidor dos últimos 365 dias.
--   * combustível = abastecimentos DEPOIS da primeira leitura até a última (o primeiro fica de fora);
--   * oficina     = OS não canceladas com início depois da primeira leitura e até a última;
--   * depreciação = valor de compra ÷ vida útil ÷ 365 × dias do trecho (provisório: o PCT-28/FRO-03
--                   troca por depreciação por hora/km, com valor residual e fim da vida útil);
--   * uso         = última leitura − primeira leitura.
-- A janela é fixa em 365 dias (não depende da data de cadastro: máquina cadastrada hoje com
-- abastecimentos antigos também entra).
-- Só devolve custo por hora/km quando há base: pelo menos 3 leituras, trecho de 30 dias ou mais e
-- uso de 50 h (ou 1.000 km). Senão fica em branco e `motivo_sem_custo` diz por quê.
--
-- Colunas antigas mantidas (mesma ordem e tipo); novas no fim: data_ini_trecho, data_fim_trecho,
-- dias_trecho, motivo_sem_custo. Não reescreve apontamentos antigos (ver
-- supabase/scripts/recalcular_custo_apontamentos.sql). Idempotente.

CREATE OR REPLACE VIEW public.vw_frota_custo_maquina
WITH (security_invoker = true) AS
WITH base AS (
    SELECT m.id AS maquina_id, m.tenant_id, m.fazenda_id, m.nome, m.tipo_medidor, m.status,
           public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
           m.valor_compra, GREATEST(COALESCE(m.vida_util_anos, 5), 1) AS vida_util_anos,
           (timezone('America/Sao_Paulo', now()))::date AS hoje,
           365 AS dias_janela
      FROM public.maquinas m
), ext AS (
    -- primeira e última leitura de medidor da janela
    SELECT b.*,
           n.leituras,
           i.data AS t0, i.valor_medidor AS m0,
           f.data AS t1, f.valor_medidor AS m1
      FROM base b
      CROSS JOIN LATERAL (
          SELECT count(*) AS leituras FROM public.abastecimentos a
           WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL
             AND a.data > b.hoje - b.dias_janela
      ) n
      LEFT JOIN LATERAL (
          SELECT a.data, a.valor_medidor FROM public.abastecimentos a
           WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL
             AND a.data > b.hoje - b.dias_janela
           ORDER BY a.data, a.valor_medidor, a.created_at LIMIT 1
      ) i ON true
      LEFT JOIN LATERAL (
          SELECT a.data, a.valor_medidor FROM public.abastecimentos a
           WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL
             AND a.data > b.hoje - b.dias_janela
           ORDER BY a.data DESC, a.valor_medidor DESC, a.created_at DESC LIMIT 1
      ) f ON true
), calc AS (
    SELECT e.*,
           CASE WHEN e.leituras >= 2 THEN e.t1 - e.t0 END AS dias_trecho,
           CASE WHEN e.leituras >= 2 THEN e.m1 - e.m0 END AS uso_trecho,
           CASE WHEN e.leituras >= 2 THEN COALESCE((
               SELECT sum(a.valor_total) FROM public.abastecimentos a
                WHERE a.maquina_id = e.maquina_id
                  AND (a.data > e.t0 OR (a.data = e.t0 AND a.valor_medidor > e.m0))
                  AND a.data <= e.t1), 0) ELSE 0 END AS combustivel,
           CASE WHEN e.leituras >= 2 THEN COALESCE((
               SELECT sum(a.litros) FROM public.abastecimentos a
                WHERE a.maquina_id = e.maquina_id
                  AND (a.data > e.t0 OR (a.data = e.t0 AND a.valor_medidor > e.m0))
                  AND a.data <= e.t1), 0) ELSE 0 END AS litros,
           CASE WHEN e.leituras >= 2 THEN COALESCE((
               SELECT sum(o.custo) FROM public.manutencao_frota o
                WHERE o.maquina_id = e.maquina_id AND o.status <> 'cancelled'
                  AND o.data_inicio > e.t0 AND o.data_inicio <= e.t1), 0) ELSE 0 END AS manutencao
      FROM ext e
), fin AS (
    SELECT c.*,
           CASE WHEN c.leituras >= 2
                THEN COALESCE(c.valor_compra, 0) / c.vida_util_anos / 365 * c.dias_trecho
                ELSE 0 END AS deprec,
           CASE
               WHEN c.leituras < 3 THEN 'POUCAS_LEITURAS'
               WHEN c.dias_trecho < 30 THEN 'TRECHO_CURTO'
               WHEN COALESCE(c.uso_trecho, 0) < CASE WHEN c.usa_km THEN 1000 ELSE 50 END THEN 'USO_BAIXO'
           END AS motivo
      FROM calc c
)
SELECT f.maquina_id, f.tenant_id, f.fazenda_id, f.nome AS maquina_nome, f.status AS maquina_status,
       f.usa_km, f.dias_janela,
       round(f.combustivel, 2) AS combustivel,
       round(f.litros, 1) AS litros,
       round(f.manutencao, 2) AS manutencao,
       round(f.deprec, 2) AS depreciacao,
       round(f.combustivel + f.manutencao + f.deprec, 2) AS custo_total,
       f.leituras,
       CASE WHEN f.leituras >= 2 AND COALESCE(f.uso_trecho, 0) > 0 THEN f.uso_trecho END AS uso,
       CASE WHEN f.motivo IS NULL THEN round((f.combustivel + f.manutencao + f.deprec) / f.uso_trecho, 2) END AS custo_por_unidade,
       CASE WHEN f.motivo IS NULL THEN round((f.combustivel + f.manutencao) / f.uso_trecho, 2) END AS custo_variavel_por_unidade,
       CASE WHEN f.motivo IS NULL AND NOT f.usa_km THEN round((f.combustivel + f.manutencao + f.deprec) / f.uso_trecho, 2) END AS custo_hora,
       CASE WHEN f.leituras >= 2 THEN f.t0 END AS data_ini_trecho,
       CASE WHEN f.leituras >= 2 THEN f.t1 END AS data_fim_trecho,
       f.dias_trecho,
       f.motivo AS motivo_sem_custo
  FROM fin f;

GRANT SELECT ON public.vw_frota_custo_maquina TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
