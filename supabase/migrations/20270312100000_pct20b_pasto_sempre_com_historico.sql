-- PCT-20b / REB-04 (parte do pasto) — troca de pasto sempre com histórico.
-- O PCT-19 entregou mover_animais_de_pasto (REB-13), que grava pasto_movimentacoes. Esta migration cobre
-- o resto: qualquer UPDATE direto de animais.pasto_id (importação, RPCs antigas, SQL) ganha a linha de
-- histórico no fim da transação, a menos que a transação já tenha gravado uma para o mesmo destino
-- (mover_animais_de_pasto grava na hora, com created_at = now()).

CREATE OR REPLACE FUNCTION public.trg_animal_pasto_historico()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF NEW.pasto_id IS NOT DISTINCT FROM OLD.pasto_id THEN
    RETURN NULL;
  END IF;

  IF EXISTS (SELECT 1
               FROM public.pasto_movimentacoes m
              WHERE m.animal_id = NEW.id
                AND m.created_at = now()
                AND m.pasto_destino_id IS NOT DISTINCT FROM NEW.pasto_id) THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.pasto_movimentacoes
      (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, data_saida, motivo, user_id)
  VALUES
      (NEW.tenant_id, NEW.fazenda_id, NEW.id, OLD.pasto_id, NEW.pasto_id,
       (now() AT TIME ZONE 'America/Sao_Paulo')::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date,
       'Alteração direta de pasto', auth.uid());
  RETURN NULL;
END
$fn$;

REVOKE ALL ON FUNCTION public.trg_animal_pasto_historico() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_animal_pasto_historico ON public.animais;
CREATE CONSTRAINT TRIGGER trg_animal_pasto_historico
  AFTER UPDATE OF pasto_id ON public.animais
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.trg_animal_pasto_historico();
