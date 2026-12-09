-- ADM-06 (restante): fechamento contábil com rastro. Reabrir exige motivo, tudo auditado,
-- e um resumo informativo (não bloqueia) antes de fechar.
ALTER TABLE public.periodos_contabeis
  ADD COLUMN IF NOT EXISTS reaberto_em timestamptz,
  ADD COLUMN IF NOT EXISTS reaberto_por uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS motivo_reabertura text;

DROP TRIGGER IF EXISTS tr_audit_elite ON public.periodos_contabeis;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.periodos_contabeis
  FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE FUNCTION public.periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para fechar o período contábil.' USING ERRCODE = '42501';
  END IF;
  IF p_mes NOT BETWEEN 1 AND 12 OR p_ano NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Mês ou ano inválido.';
  END IF;
  IF p_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda AND f.tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT p.id INTO v_id FROM public.periodos_contabeis p
   WHERE p.tenant_id = v_tenant AND p.fazenda_id IS NOT DISTINCT FROM p_fazenda
     AND p.ano = p_ano AND p.mes = p_mes
   ORDER BY p.created_at LIMIT 1 FOR UPDATE;

  IF v_id IS NULL THEN
    INSERT INTO public.periodos_contabeis (tenant_id, fazenda_id, ano, mes, status, fechado_em, fechado_por)
    VALUES (v_tenant, p_fazenda, p_ano, p_mes, 'FECHADO', now(), auth.uid())
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.periodos_contabeis
       SET status = 'FECHADO', fechado_em = now(), fechado_por = auth.uid(),
           reaberto_em = NULL, reaberto_por = NULL, motivo_reabertura = NULL, updated_at = now()
     WHERE id = v_id;
  END IF;
  RETURN v_id;
END $fn$;

CREATE OR REPLACE FUNCTION public.periodo_contabil_reabrir(p_id uuid, p_motivo text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para reabrir o período contábil.' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_motivo, ''))) < 10 THEN
    RAISE EXCEPTION 'Informe o motivo da reabertura (mínimo de 10 caracteres).';
  END IF;
  UPDATE public.periodos_contabeis
     SET status = 'ABERTO', reaberto_em = now(), reaberto_por = auth.uid(),
         motivo_reabertura = btrim(p_motivo), updated_at = now()
   WHERE id = p_id AND tenant_id = v_tenant AND status = 'FECHADO';
  IF NOT FOUND THEN RAISE EXCEPTION 'Período não encontrado ou já está aberto.'; END IF;
END $fn$;

-- Resumo informativo antes de fechar (não bloqueia nada).
CREATE OR REPLACE FUNCTION public.periodo_contabil_resumo(p_fazenda uuid, p_ano integer, p_mes integer)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_ini date; v_fim date;
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão.' USING ERRCODE = '42501';
  END IF;
  IF p_mes NOT BETWEEN 1 AND 12 OR p_ano NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Mês ou ano inválido.';
  END IF;
  v_ini := make_date(p_ano, p_mes, 1);
  v_fim := (v_ini + interval '1 month')::date;
  RETURN jsonb_build_object(
    'pagar_abertos', (SELECT count(*) FROM public.contas_pagar c
        WHERE c.tenant_id = v_tenant AND upper(coalesce(c.status,'PENDENTE')) NOT IN ('PAGO','CANCELADO','ESTORNADO')
          AND c.data_vencimento >= v_ini AND c.data_vencimento < v_fim
          AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)),
    'receber_abertos', (SELECT count(*) FROM public.contas_receber c
        WHERE c.tenant_id = v_tenant AND upper(coalesce(c.status,'PENDENTE')) NOT IN ('RECEBIDO','CANCELADO','ESTORNADO')
          AND c.data_vencimento >= v_ini AND c.data_vencimento < v_fim
          AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)),
    'extrato_nao_conciliado', (SELECT count(*) FROM public.extrato_linhas e
        WHERE e.tenant_id = v_tenant AND e.status = 'PENDENTE'
          AND e.data >= v_ini AND e.data < v_fim),
    'notas_entrada_sem_titulo', (SELECT count(*) FROM public.notas_entrada n
        WHERE n.tenant_id = v_tenant
          AND coalesce(n.data_entrada, n.data_emissao) >= v_ini AND coalesce(n.data_entrada, n.data_emissao) < v_fim
          AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
          AND NOT EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.nota_entrada_id = n.id))
  );
END $fn$;

GRANT EXECUTE ON FUNCTION public.periodo_contabil_fechar(uuid, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.periodo_contabil_reabrir(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.periodo_contabil_resumo(uuid, integer, integer) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.periodo_contabil_fechar(uuid, integer, integer) FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.periodo_contabil_reabrir(uuid, text) FROM anon, public;
REVOKE EXECUTE ON FUNCTION public.periodo_contabil_resumo(uuid, integer, integer) FROM anon, public;
