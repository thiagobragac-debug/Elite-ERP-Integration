-- PCT-03 (decisao do dono, 15/12/2026): o suporte (super admin) PODE inativar usuario, reabrir periodo contabil,
-- mexer em alcada e tratar LGPD no cliente, sempre dentro do tenant e do prazo da sessao de suporte.
-- Esta migration nao muda quem pode: so completa a TRILHA dessas acoes. Cada uma passa a gravar em saas_audit_logs
-- (action_type 'SUPORTE_ACAO') quem (admin_id), quando, em qual cliente, o que foi feito e o motivo da sessao
-- (obrigatorio ao abrir o acesso, minimo 10 caracteres), alem do motivo proprio da acao quando ela tem um.
-- O cliente ve o registro na aba "Acessos do suporte" (listar_acessos_suporte devolve tipo 'acao').
-- Funcoes reescritas a partir da definicao VIVA (conferida em 15/12/2026): so entra a chamada de registro.
-- Usuario comum de cliente nao e afetado: o registro so age para super admin em outro tenant.

CREATE OR REPLACE FUNCTION auth_helpers.suporte_registrar_acao(p_tenant uuid, p_acao text, p_detalhe jsonb DEFAULT '{}'::jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
DECLARE
  v_sessao public.saas_suporte_sessoes%ROWTYPE;
BEGIN
  -- Usuario de cliente (ou super admin no PROPRIO tenant): nada a registrar aqui.
  IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false)
     OR p_tenant IS NOT DISTINCT FROM auth_helpers.get_auth_tenant() THEN
    RETURN;
  END IF;

  SELECT s.* INTO v_sessao
    FROM public.saas_suporte_sessoes s
   WHERE s.admin_id = auth.uid() AND s.tenant_id = p_tenant
     AND s.encerrada_em IS NULL AND s.expira_em > now()
   ORDER BY s.inicio DESC LIMIT 1;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Acesso negado: o suporte só age no cliente com uma sessão de suporte vigente.' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.saas_audit_logs (admin_id, action_type, target_tenant_id, details)
  VALUES (
    auth.uid(), 'SUPORTE_ACAO', p_tenant,
    COALESCE(p_detalhe, '{}'::jsonb) || jsonb_build_object(
      'acao', p_acao,
      'motivo', v_sessao.motivo,
      'sessao_id', v_sessao.id,
      'expira_em', v_sessao.expira_em,
      'origem', 'sessao_de_suporte'
    )
  );
END;
$$;
REVOKE ALL ON FUNCTION auth_helpers.suporte_registrar_acao(uuid, text, jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.admin_set_user_ban(target_user_id uuid, banned boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_m public.tenant_membros%ROWTYPE;
  v_caller_admin boolean;
  v_proximo public.tenant_membros%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF target_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Você não pode inativar a própria conta.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para inativar usuários.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = target_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles p
                  WHERE p.id = auth.uid() AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_caller_admin;
  IF upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND NOT v_caller_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode inativar outro administrador.' USING ERRCODE = '42501';
  END IF;
  IF banned AND upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') AND v_m.ativo
     AND NOT public.fn_outro_admin_ativo(v_tenant, target_user_id) THEN
    RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de inativar este acesso.' USING ERRCODE = 'P0001';
  END IF;

  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'usuario_inativado_ou_reativado', jsonb_build_object('user_id', target_user_id, 'inativado', banned));

  -- A inativação vale só nesta organização; o login só é bloqueado se não sobrar nenhuma outra.
  UPDATE public.tenant_membros SET ativo = NOT banned WHERE user_id = target_user_id AND tenant_id = v_tenant;

  IF banned THEN
    SELECT * INTO v_proximo FROM public.tenant_membros
     WHERE user_id = target_user_id AND ativo ORDER BY created_at LIMIT 1;
    IF FOUND THEN
      UPDATE public.profiles
         SET tenant_id = v_proximo.tenant_id, role = v_proximo.role, perfil_id = v_proximo.perfil_id,
             cargo_id = v_proximo.cargo_id, fazendas_permitidas = v_proximo.fazendas_permitidas
       WHERE id = target_user_id AND tenant_id = v_tenant;
    ELSE
      UPDATE auth.users SET banned_until = 'infinity'::timestamptz WHERE id = target_user_id;
    END IF;
  ELSE
    UPDATE auth.users SET banned_until = NULL WHERE id = target_user_id;
  END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_atualizar_membro(p_user_id uuid, p_perfil_id uuid, p_cargo_id uuid, p_fazendas uuid[], p_role text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_m public.tenant_membros%ROWTYPE;
  v_chamador_admin boolean;
  v_novo text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para alterar usuários.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
                  AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_chamador_admin;

  v_novo := v_m.role;
  IF p_role IS NOT NULL AND btrim(p_role) <> '' THEN
    IF upper(btrim(p_role)) NOT IN ('ADMIN', 'USER') THEN
      RAISE EXCEPTION 'Tipo de acesso inválido.' USING ERRCODE = '22023';
    END IF;
    -- Não reescreve 'ADMINISTRADOR'/'user' legados quando o tipo não muda.
    IF (upper(btrim(p_role)) = 'ADMIN') <> (upper(v_m.role) IN ('ADMIN', 'ADMINISTRADOR')) THEN
      v_novo := upper(btrim(p_role));
    END IF;
  END IF;

  IF p_user_id = auth.uid() AND (
       v_novo IS DISTINCT FROM v_m.role OR p_perfil_id IS DISTINCT FROM v_m.perfil_id
       OR p_cargo_id IS DISTINCT FROM v_m.cargo_id OR p_fazendas IS DISTINCT FROM v_m.fazendas_permitidas) THEN
    RAISE EXCEPTION 'Você não pode alterar o próprio tipo de acesso, perfil, cargo ou fazendas permitidas.' USING ERRCODE = '42501';
  END IF;

  IF v_novo IS DISTINCT FROM v_m.role AND NOT v_chamador_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode mudar o tipo de acesso de alguém.' USING ERRCODE = '42501';
  END IF;
  IF upper(v_m.role) IN ('ADMIN', 'ADMINISTRADOR') AND upper(v_novo) NOT IN ('ADMIN', 'ADMINISTRADOR')
     AND v_m.ativo AND NOT public.fn_outro_admin_ativo(v_tenant, p_user_id) THEN
    RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de mudar este acesso.' USING ERRCODE = 'P0001';
  END IF;

  IF p_perfil_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.perfis_usuario WHERE id = p_perfil_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Perfil de acesso inválido.' USING ERRCODE = '22023';
  END IF;
  IF p_cargo_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.cargos WHERE id = p_cargo_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Cargo inválido.' USING ERRCODE = '22023';
  END IF;
  IF coalesce(array_length(p_fazendas, 1), 0) > 0 AND
     (SELECT count(*) FROM public.fazendas WHERE tenant_id = v_tenant AND id = ANY (p_fazendas))
       <> (SELECT count(DISTINCT x) FROM unnest(p_fazendas) x) THEN
    RAISE EXCEPTION 'Fazenda inválida.' USING ERRCODE = '22023';
  END IF;

  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'acesso_de_usuario_alterado', jsonb_build_object('user_id', p_user_id, 'role', v_novo, 'perfil_id', p_perfil_id, 'cargo_id', p_cargo_id));

  UPDATE public.tenant_membros
     SET role = v_novo, perfil_id = p_perfil_id, cargo_id = p_cargo_id, fazendas_permitidas = p_fazendas
   WHERE user_id = p_user_id AND tenant_id = v_tenant;
END;
$function$;

CREATE OR REPLACE FUNCTION public.definir_alcada_contrato(p_valor numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF v_tenant IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'approve') THEN
        RAISE EXCEPTION 'Seu perfil não pode definir a alçada de aprovação de contratos.';
    END IF;
    IF p_valor IS NOT NULL AND p_valor < 0 THEN
        RAISE EXCEPTION 'A alçada não pode ser negativa.';
    END IF;
    PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'alcada_de_contrato_alterada', jsonb_build_object('valor', NULLIF(p_valor, 0)));
    INSERT INTO public.vendas_config AS c (tenant_id, contrato_alcada_valor, updated_by, updated_at)
    VALUES (v_tenant, NULLIF(p_valor, 0), auth.uid(), now())
    ON CONFLICT (tenant_id) DO UPDATE
        SET contrato_alcada_valor = NULLIF(p_valor, 0), updated_by = auth.uid(), updated_at = now();
    RETURN jsonb_build_object('alcada', NULLIF(p_valor, 0));
END
$function$;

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
         motivo_reabertura = btrim(p_motivo), updated_at = now()
   WHERE id = p_id AND tenant_id = v_tenant AND status = 'FECHADO';
  IF NOT FOUND THEN RAISE EXCEPTION 'Período não encontrado ou já está aberto.'; END IF;
  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'periodo_contabil_reaberto', jsonb_build_object('periodo_id', p_id, 'motivo_da_acao', btrim(p_motivo)));
END $function$;

CREATE OR REPLACE FUNCTION public.rebanho_reabrir_periodo(p_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'periodo_do_rebanho_reaberto', jsonb_build_object('periodo_id', p_id, 'motivo_da_acao', btrim(p_motivo)));
END $function$;

CREATE OR REPLACE FUNCTION public.lgpd_anonimizar_parceiro(p_parceiro_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_p parceiros%ROWTYPE; v_abertas int; v_ret jsonb; v_liberar date;
BEGIN
    IF p_motivo IS NULL OR length(btrim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).';
    END IF;
    SELECT * INTO v_p FROM parceiros WHERE id = p_parceiro_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Titular não encontrado.';
    END IF;
    IF v_p.anonimizado_em IS NOT NULL THEN
        RETURN jsonb_build_object('ok', true, 'ja_anonimizado', true);
    END IF;

    v_abertas := public.fn_lgpd_contas_abertas(v_tenant, p_parceiro_id);
    IF v_abertas > 0 THEN
        RAISE EXCEPTION 'Não é possível anonimizar: há % conta(s) a pagar/receber em aberto com este titular. Quite ou cancele antes.', v_abertas;
    END IF;

    -- Guarda mínima de 5 anos do rastreamento (SISBOV, IN MAPA 51/2018, Anexo III arts. 37/39/53).
    v_ret := public.fn_lgpd_retencao_sisbov(v_tenant, p_parceiro_id);
    IF (v_ret->>'ativos')::int > 0 THEN
        RAISE EXCEPTION 'Não é possível anonimizar agora: % animal(is) rastreado(s) deste titular ainda estão no rebanho. A guarda de 5 anos do SISBOV só começa na baixa do animal.', (v_ret->>'ativos')::int;
    END IF;
    v_liberar := NULLIF(v_ret->>'liberar_em', '')::date;
    IF v_liberar IS NOT NULL AND v_liberar > current_date THEN
        PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'lgpd_anonimizacao_agendada', jsonb_build_object('parceiro_id', p_parceiro_id, 'motivo_da_acao', btrim(p_motivo), 'liberar_em', v_liberar));
        INSERT INTO lgpd_anonimizacoes_agendadas (tenant_id, parceiro_id, motivo, liberar_em)
        VALUES (v_tenant, p_parceiro_id, btrim(p_motivo), v_liberar)
        ON CONFLICT (parceiro_id) DO UPDATE SET motivo = EXCLUDED.motivo, liberar_em = EXCLUDED.liberar_em;
        RETURN jsonb_build_object('ok', true, 'agendado', true, 'liberar_em', v_liberar);
    END IF;

    PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'lgpd_titular_anonimizado', jsonb_build_object('parceiro_id', p_parceiro_id, 'motivo_da_acao', btrim(p_motivo)));
    PERFORM public.fn_lgpd_anonimizar_core(v_tenant, p_parceiro_id, p_motivo);
    RETURN jsonb_build_object('ok', true, 'ja_anonimizado', false);
END $function$;

CREATE OR REPLACE FUNCTION public.lgpd_exportar_parceiro(p_parceiro_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_cad jsonb; v_cons jsonb; v_vinc jsonb;
BEGIN
    SELECT to_jsonb(p) - 'tenant_id' - 'fazendas_vinculadas' - 'is_global' INTO v_cad
      FROM parceiros p WHERE p.id = p_parceiro_id AND p.tenant_id = v_tenant;
    IF v_cad IS NULL THEN
        RAISE EXCEPTION 'Titular não encontrado.';
    END IF;
    PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'lgpd_dados_do_titular_exportados', jsonb_build_object('parceiro_id', p_parceiro_id));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('finalidade', c.finalidade, 'base_legal', c.base_legal,
                    'concedido', c.concedido, 'observacao', c.observacao, 'registrado_em', c.created_at)
                    ORDER BY c.created_at), '[]'::jsonb)
      INTO v_cons FROM lgpd_consentimentos c WHERE c.parceiro_id = p_parceiro_id AND c.tenant_id = v_tenant;
    v_vinc := jsonb_build_object(
        'contas_pagar',   (SELECT count(*) FROM contas_pagar   WHERE fornecedor_id = p_parceiro_id AND tenant_id = v_tenant),
        'contas_receber', (SELECT count(*) FROM contas_receber WHERE cliente_id    = p_parceiro_id AND tenant_id = v_tenant),
        'notas_fiscais',  (SELECT count(*) FROM notas_fiscais  WHERE parceiro_id   = p_parceiro_id AND tenant_id = v_tenant),
        'pedidos_compra', (SELECT count(*) FROM pedidos_compra WHERE fornecedor_id = p_parceiro_id AND tenant_id = v_tenant),
        'pedidos_venda',  (SELECT count(*) FROM pedidos_venda  WHERE cliente_id    = p_parceiro_id AND tenant_id = v_tenant));
    RETURN jsonb_build_object('gerado_em', now(), 'cadastro', v_cad, 'consentimentos', v_cons, 'vinculos', v_vinc);
END $function$;

CREATE OR REPLACE FUNCTION public.listar_acessos_suporte()
 RETURNS TABLE(id uuid, created_at timestamp with time zone, tipo text, motivo text, expira_em timestamp with time zone, origem text, detalhe text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL THEN
    RETURN;
  END IF;
  IF NOT public.fn_pode_modulo('admin_audit', 'read') THEN
    RAISE EXCEPTION 'Sem permissão para ver os acessos do suporte.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT l.id,
         l.created_at,
         CASE l.action_type WHEN 'IMPERSONATE' THEN 'inicio' WHEN 'IMPERSONATE_END' THEN 'fim' WHEN 'SUPORTE_ACAO' THEN 'acao' ELSE 'mfa' END,
         l.details ->> 'motivo',
         NULLIF(l.details ->> 'expira_em', '')::timestamptz,
         l.details ->> 'origem',
         COALESCE(l.details ->> 'email', l.details ->> 'acao')
    FROM public.saas_audit_logs l
   WHERE l.target_tenant_id = v_tenant
     AND l.action_type IN ('IMPERSONATE', 'IMPERSONATE_END', 'MFA_REDEFINIDO', 'SUPORTE_ACAO')
   ORDER BY l.created_at DESC
   LIMIT 200;
END;
$function$;
