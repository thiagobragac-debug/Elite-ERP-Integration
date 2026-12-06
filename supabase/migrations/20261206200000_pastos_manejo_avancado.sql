-- Pastos: recursos avançados de manejo.
--  * data_inicio_rotacao   -> base do calendário de rotação (piquete atual / próxima troca)
--  * nivel_degradacao      -> escala 1-4 (1 sem sinais, 2 leve, 3 moderada, 4 severa); NULL = não avaliado
--  * custo_formacao_ha     -> R$/ha investido na formação/reforma
--  * custo_manutencao_ha_ano -> R$/ha/ano de manutenção (adubação, roçada, cerca...)
--  * poligono              -> contorno importado de KML: array JSON de [latitude, longitude]
-- Todas as colunas são opcionais e idempotentes (IF NOT EXISTS); nenhuma regra existente muda.

ALTER TABLE public.pastos
  ADD COLUMN IF NOT EXISTS data_inicio_rotacao date,
  ADD COLUMN IF NOT EXISTS nivel_degradacao smallint,
  ADD COLUMN IF NOT EXISTS custo_formacao_ha numeric(12, 2),
  ADD COLUMN IF NOT EXISTS custo_manutencao_ha_ano numeric(12, 2),
  ADD COLUMN IF NOT EXISTS poligono jsonb;

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pastos_nivel_degradacao_chk') THEN
    ALTER TABLE public.pastos
      ADD CONSTRAINT pastos_nivel_degradacao_chk
      CHECK (nivel_degradacao IS NULL OR nivel_degradacao BETWEEN 1 AND 4) NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pastos_custos_chk') THEN
    ALTER TABLE public.pastos
      ADD CONSTRAINT pastos_custos_chk
      CHECK (
        (custo_formacao_ha IS NULL OR custo_formacao_ha >= 0)
        AND (custo_manutencao_ha_ano IS NULL OR custo_manutencao_ha_ano >= 0)
      ) NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'pastos_poligono_chk') THEN
    ALTER TABLE public.pastos
      ADD CONSTRAINT pastos_poligono_chk
      CHECK (poligono IS NULL OR (jsonb_typeof(poligono) = 'array' AND jsonb_array_length(poligono) >= 3)) NOT VALID;
  END IF;
END $$;

COMMENT ON COLUMN public.pastos.nivel_degradacao IS '1 sem sinais, 2 leve, 3 moderada, 4 severa; NULL = não avaliado';
COMMENT ON COLUMN public.pastos.poligono IS 'Contorno do pasto: [[lat,lng], ...] (mínimo 3 pontos), importado de KML';
