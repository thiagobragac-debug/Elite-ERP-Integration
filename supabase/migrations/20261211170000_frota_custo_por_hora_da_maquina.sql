-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — custo por hora (ou por km) de cada máquina
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: a reforma de pasto pedia `maquinas.custo_hora`, coluna que nunca existiu; o custo do
-- maquinário na reforma ficava sempre em zero. Nada na Frota dizia quanto custa uma hora de trator.
--
-- Regras (janela dos últimos 365 dias, ou desde o cadastro se a máquina é mais nova, mínimo 30):
--   * combustível  = soma do valor dos abastecimentos da janela;
--   * manutenção   = soma do custo das OS da janela (início na janela, canceladas fora), já com
--                    peças do almoxarifado + de fora + mão de obra;
--   * depreciação  = valor de compra ÷ vida útil (anos) ÷ 365 × dias da janela;
--   * uso          = maior leitura − menor leitura de medidor nos abastecimentos da janela
--                    (precisa de 2 leituras; sem isso o custo por unidade fica em branco, em vez
--                    de inventar horas);
--   * custo por unidade = (combustível + manutenção + depreciação) ÷ uso;
--   * custo_hora = o mesmo, só para máquina de horímetro (é o que a reforma de pasto usa).
-- Não inclui operador nem seguro: ainda não há cadastro deles no sistema.
-- Idempotente. Não apaga dados.

CREATE OR REPLACE VIEW public.vw_frota_custo_maquina
WITH (security_invoker = true) AS
WITH base AS (
    SELECT m.id AS maquina_id, m.tenant_id, m.fazenda_id, m.nome, m.tipo_medidor, m.status,
           public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
           m.valor_compra, GREATEST(COALESCE(m.vida_util_anos, 5), 1) AS vida_util_anos,
           (timezone('America/Sao_Paulo', now()))::date AS hoje,
           LEAST(365, GREATEST((timezone('America/Sao_Paulo', now()))::date - m.created_at::date, 30)) AS dias_janela
      FROM public.maquinas m
), calc AS (
    SELECT b.*,
           (b.hoje - b.dias_janela) AS inicio,
           COALESCE((SELECT sum(a.valor_total) FROM public.abastecimentos a
                      WHERE a.maquina_id = b.maquina_id AND a.data > b.hoje - b.dias_janela), 0) AS combustivel,
           COALESCE((SELECT sum(a.litros) FROM public.abastecimentos a
                      WHERE a.maquina_id = b.maquina_id AND a.data > b.hoje - b.dias_janela), 0) AS litros,
           COALESCE((SELECT sum(o.custo) FROM public.manutencao_frota o
                      WHERE o.maquina_id = b.maquina_id AND o.status <> 'cancelled'
                        AND o.data_inicio > b.hoje - b.dias_janela), 0) AS manutencao,
           (SELECT count(*) FROM public.abastecimentos a
             WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL
               AND a.data > b.hoje - b.dias_janela) AS leituras,
           (SELECT max(a.valor_medidor) - min(a.valor_medidor) FROM public.abastecimentos a
             WHERE a.maquina_id = b.maquina_id AND a.valor_medidor IS NOT NULL
               AND a.data > b.hoje - b.dias_janela) AS uso
      FROM base b
)
SELECT c.maquina_id, c.tenant_id, c.fazenda_id, c.nome AS maquina_nome, c.status AS maquina_status,
       c.usa_km, c.dias_janela,
       round(c.combustivel, 2) AS combustivel,
       round(c.litros, 1) AS litros,
       round(c.manutencao, 2) AS manutencao,
       round(COALESCE(c.valor_compra, 0) / c.vida_util_anos / 365 * c.dias_janela, 2) AS depreciacao,
       round(c.combustivel + c.manutencao + COALESCE(c.valor_compra, 0) / c.vida_util_anos / 365 * c.dias_janela, 2) AS custo_total,
       c.leituras,
       CASE WHEN c.leituras >= 2 AND COALESCE(c.uso, 0) > 0 THEN c.uso END AS uso,
       CASE WHEN c.leituras >= 2 AND COALESCE(c.uso, 0) > 0
            THEN round((c.combustivel + c.manutencao + COALESCE(c.valor_compra, 0) / c.vida_util_anos / 365 * c.dias_janela) / c.uso, 2)
       END AS custo_por_unidade,
       CASE WHEN c.leituras >= 2 AND COALESCE(c.uso, 0) > 0
            THEN round((c.combustivel + c.manutencao) / c.uso, 2)
       END AS custo_variavel_por_unidade,
       CASE WHEN NOT c.usa_km AND c.leituras >= 2 AND COALESCE(c.uso, 0) > 0
            THEN round((c.combustivel + c.manutencao + COALESCE(c.valor_compra, 0) / c.vida_util_anos / 365 * c.dias_janela) / c.uso, 2)
       END AS custo_hora
  FROM calc c;

GRANT SELECT ON public.vw_frota_custo_maquina TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
