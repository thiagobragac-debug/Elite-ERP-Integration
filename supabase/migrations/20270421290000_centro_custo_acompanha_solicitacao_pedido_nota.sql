-- EST-11: o centro de custo escolhido na solicitação chega preenchido no pedido e, dele, na nota de entrada.
-- Os textos gravados são os códigos do cadastro único de centros de custo (Financeiro). Só preenche quando o
-- documento nasce sem centro; nunca sobrescreve o que o usuário escolheu.
ALTER TABLE public.pedidos_compra ADD COLUMN IF NOT EXISTS centro_custo text;

CREATE OR REPLACE FUNCTION public.fn_pedido_herda_centro_custo() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
  IF nullif(btrim(coalesce(NEW.centro_custo, '')), '') IS NULL AND NEW.solicitacao_id IS NOT NULL THEN
    SELECT nullif(btrim(coalesce(s.departamento, '')), '') INTO NEW.centro_custo
      FROM public.solicitacoes_compra s WHERE s.id = NEW.solicitacao_id AND s.tenant_id = NEW.tenant_id;
  END IF;
  RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS trg_pedido_herda_centro_custo ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_herda_centro_custo BEFORE INSERT ON public.pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_herda_centro_custo();

CREATE OR REPLACE FUNCTION public.fn_nota_entrada_herda_centro_custo() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
  IF nullif(btrim(coalesce(NEW.centro_custo, '')), '') IS NULL AND NEW.pedido_id IS NOT NULL THEN
    SELECT nullif(btrim(coalesce(p.centro_custo, '')), '') INTO NEW.centro_custo
      FROM public.pedidos_compra p WHERE p.id = NEW.pedido_id AND p.tenant_id = NEW.tenant_id;
  END IF;
  RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS trg_nota_entrada_herda_centro_custo ON public.notas_entrada;
CREATE TRIGGER trg_nota_entrada_herda_centro_custo BEFORE INSERT ON public.notas_entrada
  FOR EACH ROW EXECUTE FUNCTION public.fn_nota_entrada_herda_centro_custo();
