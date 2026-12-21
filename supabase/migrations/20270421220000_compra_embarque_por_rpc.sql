-- BOV-A-16: o embarque da compra (PENDENTE -> EM_TRANSITO) passa a ser uma RPC, como a chegada e o cancelamento.
-- Valida permissão e tenant no servidor e só aceita a compra pendente; a trilha de auditoria já vem do gatilho tr_audit_elite.
CREATE OR REPLACE FUNCTION public.rpc_embarcar_compra_animais(p_tenant_id uuid, p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_status text;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar embarque de compras de animais.';
  END IF;
  IF p_tenant_id IS NULL
     OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
  END IF;

  SELECT l.status INTO v_status
    FROM public.lotes_compra l
   WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Compra não encontrada.';
  END IF;
  IF upper(coalesce(v_status, '')) = 'EM_TRANSITO' THEN
    RAISE EXCEPTION 'Esta compra já está em trânsito.' USING ERRCODE = 'P0001';
  END IF;
  IF upper(coalesce(v_status, '')) <> 'PENDENTE' THEN
    RAISE EXCEPTION 'Só uma compra pendente pode ser embarcada (situação atual: %).', v_status USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.lotes_compra SET status = 'EM_TRANSITO'
   WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('ok', true, 'status', 'EM_TRANSITO');
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_embarcar_compra_animais(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_embarcar_compra_animais(uuid, uuid) TO authenticated;
