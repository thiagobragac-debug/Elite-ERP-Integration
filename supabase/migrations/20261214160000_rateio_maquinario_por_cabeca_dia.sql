-- ════════════════════════════════════════════════════════════════════════════════════════════
-- RATEIO DO MAQUINÁRIO DO LOTE POR CABEÇA-DIA
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: o custo dos apontamentos de um lote era dividido igualmente entre as cabeças ATIVAS
-- HOJE. Quem entrou ontem pagava o trato de meses atrás; quem saiu (vendido, baixado) deixava de
-- pagar o que já tinha consumido. Isso distorce o custo por @ no fechamento.
--
-- Regra nova: cada apontamento é dividido só entre os animais que estavam no lote NA DATA do
-- apontamento (cabeça-dia). Cada animal acumula a soma das suas fatias.
--
-- Presença do animal no lote (vw_frota_maquinario_animal), na ordem de confiança:
--   1. entrou por movimentação (histórico) -> fica até a próxima saída desse lote; sem saída,
--      até hoje se ainda está lá, ou até a baixa (baixa_data); animal que saiu sem registro de
--      saída conta só o dia da entrada.
--   2. saiu do lote sem registro de entrada -> estava lá desde o cadastro até a saída.
--   3. está no lote sem nunca ter sido movimentado para ele -> do cadastro até hoje/baixa.
-- Apontamento em data em que nenhum animal está registrado no lote (histórico incompleto) cai
-- na regra antiga (cabeças ativas hoje), para o custo não se perder.
-- Soma das fatias de um apontamento = custo do apontamento (conservação conferida no teste).
--
-- get_dashboard_custeio é ajustada por replace sobre a definição VIVA. Idempotente.

CREATE OR REPLACE VIEW public.vw_frota_maquinario_animal
WITH (security_invoker = true) AS
WITH ev_in AS (
    SELECT h.animal_id, h.lote_destino_id AS lote_id,
           (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS ini
      FROM public.historico_movimentacao_animal h
     WHERE h.lote_destino_id IS NOT NULL
),
ev_out AS (
    SELECT h.animal_id, h.lote_origem_id AS lote_id,
           (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d
      FROM public.historico_movimentacao_animal h
     WHERE h.lote_origem_id IS NOT NULL
),
estadias AS (
    SELECT a.tenant_id, a.id AS animal_id, e.lote_id, e.ini,
           COALESCE(
               (SELECT MIN(o.d) FROM ev_out o
                 WHERE o.animal_id = e.animal_id AND o.lote_id = e.lote_id AND o.d >= e.ini),
               CASE WHEN a.lote_id = e.lote_id
                    THEN COALESCE(a.baixa_data::date, (timezone('America/Sao_Paulo', now()))::date)
                    ELSE COALESCE(a.baixa_data::date, e.ini) END
           ) AS fim
      FROM ev_in e JOIN public.animais a ON a.id = e.animal_id
     WHERE a.deleted_at IS NULL
    UNION ALL
    SELECT a.tenant_id, a.id, o.lote_id,
           (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date, o.d
      FROM ev_out o JOIN public.animais a ON a.id = o.animal_id
     WHERE a.deleted_at IS NULL
       AND NOT EXISTS (SELECT 1 FROM ev_in e WHERE e.animal_id = o.animal_id AND e.lote_id = o.lote_id AND e.ini <= o.d)
    UNION ALL
    SELECT a.tenant_id, a.id, a.lote_id,
           (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date,
           COALESCE(a.baixa_data::date, (timezone('America/Sao_Paulo', now()))::date)
      FROM public.animais a
     WHERE a.deleted_at IS NULL AND a.lote_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM ev_in e WHERE e.animal_id = a.id AND e.lote_id = a.lote_id)
),
presenca AS (
    SELECT DISTINCT ap.id AS apontamento_id, ap.tenant_id, ap.lote_id, ap.custo_total, es.animal_id
      FROM public.frota_apontamentos ap
      JOIN estadias es ON es.lote_id = ap.lote_id AND es.tenant_id = ap.tenant_id
                      AND ap.data BETWEEN es.ini AND es.fim
     WHERE ap.lote_id IS NOT NULL AND ap.custo_total IS NOT NULL
)
SELECT p.tenant_id, p.animal_id, p.lote_id, p.apontamento_id,
       p.custo_total / count(*) OVER (PARTITION BY p.apontamento_id) AS custo_rateado
  FROM presenca p
UNION ALL
SELECT ap.tenant_id, a.id, ap.lote_id, ap.id,
       ap.custo_total / count(*) OVER (PARTITION BY ap.id)
  FROM public.frota_apontamentos ap
  JOIN public.animais a ON a.lote_id = ap.lote_id AND a.tenant_id = ap.tenant_id
                       AND a.deleted_at IS NULL AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
 WHERE ap.lote_id IS NOT NULL AND ap.custo_total IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM presenca p WHERE p.apontamento_id = ap.id);

COMMENT ON VIEW public.vw_frota_maquinario_animal IS 'Fatia do custo de cada apontamento de máquina por animal presente no lote na data (cabeça-dia).';
GRANT SELECT ON public.vw_frota_maquinario_animal TO authenticated, service_role;

DO $ajuste$
DECLARE
    v_def text;
    v_a1 text := $t$WITH maq_lote AS (
        -- maquinário apontado por lote, rateado por cabeça ativa
        SELECT ap.lote_id,
               SUM(ap.custo_total) / NULLIF((SELECT COUNT(*) FROM public.animais x
                                              WHERE x.lote_id = ap.lote_id AND x.tenant_id = v_auth_tenant
                                                AND x.deleted_at IS NULL
                                                AND UPPER(x.status) IN ('ATIVO', 'QUARENTENA')), 0) AS por_cabeca
        FROM public.frota_apontamentos ap
        WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL AND ap.custo_total IS NOT NULL
        GROUP BY ap.lote_id
    ),$t$;
    v_b1 text := $t$WITH maq_lote AS (
        -- maquinário apontado por lote, rateado por cabeça-dia (animais presentes na data)
        SELECT v.animal_id, SUM(v.custo_rateado) AS por_cabeca
        FROM public.vw_frota_maquinario_animal v
        WHERE v.tenant_id = v_auth_tenant
        GROUP BY v.animal_id
    ),$t$;
    v_a2 text := 'SELECT m.por_cabeca FROM maq_lote m WHERE m.lote_id = a.lote_id';
    v_b2 text := 'SELECT m.por_cabeca FROM maq_lote m WHERE m.animal_id = a.id';
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = 'get_dashboard_custeio';
    IF v_def IS NULL THEN
        RAISE EXCEPTION 'get_dashboard_custeio não existe.';
    END IF;
    IF position('vw_frota_maquinario_animal' IN v_def) > 0 THEN
        RETURN;  -- já ajustada
    END IF;
    IF position(v_a1 IN v_def) = 0 OR position(v_a2 IN v_def) = 0 THEN
        RAISE EXCEPTION 'get_dashboard_custeio mudou: não achei os pontos para ajustar. Revise esta migration.';
    END IF;
    v_def := replace(replace(v_def, v_a1, v_b1), v_a2, v_b2);
    EXECUTE v_def;
END
$ajuste$;

NOTIFY pgrst, 'reload schema';
