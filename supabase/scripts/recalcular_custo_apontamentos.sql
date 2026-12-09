-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — recalcular o custo congelado dos apontamentos de uso (PCT-11 · FRO-01)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- O custo por hora/km é congelado em cada apontamento (frota_apontamentos.custo_unitario) no dia
-- do lançamento. Antes da correção do FRO-01 esse número saía inflado (custo de 365 dias ÷ uso de
-- poucos dias). Este script NÃO muda nada sozinho:
--
--   1) rode como está → só lista (SIMULAÇÃO): apontamento, custo antigo, custo novo e a diferença;
--   2) revise a lista. Apontamentos com custo digitado à mão aparecem junto (o sistema não
--      distingue): tire da lista trocando o filtro, se for o caso;
--   3) para gravar, troque `v_aplicar := false` por `true` na linha marcada e rode de novo.
--
-- Só entram apontamentos cuja máquina hoje tem custo por hora/km calculado (3+ leituras, 30+ dias
-- e uso mínimo). Sem base de cálculo, o apontamento antigo fica como está.
-- Rodar: npx supabase db query --linked -f supabase/scripts/recalcular_custo_apontamentos.sql

-- 1) SIMULAÇÃO
SELECT a.id AS apontamento, m.nome AS maquina, a.data, a.uso,
       a.custo_unitario AS custo_antigo, c.custo_por_unidade AS custo_novo,
       round(c.custo_por_unidade - a.custo_unitario, 2) AS diferenca_por_unidade,
       a.custo_total AS custo_total_antigo, round(a.uso * c.custo_por_unidade, 2) AS custo_total_novo
  FROM public.frota_apontamentos a
  JOIN public.maquinas m ON m.id = a.maquina_id
  JOIN public.vw_frota_custo_maquina c ON c.maquina_id = a.maquina_id
 WHERE c.custo_por_unidade IS NOT NULL
   AND a.custo_unitario IS DISTINCT FROM c.custo_por_unidade
 ORDER BY m.nome, a.data;

-- 2) APLICAÇÃO (só com v_aplicar = true)
DO $$
DECLARE
    v_aplicar boolean := false;   -- ← troque por true para gravar
    v_n integer;
BEGIN
    IF NOT v_aplicar THEN
        RAISE NOTICE 'Simulação: nada foi gravado. Troque v_aplicar por true para aplicar.';
        RETURN;
    END IF;
    UPDATE public.frota_apontamentos a
       SET custo_unitario = c.custo_por_unidade
      FROM public.vw_frota_custo_maquina c
     WHERE c.maquina_id = a.maquina_id
       AND c.custo_por_unidade IS NOT NULL
       AND a.custo_unitario IS DISTINCT FROM c.custo_por_unidade;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'Apontamentos recalculados: %', v_n;
END $$;
