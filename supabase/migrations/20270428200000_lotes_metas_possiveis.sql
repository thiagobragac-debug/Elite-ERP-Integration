-- LOTE 6 / V-02: metas de lote impossíveis (saída menor que entrada, GMD de 9 kg/dia, rendimento de 90%).
-- Mesmas faixas de src/utils/limitesZootecnicos.ts. Zero ou nulo = não informado (a tela grava 0).
-- NOT VALID: vale para todo INSERT e UPDATE a partir de agora e não reprova linha antiga; conferido em
-- 23/12/2026 que só um lote do tenant de teste está fora. Peso igual é aceito: vaca em manutenção.
ALTER TABLE public.lotes
  DROP CONSTRAINT IF EXISTS lotes_metas_peso_chk,
  DROP CONSTRAINT IF EXISTS lotes_metas_gmd_chk,
  DROP CONSTRAINT IF EXISTS lotes_metas_rendimento_chk;

ALTER TABLE public.lotes
  ADD CONSTRAINT lotes_metas_peso_chk CHECK (
    COALESCE(peso_entrada, 0) >= 0
    AND COALESCE(peso_alvo, 0) >= 0
    AND (COALESCE(peso_entrada, 0) = 0 OR COALESCE(peso_alvo, 0) = 0 OR peso_alvo >= peso_entrada)
  ) NOT VALID,
  ADD CONSTRAINT lotes_metas_gmd_chk CHECK (
    COALESCE(gmd_alvo, 0) = 0 OR gmd_alvo BETWEEN 0.05 AND 2.5
  ) NOT VALID,
  ADD CONSTRAINT lotes_metas_rendimento_chk CHECK (
    COALESCE(meta_rendimento_carcaca, 0) = 0 OR meta_rendimento_carcaca BETWEEN 40 AND 65
  ) NOT VALID;
