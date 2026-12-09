-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — faixas do alerta de consumo por máquina (PCT-11 · FRO-02)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- O consumo é medido de tanque cheio a tanque cheio (L/h para horímetro, km/L para hodômetro) e
-- comparado com a meta da máquina (`consumo_estimado`). O desvio "pior" (mais litros por hora ou
-- menos km por litro) é classificado por faixas que cada máquina pode ajustar:
--   até `consumo_alerta_atencao_pct` (padrão 10%)  → dentro do esperado
--   até `consumo_alerta_alto_pct`    (padrão 20%)  → atenção
--   acima disso                                    → consumo alto
-- (desvio melhor que a meta por mais de `consumo_alerta_alto_pct` → consumo baixo: confira a leitura).
-- Idempotente.

ALTER TABLE public.maquinas
    ADD COLUMN IF NOT EXISTS consumo_alerta_atencao_pct numeric NOT NULL DEFAULT 10,
    ADD COLUMN IF NOT EXISTS consumo_alerta_alto_pct numeric NOT NULL DEFAULT 20;

ALTER TABLE public.maquinas DROP CONSTRAINT IF EXISTS maquinas_consumo_faixas_chk;
ALTER TABLE public.maquinas ADD CONSTRAINT maquinas_consumo_faixas_chk
    CHECK (consumo_alerta_atencao_pct >= 0 AND consumo_alerta_alto_pct >= consumo_alerta_atencao_pct
           AND consumo_alerta_alto_pct <= 100);

COMMENT ON COLUMN public.maquinas.consumo_alerta_atencao_pct IS
    'Desvio (%) da meta de consumo até o qual o consumo é "dentro do esperado"; acima disso é atenção.';
COMMENT ON COLUMN public.maquinas.consumo_alerta_alto_pct IS
    'Desvio (%) da meta de consumo acima do qual é "consumo alto" (e abaixo do negativo, "consumo baixo").';

NOTIFY pgrst, 'reload schema';
