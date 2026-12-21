-- EST-12: a solicitação não fica "ordered" para sempre. O status passa a ser recalculado quando o pedido
-- é criado, muda de status ou é excluído: com todos os itens cobertos por pedido ativo ela fica "ordered";
-- se o pedido for cancelado, rejeitado, excluído ou ainda aguardar aprovação, volta para "approved".
CREATE OR REPLACE FUNCTION public.fn_solicitacao_recalcula(p_solicitacao_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE v_sol record; v_falta boolean;
BEGIN
  IF p_solicitacao_id IS NULL THEN RETURN; END IF;
  SELECT id, status, itens INTO v_sol FROM solicitacoes_compra WHERE id = p_solicitacao_id AND tenant_id = p_tenant_id;
  IF NOT FOUND OR v_sol.status NOT IN ('approved', 'ordered') THEN
    RETURN;
  END IF;
  IF jsonb_typeof(v_sol.itens) <> 'array' OR jsonb_array_length(v_sol.itens) = 0 THEN
    RETURN;
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_sol.itens) si
     WHERE nullif(si->>'produto_id', '') IS NULL OR NOT EXISTS (
       SELECT 1 FROM pedidos_compra p, jsonb_array_elements(coalesce(p.itens, '[]'::jsonb)) pi
        WHERE p.solicitacao_id = p_solicitacao_id AND p.tenant_id = p_tenant_id
          AND p.status NOT IN ('cancelled', 'canceled', 'rejected', 'pending_approval')
          AND pi->>'produto_id' = si->>'produto_id')
  ) INTO v_falta;
  IF NOT v_falta AND v_sol.status = 'approved' THEN
    UPDATE solicitacoes_compra SET status = 'ordered' WHERE id = v_sol.id AND tenant_id = p_tenant_id;
  ELSIF v_falta AND v_sol.status = 'ordered' THEN
    UPDATE solicitacoes_compra SET status = 'approved' WHERE id = v_sol.id AND tenant_id = p_tenant_id;
  END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.fn_solicitacao_atendida()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_OP = 'DELETE' THEN
    PERFORM public.fn_solicitacao_recalcula(OLD.solicitacao_id, OLD.tenant_id);
    RETURN OLD;
  END IF;
  PERFORM public.fn_solicitacao_recalcula(NEW.solicitacao_id, NEW.tenant_id);
  IF TG_OP = 'UPDATE' AND OLD.solicitacao_id IS DISTINCT FROM NEW.solicitacao_id THEN
    PERFORM public.fn_solicitacao_recalcula(OLD.solicitacao_id, OLD.tenant_id);
  END IF;
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_solicitacao_atendida ON public.pedidos_compra;
CREATE TRIGGER trg_solicitacao_atendida
  AFTER INSERT OR DELETE OR UPDATE OF status, itens, solicitacao_id ON public.pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_solicitacao_atendida();
