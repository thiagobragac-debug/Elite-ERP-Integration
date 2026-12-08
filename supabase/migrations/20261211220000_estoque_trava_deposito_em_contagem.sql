-- Estoque: trava opcional do depósito enquanto um inventário está em andamento.
--
-- Problema: entradas e saídas lançadas no depósito depois que a contagem começou e antes
-- de ela terminar apareciam como divergência falsa (o inventário compara a contagem com o
-- saldo do sistema no momento da conclusão).
--
-- Solução: o inventário ganha a opção "travar_deposito" (ligada por padrão nos novos).
-- Enquanto houver inventário 'in_progress' com a trava ligada naquele depósito, o razão
-- recusa lançamentos nele. Fica de fora só o próprio ajuste do inventário (origem 'INVENTARIO').
-- Para movimentar de novo basta concluir ou excluir o inventário.
-- Inventários que já estavam abertos antes desta migration NÃO são travados.

ALTER TABLE public.auditorias_estoque
  ADD COLUMN IF NOT EXISTS travar_deposito boolean NOT NULL DEFAULT false;

ALTER TABLE public.auditorias_estoque
  ALTER COLUMN travar_deposito SET DEFAULT true;

CREATE OR REPLACE FUNCTION public.fn_movimentacao_bloqueia_deposito_em_contagem()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $function$
DECLARE
  v_titulo text;
BEGIN
  IF NEW.deposito_id IS NULL OR COALESCE(NEW.origem, '') = 'INVENTARIO' THEN
    RETURN NEW;
  END IF;

  SELECT a.titulo INTO v_titulo
    FROM public.auditorias_estoque a
   WHERE a.tenant_id = NEW.tenant_id
     AND a.deposito_id = NEW.deposito_id
     AND a.status = 'in_progress'
     AND a.travar_deposito
   ORDER BY a.created_at
   LIMIT 1;

  IF FOUND THEN
    RAISE EXCEPTION 'DEPOSITO_EM_CONTAGEM: este depósito está travado pelo inventário "%". Conclua ou exclua o inventário para voltar a movimentar.', v_titulo
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_04_deposito_em_contagem ON public.movimentacoes_estoque;
CREATE TRIGGER trg_04_deposito_em_contagem
  BEFORE INSERT ON public.movimentacoes_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_movimentacao_bloqueia_deposito_em_contagem();
