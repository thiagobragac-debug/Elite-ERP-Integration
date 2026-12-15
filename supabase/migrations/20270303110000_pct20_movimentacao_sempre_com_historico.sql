-- PCT-20 / REB-04 — trocar o lote do animal deixa sempre uma linha em historico_movimentacao_animal.
--
-- Antes: a edição do animal pela lista fazia UPDATE direto em animais.lote_id, sem histórico e sem regra;
-- o histórico de permanência é a base do rateio de custo (maquinário por cabeça-dia, lote) e da rastreabilidade.
--
-- A tela passa a bloquear Fazenda/Lote/Pasto na edição (Remanejar é o caminho). Esta migration é a rede de
-- segurança no servidor: um gatilho de restrição ADIADO (roda no COMMIT) confere, para cada mudança de
-- lote_id, se alguma rotina já gravou a linha de histórico NA MESMA transação; se não gravou (UPDATE direto
-- pela API ou rotina antiga), grava ela mesma, com o motivo "Alteração direta de lote".
-- Em vez de recusar o UPDATE (o plano pedia recusa com pg_trigger_depth, mas um UPDATE feito dentro de uma
-- rotina SECURITY DEFINER também chega com profundidade 1, então a recusa derrubaria assign_animals,
-- relocate_animals, baixa, romaneio e compras), o histórico nunca fica com buraco e nenhum fluxo quebra.
-- A mudança de PASTO continua como está: depende de a movimentação de pasto passar a ser uma RPC (REB-13,
-- outro pacote), que é quem grava pasto_movimentacoes.

CREATE OR REPLACE FUNCTION public.trg_animal_lote_historico()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF NEW.lote_id IS NOT DISTINCT FROM OLD.lote_id THEN
    RETURN NULL;
  END IF;

  -- Linha gravada nesta mesma transação (created_at = now() = início da transação) com o mesmo destino
  IF EXISTS (SELECT 1
               FROM public.historico_movimentacao_animal h
              WHERE h.animal_id = NEW.id
                AND h.created_at = now()
                AND h.lote_destino_id IS NOT DISTINCT FROM NEW.lote_id) THEN
    RETURN NULL;
  END IF;

  INSERT INTO public.historico_movimentacao_animal
      (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
       motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
  VALUES
      (NEW.tenant_id, NEW.fazenda_id, NEW.id, OLD.lote_id, NEW.lote_id, now(),
       'Alteração direta de lote', false, false, auth.uid(), NEW.fazenda_id);
  RETURN NULL;
END
$fn$;

REVOKE ALL ON FUNCTION public.trg_animal_lote_historico() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_animal_lote_historico ON public.animais;
CREATE CONSTRAINT TRIGGER trg_animal_lote_historico
  AFTER UPDATE OF lote_id ON public.animais
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.trg_animal_lote_historico();
