-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — corrige apontamentos de frete de VENDA que ficaram com lote (PCT-11 · FRO-04)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Depois de 20261220120000, o frete de VENDA com caminhão próprio grava o apontamento sem lote.
-- Esta migration limpa o lote dos apontamentos antigos desses fretes, que hoje encarecem o custo
-- dos animais que ficaram no lote. O lote continua em frota_fretes.lote_id.
--
-- ANTES DE APLICAR, conferir a contagem (em 09/12/2026 no banco vivo: 0 apontamentos afetados):
--   select count(*), coalesce(sum(a.custo_total), 0) as custo_que_sai_do_lote
--     from frota_fretes f join frota_apontamentos a on a.id = f.apontamento_id
--    where f.tipo = 'VENDA' and a.lote_id is not null;
-- Idempotente (só mexe em quem ainda tem lote).

UPDATE public.frota_apontamentos a
   SET lote_id = NULL
  FROM public.frota_fretes f
 WHERE f.apontamento_id = a.id
   AND f.tipo = 'VENDA'
   AND a.lote_id IS NOT NULL;
