-- Lote 15 (G5 e G14). Mês contábil:
--  1) fechar: só o mês que já terminou (data de hoje do sistema, fn_hoje), como o fechamento do rebanho já faz;
--  2) reabrir: vale também para o mês travado pelo bloqueio automático por data, com o mesmo motivo obrigatório,
--     e a data vencida sai junto (antes o mês fechado à mão com a data vencida continuava travado depois de reaberto);
--  3) gravação direta na tabela não contorna as duas regras: fechar e reabrir só pelas funções, e a data de um mês
--     já travado não se apaga sem motivo. A data automática também precisa ser depois do último dia do mês.
-- Nenhum período existente é alterado.

CREATE OR REPLACE FUNCTION public.periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_id uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda);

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
  IF (make_date(p_ano, p_mes, 1) + interval '1 month')::date > public.fn_hoje() THEN
    RAISE EXCEPTION 'O mês ainda não terminou; feche depois do último dia.';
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
END $function$;

CREATE OR REPLACE FUNCTION public.periodo_contabil_reabrir(p_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
         motivo_reabertura = btrim(p_motivo), updated_at = now(),
         -- a data vencida continuaria travando o mês; a que ainda não chegou fica
         data_bloqueio_automatico = CASE WHEN data_bloqueio_automatico > public.fn_hoje() THEN data_bloqueio_automatico END
   WHERE id = p_id AND tenant_id = v_tenant
     AND (status = 'FECHADO' OR data_bloqueio_automatico <= public.fn_hoje());
  IF NOT FOUND THEN RAISE EXCEPTION 'Período não encontrado ou já está aberto.'; END IF;
  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'periodo_contabil_reaberto', jsonb_build_object('periodo_id', p_id, 'motivo_da_acao', btrim(p_motivo)));
END $function$;

CREATE OR REPLACE FUNCTION public.fn_periodo_contabil_protege()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  -- as funções de fechar e reabrir gravam como donas da tabela e passam
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;
  IF TG_OP IN ('UPDATE', 'DELETE') AND (OLD.status = 'FECHADO' OR OLD.data_bloqueio_automatico <= v_hoje) THEN
    RAISE EXCEPTION 'PERIODO_TRAVADO: o mês %/% está fechado ou bloqueado. Use "Reabrir" e informe o motivo.', lpad(OLD.mes::text, 2, '0'), OLD.ano;
  END IF;
  IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  IF NEW.status IS DISTINCT FROM 'ABERTO' THEN
    RAISE EXCEPTION 'PERIODO_TRAVADO: feche o mês pelo botão "Fechar" em Períodos Contábeis.';
  END IF;
  IF NEW.data_bloqueio_automatico < (make_date(NEW.ano, NEW.mes, 1) + interval '1 month')::date THEN
    RAISE EXCEPTION 'A data de bloqueio automático precisa ser depois do último dia do mês %/%.', lpad(NEW.mes::text, 2, '0'), NEW.ano;
  END IF;
  RETURN NEW;
END $function$;
REVOKE ALL ON FUNCTION public.fn_periodo_contabil_protege() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tr_periodo_contabil_protege ON public.periodos_contabeis;
CREATE TRIGGER tr_periodo_contabil_protege BEFORE INSERT OR UPDATE OR DELETE ON public.periodos_contabeis
  FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_protege();
