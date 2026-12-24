-- LOTE 7: a trava de metas do lote (20270428200000) barrava o próprio sistema.
-- Um CHECK vale para todo UPDATE: a compra que recalcula o peso médio de entrada acima do peso-alvo era recusada
-- com erro técnico, e um lote antigo com meta fora da faixa ficava congelado (nem mudar de pasto podia).
-- Passa a ser gatilho: confere só a meta que está sendo digitada, com mensagem clara. Mesmas faixas de
-- src/utils/limitesZootecnicos.ts. Zero ou nulo = não informado.
SET LOCAL lock_timeout = '8s';

ALTER TABLE public.lotes
  DROP CONSTRAINT IF EXISTS lotes_metas_peso_chk,
  DROP CONSTRAINT IF EXISTS lotes_metas_gmd_chk,
  DROP CONSTRAINT IF EXISTS lotes_metas_rendimento_chk;

CREATE OR REPLACE FUNCTION public.trg_lotes_metas_possiveis()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  IF TG_OP = 'INSERT' OR NEW.peso_alvo IS DISTINCT FROM OLD.peso_alvo OR NEW.peso_entrada IS DISTINCT FROM OLD.peso_entrada THEN
    IF COALESCE(NEW.peso_entrada, 0) < 0 OR COALESCE(NEW.peso_alvo, 0) < 0 THEN
      RAISE EXCEPTION 'O peso de entrada e o peso de saída do lote não podem ser negativos.' USING ERRCODE = '23514';
    END IF;
  END IF;
  -- Peso de saída abaixo do de entrada: vale para quem digita a meta. A compra que muda a média de entrada
  -- (função do servidor) não é recusada; a meta fica para a pessoa rever.
  IF (TG_OP = 'INSERT' OR NEW.peso_alvo IS DISTINCT FROM OLD.peso_alvo
      OR (NEW.peso_entrada IS DISTINCT FROM OLD.peso_entrada AND current_user IN ('authenticated', 'anon')))
     AND COALESCE(NEW.peso_entrada, 0) > 0 AND COALESCE(NEW.peso_alvo, 0) > 0 AND NEW.peso_alvo < NEW.peso_entrada THEN
    RAISE EXCEPTION 'O peso de saída do lote (% kg) não pode ser menor que o de entrada (% kg).',
      replace(NEW.peso_alvo::text, '.', ','), replace(NEW.peso_entrada::text, '.', ',') USING ERRCODE = '23514';
  END IF;
  IF (TG_OP = 'INSERT' OR NEW.gmd_alvo IS DISTINCT FROM OLD.gmd_alvo)
     AND COALESCE(NEW.gmd_alvo, 0) <> 0 AND NEW.gmd_alvo NOT BETWEEN 0.05 AND 2.5 THEN
    RAISE EXCEPTION 'A meta de ganho diário do lote precisa ficar entre 0,05 e 2,5 kg por dia.' USING ERRCODE = '23514';
  END IF;
  IF (TG_OP = 'INSERT' OR NEW.meta_rendimento_carcaca IS DISTINCT FROM OLD.meta_rendimento_carcaca)
     AND COALESCE(NEW.meta_rendimento_carcaca, 0) <> 0 AND NEW.meta_rendimento_carcaca NOT BETWEEN 40 AND 65 THEN
    RAISE EXCEPTION 'A meta de rendimento de carcaça precisa ficar entre 40%% e 65%%.' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$function$;

REVOKE ALL ON FUNCTION public.trg_lotes_metas_possiveis() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_lotes_metas_possiveis ON public.lotes;
CREATE TRIGGER trg_lotes_metas_possiveis
  BEFORE INSERT OR UPDATE OF peso_entrada, peso_alvo, gmd_alvo, meta_rendimento_carcaca ON public.lotes
  FOR EACH ROW EXECUTE FUNCTION public.trg_lotes_metas_possiveis();
