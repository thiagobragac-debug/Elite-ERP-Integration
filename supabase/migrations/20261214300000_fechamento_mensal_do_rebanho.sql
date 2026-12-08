-- =============================================================================
-- Fechamento mensal do REBANHO.
-- Hoje só o financeiro tinha trava de período (periodos_contabeis). Pesagem, manejo sanitário e
-- evento reprodutivo de meses já conferidos (e, por exemplo, apresentados a banco, certificadora
-- ou sócio) podiam ser incluídos, alterados ou excluídos livremente.
--
-- Regras:
--  * mês FECHADO: o servidor recusa incluir/alterar/excluir pesagem, manejo e evento reprodutivo
--    com data naquele mês (RPCs SECURITY DEFINER inclusive — a checagem usa auth.uid());
--  * fechar exige permissão admin_config:write e que o mês já tenha terminado;
--  * reabrir exige motivo (mín. 5 caracteres), fica registrado (quem, quando, por quê) e auditado;
--  * ao fechar grava um resumo do rebanho naquele instante (cabeças ativas e movimento do mês);
--  * fazenda_id NULL = todas as fazendas do tenant.
-- Rotinas do sistema sem usuário (migrations, service_role, cron) não são barradas.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.periodos_rebanho (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id         uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  fazenda_id        uuid REFERENCES public.fazendas(id) ON DELETE CASCADE,
  ano               integer NOT NULL CHECK (ano BETWEEN 2000 AND 2100),
  mes               integer NOT NULL CHECK (mes BETWEEN 1 AND 12),
  status            text NOT NULL DEFAULT 'FECHADO' CHECK (status IN ('FECHADO', 'ABERTO')),
  fechado_em        timestamptz,
  fechado_por       uuid,
  reaberto_em       timestamptz,
  reaberto_por      uuid,
  motivo_reabertura text,
  resumo            jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now()
);

-- um registro por tenant/fazenda/mês (fazenda NULL = todas)
CREATE UNIQUE INDEX IF NOT EXISTS ux_periodos_rebanho
  ON public.periodos_rebanho (tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), ano, mes);

ALTER TABLE public.periodos_rebanho ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS periodos_rebanho_select ON public.periodos_rebanho;
CREATE POLICY periodos_rebanho_select ON public.periodos_rebanho FOR SELECT TO authenticated
  USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
-- sem policy de INSERT/UPDATE/DELETE: só as rotinas abaixo (SECURITY DEFINER) escrevem.

-- Trava ------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_rebanho_periodo_aberto() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_col text := TG_ARGV[0];
  v_data date; v_tenant uuid; v_fazenda uuid; r jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;

  FOR r IN
    SELECT x FROM unnest(ARRAY[
      CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END,
      CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END
    ]) AS t(x)
    WHERE x IS NOT NULL
  LOOP
    v_data := NULLIF(r ->> v_col, '')::date;
    IF v_data IS NULL THEN CONTINUE; END IF;
    v_tenant := (r ->> 'tenant_id')::uuid;
    v_fazenda := NULLIF(r ->> 'fazenda_id', '')::uuid;
    IF EXISTS (
      SELECT 1 FROM public.periodos_rebanho p
       WHERE p.tenant_id = v_tenant
         AND p.status = 'FECHADO'
         AND (p.fazenda_id IS NULL OR p.fazenda_id = v_fazenda)
         AND p.ano = extract(year FROM v_data)::int
         AND p.mes = extract(month FROM v_data)::int
    ) THEN
      RAISE EXCEPTION 'REBANHO_PERIODO_FECHADO: o mês %/% do rebanho está fechado. Peça a reabertura a quem tem permissão de administração.',
        lpad(extract(month FROM v_data)::int::text, 2, '0'), extract(year FROM v_data)::int
        USING ERRCODE = '42501';
    END IF;
  END LOOP;

  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;

DROP TRIGGER IF EXISTS trg_rebanho_periodo_pesagens ON public.pesagens;
CREATE TRIGGER trg_rebanho_periodo_pesagens BEFORE INSERT OR UPDATE OR DELETE ON public.pesagens
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_pesagem');

DROP TRIGGER IF EXISTS trg_rebanho_periodo_sanidade ON public.sanidade;
CREATE TRIGGER trg_rebanho_periodo_sanidade BEFORE INSERT OR UPDATE OR DELETE ON public.sanidade
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_manejo');

DROP TRIGGER IF EXISTS trg_rebanho_periodo_reproducao ON public.eventos_reprodutivos;
CREATE TRIGGER trg_rebanho_periodo_reproducao BEFORE INSERT OR UPDATE OR DELETE ON public.eventos_reprodutivos
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_evento');

-- Fechar -----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rebanho_fechar_periodo(p_fazenda_id uuid, p_ano integer, p_mes integer)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_ini date; v_fim date; v_id uuid; v_resumo jsonb;
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para fechar o rebanho.' USING ERRCODE = '42501';
  END IF;
  IF p_mes NOT BETWEEN 1 AND 12 OR p_ano NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Mês ou ano inválido.';
  END IF;
  IF p_fazenda_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
  END IF;

  v_ini := make_date(p_ano, p_mes, 1);
  v_fim := (v_ini + interval '1 month')::date;
  IF v_fim > (now() AT TIME ZONE 'America/Sao_Paulo')::date THEN
    RAISE EXCEPTION 'O mês ainda não terminou; feche o rebanho depois do último dia.';
  END IF;

  v_resumo := jsonb_build_object(
    'cabecas_ativas', (SELECT count(*) FROM public.animais a WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
                         AND upper(coalesce(a.status, '')) = 'ATIVO' AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)),
    'pesagens_mes',   (SELECT count(*) FROM public.pesagens x WHERE x.tenant_id = v_tenant AND x.deleted_at IS NULL
                         AND x.data_pesagem >= v_ini AND x.data_pesagem < v_fim AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)),
    'manejos_mes',    (SELECT count(*) FROM public.sanidade s WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL
                         AND s.data_manejo >= v_ini AND s.data_manejo < v_fim AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)),
    'eventos_reprodutivos_mes', (SELECT count(*) FROM public.eventos_reprodutivos e WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL
                         AND e.data_evento >= v_ini AND e.data_evento < v_fim AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id))
  );

  INSERT INTO public.periodos_rebanho (tenant_id, fazenda_id, ano, mes, status, fechado_em, fechado_por, resumo)
  VALUES (v_tenant, p_fazenda_id, p_ano, p_mes, 'FECHADO', now(), auth.uid(), v_resumo)
  ON CONFLICT (tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), ano, mes)
  DO UPDATE SET status = 'FECHADO', fechado_em = now(), fechado_por = auth.uid(), resumo = EXCLUDED.resumo,
                reaberto_em = NULL, reaberto_por = NULL, motivo_reabertura = NULL, updated_at = now()
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

-- Reabrir ----------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rebanho_reabrir_periodo(p_id uuid, p_motivo text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para reabrir o rebanho.' USING ERRCODE = '42501';
  END IF;
  IF length(btrim(coalesce(p_motivo, ''))) < 5 THEN
    RAISE EXCEPTION 'Informe o motivo da reabertura (mínimo de 5 caracteres).';
  END IF;
  UPDATE public.periodos_rebanho
     SET status = 'ABERTO', reaberto_em = now(), reaberto_por = auth.uid(), motivo_reabertura = btrim(p_motivo), updated_at = now()
   WHERE id = p_id AND tenant_id = v_tenant AND status = 'FECHADO';
  IF NOT FOUND THEN RAISE EXCEPTION 'Período não encontrado ou já está aberto.'; END IF;
END $$;

REVOKE ALL ON FUNCTION public.rebanho_fechar_periodo(uuid, integer, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rebanho_reabrir_periodo(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rebanho_fechar_periodo(uuid, integer, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rebanho_reabrir_periodo(uuid, text) TO authenticated;
GRANT SELECT ON public.periodos_rebanho TO authenticated;

-- Auditoria (mesmo gatilho das demais tabelas) --------------------------------------
DROP TRIGGER IF EXISTS tr_audit_elite ON public.periodos_rebanho;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.periodos_rebanho
  FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
