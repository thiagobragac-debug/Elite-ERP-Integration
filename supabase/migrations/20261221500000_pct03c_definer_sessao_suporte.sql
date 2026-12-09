-- PCT-03c · Funcoes SECURITY DEFINER deixam de abrir outro cliente para o super admin sem acesso de suporte (SAAS-12)
--
-- O PCT-03b limitou o super admin (profiles.role = 'SAAS_ADMIN') por RLS ao proprio cliente e ao cliente de uma sessao
-- de suporte vigente (saas_suporte_sessoes, 60 min). RLS nao alcanca funcao SECURITY DEFINER (roda como dono do banco):
-- ~65 funcoes testavam auth_helpers.is_saas_admin() por dentro e davam passe livre a qualquer cliente.
-- Aqui o teste "e super admin?" vira "o cliente alvo e o do proprio usuario OU ha sessao de suporte vigente nele":
--   * auth_helpers.pode_acessar_tenant(tenant)  = tenant e o do usuario OU suporte_sessao_vigente(tenant). STABLE DEFINER.
--   * guarda "<t> IS DISTINCT FROM get_auth_tenant() AND NOT is_saas_admin()"  ->  "... AND NOT suporte_sessao_vigente(<t>)"
--   * forma "is_saas_admin() OR (<t> = get_auth_tenant() AND fn_pode_modulo(..))" -> "suporte_sessao_vigente(<t>) OR (...)"
--     (fn_pode_modulo ja devolve true para SAAS_ADMIN, entao o super admin no proprio cliente segue igual).
--   * recalcular_custos_animal: tenant vem do produto -> pode_acessar_tenant(produto.tenant_id).
--   * processar_entrada_nfe: separa a guarda de tenant da guarda de permissao de modulo.
--   * fn_usuario_acesso_info / fn_usuario_auth_info / admin_remover_membro / admin_redefinir_mfa / suspend_user_account:
--     super admin so alcanca usuario de cliente proprio ou com sessao vigente.
--   * fn_tenant_autorizado (usada por processar_lote_pendente, assign_animals, relocate_animals) e a view profiles_view
--     (roda como dono, entao a RLS tambem nao a alcanca): mesma troca.
-- Auditoria "[suporte]" de process_audit_log continua como estava.
--
-- NAO alteradas de proposito (painel do dono / gatilho / dado global): get_saas_global_metrics, fn_saas_baixar_fatura_manual,
-- clone_tenant_from_template (2 versoes), delete_demo_tenant (so tenant is_demo), block_ip_address (grava no tenant do proprio
-- usuario), fn_sou_super_admin, fn_suporte_iniciar_acesso/encerrar_acesso, salvar_protocolo_template (templates do sistema:
-- dado global; o tenant da operacao e sempre o do chamador), gatilhos process_audit_log, check_saas_admin_role,
-- check_saas_admin_profile_name, tenants_protege_colunas, fn_mapa_cotacao_exige_approve, fn_solicitacao_compra_exige_approve
-- (so liberam a regra de aprovacao; a linha ja passou pela RLS), e os helpers auth_helpers.*.
-- Mantida em execute_stock_transfer / transfer_inventory_transaction a 2a ocorrencia (bypass de permissao de modulo, depois
-- da guarda de tenant ja trocada).
--
-- Idempotente (CREATE OR REPLACE). Funcoes de partida: definicao VIVA do banco em 09/12/2026, so o teste de super admin muda.
-- Depois de aplicar: supabase/tests/cenario_pct03c_definer_suporte.sql (inclui um verificador de funcoes que escaparam).

CREATE OR REPLACE FUNCTION auth_helpers.pode_acessar_tenant(p_tenant uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
  SELECT p_tenant IS NOT NULL
     AND (p_tenant = auth_helpers.get_auth_tenant() OR auth_helpers.suporte_sessao_vigente(p_tenant));
$$;

REVOKE ALL ON FUNCTION auth_helpers.pode_acessar_tenant(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION auth_helpers.pode_acessar_tenant(uuid) TO authenticated, service_role;
-- as guardas das funcoes SECURITY INVOKER (RLS) tambem chamam estas; service_role passa por elas
GRANT EXECUTE ON FUNCTION auth_helpers.suporte_sessao_vigente(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION auth_helpers.suporte_tenants_vigentes() TO service_role;

-- public.abrir_os_do_plano(uuid,uuid)
CREATE OR REPLACE FUNCTION public.abrir_os_do_plano(p_plano_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_item record;
    v_os uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;
    SELECT v.* INTO v_item FROM public.vw_frota_plano_preventivo v
     WHERE v.id = p_plano_id AND v.tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Item do plano não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF NOT v_item.ativo THEN
        RAISE EXCEPTION 'Este item do plano está pausado: reative o item antes de abrir a OS.' USING ERRCODE = '22023';
    END IF;
    IF v_item.maquina_status = 'inactive' THEN
        RAISE EXCEPTION 'A máquina está baixada (inativa): não se abre OS preventiva para ela.' USING ERRCODE = '22023';
    END IF;
    IF v_item.os_aberta_id IS NOT NULL THEN
        RAISE EXCEPTION 'Já existe uma ordem de serviço em andamento para este item do plano.' USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.manutencao_frota (
        tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, plano_id
    ) VALUES (
        v_item.tenant_id, v_item.fazenda_id, v_item.maquina_id, 'preventiva',
        'Preventiva: ' || v_item.descricao, (timezone('America/Sao_Paulo', now()))::date, 'open',
        v_item.medidor_atual, v_item.id
    ) RETURNING id INTO v_os;

    RETURN jsonb_build_object('success', true, 'id', v_os);
END;
$function$;

-- public.admin_redefinir_mfa(uuid)
CREATE OR REPLACE FUNCTION public.admin_redefinir_mfa(p_user_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_saas boolean := auth_helpers.is_saas_admin();
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_email text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para redefinir a verificação em duas etapas.' USING ERRCODE = '42501';
  END IF;
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Para a sua própria conta, use um código de recuperação ou peça a outro administrador.' USING ERRCODE = '42501';
  END IF;
  -- PCT-03c: super admin so redefine quem pertence ao proprio cliente ou a um cliente com sessao de suporte vigente.
  IF v_saas AND NOT EXISTS (
       SELECT 1 FROM public.tenant_membros m WHERE m.user_id = p_user_id AND auth_helpers.pode_acessar_tenant(m.tenant_id)
       UNION ALL
       SELECT 1 FROM public.profiles pf WHERE pf.id = p_user_id AND auth_helpers.pode_acessar_tenant(pf.tenant_id)) THEN
    RAISE EXCEPTION 'Acesso negado: abra o acesso de suporte ao cliente desta pessoa antes de redefinir a verificação dela.' USING ERRCODE = '42501';
  END IF;
  IF NOT v_saas AND NOT EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;
  IF NOT v_saas AND EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id AND upper(role::text) = 'SAAS_ADMIN') THEN
    RAISE EXCEPTION 'Administrador SaaS não pode ser alterado por aqui.' USING ERRCODE = '42501';
  END IF;
  -- Mesma regra de inativar/remover: só administrador mexe na conta de outro administrador.
  IF NOT v_saas
     AND EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant AND upper(role) IN ('ADMIN', 'ADMINISTRADOR'))
     AND NOT EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = auth.uid() AND tenant_id = v_tenant AND upper(role) IN ('ADMIN', 'ADMINISTRADOR')) THEN
    RAISE EXCEPTION 'Apenas um administrador pode redefinir a verificação de outro administrador.' USING ERRCODE = '42501';
  END IF;
  -- A verificação é do LOGIN, não da organização: quem tem acesso a mais de uma organização não pode
  -- ter a proteção retirada por apenas uma delas (afetaria as outras). Nesse caso: código de recuperação
  -- ou o suporte do Tauze (SAAS_ADMIN).
  IF NOT v_saas AND (SELECT count(*) FROM public.tenant_membros WHERE user_id = p_user_id AND ativo) > 1 THEN
    RAISE EXCEPTION 'Esta pessoa tem acesso a mais de uma organização. Ela deve usar um código de recuperação ou pedir ao suporte do Tauze para redefinir a verificação.' USING ERRCODE = '42501';
  END IF;

  DELETE FROM auth.mfa_factors WHERE user_id = p_user_id;
  DELETE FROM public.mfa_codigos_recuperacao WHERE user_id = p_user_id;
  DELETE FROM public.mfa_recuperacao_tentativas WHERE user_id = p_user_id;

  SELECT email INTO v_email FROM public.profiles WHERE id = auth.uid();
  INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id, description)
  VALUES (v_tenant, auth.uid(), v_email, 'MFA_REDEFINIDO', 'profiles', p_user_id,
          'Verificação em duas etapas redefinida por um administrador.');
END;
$function$;

-- public.admin_remover_membro(uuid,uuid)
CREATE OR REPLACE FUNCTION public.admin_remover_membro(p_user_id uuid, p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_saas boolean := auth_helpers.is_saas_admin();
  v_tenant uuid := auth_helpers.get_auth_tenant();
  v_m public.tenant_membros%ROWTYPE;
  v_chamador_admin boolean;
  v_prox public.tenant_membros%ROWTYPE;
  v_perfil_tenant uuid;
  v_login_removido boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF v_saas AND p_tenant IS NOT NULL THEN
    -- PCT-03c: super admin so age no proprio cliente ou no cliente de uma sessao de suporte vigente.
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
      RAISE EXCEPTION 'Acesso negado: abra o acesso de suporte a este cliente antes de remover usuários dele.' USING ERRCODE = '42501';
    END IF;
    v_tenant := p_tenant;
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para remover usuários.' USING ERRCODE = '42501';
  END IF;
  IF p_user_id = auth.uid() THEN
    RAISE EXCEPTION 'Você não pode remover a própria conta.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id AND upper(role::text) = 'SAAS_ADMIN') THEN
    RAISE EXCEPTION 'Administrador SaaS não pode ser removido.' USING ERRCODE = '42501';
  END IF;
  SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
                  AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_chamador_admin;
  IF upper(coalesce(v_m.role, '')) IN ('ADMIN', 'ADMINISTRADOR') THEN
    IF NOT v_chamador_admin THEN
      RAISE EXCEPTION 'Apenas um administrador pode remover outro administrador.' USING ERRCODE = '42501';
    END IF;
    IF v_m.ativo AND NOT public.fn_outro_admin_ativo(v_tenant, p_user_id) THEN
      RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de remover este acesso.' USING ERRCODE = 'P0001';
    END IF;
  END IF;

  DELETE FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;

  SELECT tenant_id INTO v_perfil_tenant FROM public.profiles WHERE id = p_user_id;
  SELECT * INTO v_prox FROM public.tenant_membros WHERE user_id = p_user_id AND ativo ORDER BY created_at LIMIT 1;

  IF FOUND THEN
    IF v_perfil_tenant IS NOT DISTINCT FROM v_tenant THEN
      UPDATE public.profiles
         SET tenant_id = v_prox.tenant_id, role = v_prox.role, perfil_id = v_prox.perfil_id,
             cargo_id = v_prox.cargo_id, fazendas_permitidas = v_prox.fazendas_permitidas
       WHERE id = p_user_id;
    END IF;
  ELSIF NOT EXISTS (SELECT 1 FROM public.tenant_membros WHERE user_id = p_user_id) THEN
    DELETE FROM public.profiles WHERE id = p_user_id;
    DELETE FROM auth.users WHERE id = p_user_id;
    v_login_removido := true;
  END IF;

  RETURN jsonb_build_object('ok', true, 'login_removido', v_login_removido);
END;
$function$;

-- public.calculate_cash_flow_summary(uuid,uuid)
CREATE OR REPLACE FUNCTION public.calculate_cash_flow_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_in  numeric := 0;
    v_out numeric := 0;
    v_mes date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o fluxo de caixa.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_in
      FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status = 'RECEBIDO'
       AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_out
      FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status = 'PAGO'
       AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes;
    RETURN jsonb_build_object('inMonth', v_in, 'outMonth', v_out);
END $function$;

-- public.calculate_ebitda(uuid,uuid)
CREATE OR REPLACE FUNCTION public.calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rec numeric := 0;
    v_des numeric := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resultado financeiro.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_rec FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'RECEBIDO';
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_des FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'PAGO';
    RETURN CASE WHEN v_rec = 0 THEN 0 ELSE ROUND(((v_rec - v_des) / v_rec) * 100, 2) END;
END $function$;

-- public.calculate_fleet_kpis(uuid,uuid)
CREATE OR REPLACE FUNCTION public.calculate_fleet_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_total_machines INT;
    v_frota_util INT;
    v_paradas INT;
    v_total_fuel_cost NUMERIC;
    v_total_maint_cost NUMERIC;
    v_depreciation NUMERIC;
    v_availability NUMERIC;
    v_mtbf NUMERIC;
    v_corretivas INT;
    v_horas NUMERIC;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE status <> 'inactive'),
           COUNT(*) FILTER (WHERE status IN ('maintenance', 'broken', 'reforming'))
      INTO v_total_machines, v_frota_util, v_paradas
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    IF v_total_machines = 0 THEN
        RETURN '{"availability": 0, "total_tco": 0, "mtbf": 0, "fuel_cost": 0, "maint_cost": 0, "depreciation_month": 0, "total_machines": 0, "stopped_machines": 0, "corrective_orders": 0}'::jsonb;
    END IF;

    -- disponibilidade no momento: máquinas em condição de trabalhar ÷ frota não baixada
    v_availability := CASE WHEN v_frota_util > 0
                           THEN ((v_frota_util - v_paradas)::NUMERIC / v_frota_util) * 100.0 ELSE 0 END;

    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_fuel_cost
      FROM public.abastecimentos
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(custo), 0) INTO v_total_maint_cost
      FROM public.manutencao_frota
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status <> 'cancelled';

    SELECT COALESCE(SUM(valor_compra / GREATEST(vida_util_anos, 1) / 12), 0) INTO v_depreciation
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status <> 'inactive';

    -- MTBF só faz sentido em horas: horas das máquinas de horímetro ÷ corretivas dessas máquinas
    SELECT COALESCE(SUM(COALESCE(horimetro_atual, 0)), 0) INTO v_horas
      FROM public.maquinas
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND NOT public.fn_maquina_usa_km(tipo_medidor);

    SELECT COUNT(*) INTO v_corretivas
      FROM public.manutencao_frota o
      JOIN public.maquinas m ON m.id = o.maquina_id
     WHERE o.tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR o.fazenda_id = p_fazenda_id)
       AND o.tipo = 'corretiva' AND o.status <> 'cancelled'
       AND NOT public.fn_maquina_usa_km(m.tipo_medidor);

    v_mtbf := CASE WHEN v_corretivas > 0 THEN v_horas / v_corretivas ELSE 0 END;

    RETURN jsonb_build_object(
        'availability', ROUND(v_availability, 1),
        'total_tco', ROUND(v_total_fuel_cost + v_total_maint_cost + v_depreciation, 2),
        'mtbf', ROUND(v_mtbf, 0),
        'fuel_cost', ROUND(v_total_fuel_cost, 2),
        'maint_cost', ROUND(v_total_maint_cost, 2),
        'depreciation_month', ROUND(v_depreciation, 2),
        'total_machines', v_total_machines,
        'stopped_machines', v_paradas,
        'corrective_orders', v_corretivas
    );
END;
$function$;

-- public.cancelar_nota_saida(uuid,text)
CREATE OR REPLACE FUNCTION public.cancelar_nota_saida(p_nota_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    v_origem  text;
    v_n       int;
    v_pend    int;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar notas de saída.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).';
    END IF;

    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota_id FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN
        RAISE EXCEPTION 'A nota já está cancelada.';
    END IF;
    IF n.estado_fiscal NOT IN ('INTERNA', 'RASCUNHO', 'REJEITADA') THEN
        RAISE EXCEPTION 'Nota com documento fiscal (%): o cancelamento é feito por evento na SEFAZ.', n.estado_fiscal;
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A nota tem título já recebido: estorne o recebimento no Financeiro antes de cancelar.';
    END IF;

    IF n.romaneio_id IS NOT NULL THEN
        -- O título pertence ao romaneio: apenas solta o vínculo.
        UPDATE public.contas_receber SET nota_saida_id = NULL WHERE nota_saida_id = n.id;
    ELSE
        SELECT count(*) INTO v_pend FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        UPDATE public.contas_receber SET status = 'CANCELADO'
         WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> v_pend THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não puderam ser cancelados (%/%). Nada foi alterado.', v_n, v_pend;
        END IF;
        v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);
        IF EXISTS (SELECT 1 FROM public.movimentacoes_estoque
                    WHERE tenant_id = n.tenant_id AND origem_destino = v_origem AND tipo = 'SAIDA') THEN
            -- O estorno é parte do cancelamento (permissão já checada acima: comercial_pedidos:write).
            PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
            PERFORM public.estornar_movimentacoes_por_origem(n.tenant_id, v_origem, 'SAIDA');
            PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        END IF;
    END IF;

    UPDATE public.notas_saida
       SET status = 'canceled', estado_fiscal = 'CANCELADA', cancelada_em = now(), cancelamento_motivo = trim(p_motivo)
     WHERE id = n.id;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'CANCELAMENTO', trim(p_motivo), auth.uid());

    IF n.pedido_id IS NOT NULL THEN
        UPDATE public.pedidos_venda
           SET status = CASE WHEN romaneio_id IS NOT NULL THEN 'canceled' ELSE 'pending' END
         WHERE id = n.pedido_id AND tenant_id = n.tenant_id AND status = 'delivered'
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida o
                            WHERE o.pedido_id = n.pedido_id AND o.id <> n.id AND o.status <> 'canceled');
        GET DIAGNOSTICS v_n = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('id', n.id, 'cancelada', true);
END
$function$;

-- public.concluir_manutencao_frota(jsonb)
CREATE OR REPLACE FUNCTION public.concluir_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_res jsonb := '{}'::jsonb;
BEGIN
    IF v_id IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Ordem de serviço não informada.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    UPDATE public.manutencao_frota o
       SET status = 'completed',
           custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
           custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
           data_fim = COALESCE(NULLIF(payload->>'data_fim', '')::timestamptz, now()),
           valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
           responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END
     WHERE o.id = v_id AND o.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para concluí-la.' USING ERRCODE = '42501';
    END IF;

    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_res := public.gerar_conta_pagar_manutencao(
            v_id, v_tenant,
            NULLIF(payload->'conta_pagar'->>'fornecedor_id', '')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo');
    END IF;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'conta_pagar_id', v_res->'conta_pagar_id');
END;
$function$;

-- public.decidir_contrato(uuid,boolean,text)
CREATE OR REPLACE FUNCTION public.decidir_contrato(p_id uuid, p_aprovar boolean, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c public.contratos%ROWTYPE;
BEGIN
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'approve') THEN
        RAISE EXCEPTION 'Seu perfil não pode aprovar contratos.';
    END IF;
    SELECT * INTO c FROM public.contratos WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR NOT (c.tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.suporte_sessao_vigente(c.tenant_id)) THEN
        RAISE EXCEPTION 'Contrato não encontrado.';
    END IF;
    IF c.aprovacao <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O contrato não está pendente de aprovação.';
    END IF;
    IF c.aprovacao_solicitada_por IS NOT NULL AND c.aprovacao_solicitada_por = auth.uid() THEN
        RAISE EXCEPTION 'Quem cadastrou o contrato não pode aprová-lo: peça a outra pessoa com permissão de aprovação.';
    END IF;
    IF NOT p_aprovar AND length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo da rejeição (mínimo 5 caracteres).';
    END IF;

    PERFORM set_config('app.decisao_contrato', 'on', true);
    UPDATE public.contratos
       SET aprovacao = CASE WHEN p_aprovar THEN 'APROVADO' ELSE 'REJEITADO' END,
           aprovado_por = auth.uid(), aprovado_em = now(),
           aprovacao_motivo = NULLIF(trim(coalesce(p_motivo, '')), '')
     WHERE id = c.id;
    PERFORM set_config('app.decisao_contrato', 'off', true);

    RETURN jsonb_build_object('id', c.id, 'aprovacao', CASE WHEN p_aprovar THEN 'APROVADO' ELSE 'REJEITADO' END);
END
$function$;

-- public.excluir_abastecimento(uuid,uuid)
CREATE OR REPLACE FUNCTION public.excluir_abastecimento(p_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_mov record;
    v_res jsonb;
    v_n int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir abastecimentos.';
    END IF;
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM abastecimentos a WHERE a.id = p_id AND a.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.';
    END IF;

    -- o estoque volta porque o abastecimento está sendo excluído (INT-19)
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    FOR v_mov IN
        SELECT m.id FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.observacao = 'abastecimento_id:' || p_id::text
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    LOOP
        v_res := public.estornar_movimentacao(v_mov.id, p_tenant_id);
        IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'Não foi possível devolver o combustível ao estoque: %. O abastecimento não foi excluído.',
                COALESCE(v_res->>'error', 'estorno recusado');
        END IF;
        v_n := v_n + 1;
    END LOOP;

    PERFORM set_config('tauze.estorno_pelo_documento', '', true);
    DELETE FROM abastecimentos WHERE id = p_id AND tenant_id = p_tenant_id;
    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
END;
$function$;

-- public.execute_audit_count(uuid,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.execute_audit_count(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_fazenda_id UUID;
    v_deposito_id UUID;
    v_ajuste_automatico BOOLEAN;
    v_status TEXT;
    v_produto_id UUID;
    v_lote VARCHAR;
    v_validade DATE;
    v_qtd_encontrada NUMERIC;
    v_qtd_sistema NUMERIC;
    v_divergencia NUMERIC;
    v_custo_medio NUMERIC;
    v_custo_divergencia NUMERIC;
    v_total_custo_perdas NUMERIC := 0;
    v_total_items INTEGER := 0;
    v_total_acertos INTEGER := 0;
    v_acuracia_item NUMERIC;
    v_soma_acuracia NUMERIC := 0;
    v_total_perdas NUMERIC := 0;
    v_total_sobras NUMERIC := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir inventários.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT fazenda_id, deposito_id, ajuste_automatico, status
      INTO v_fazenda_id, v_deposito_id, v_ajuste_automatico, v_status
      FROM public.auditorias_estoque
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;

    IF v_deposito_id IS NULL THEN
        RAISE EXCEPTION 'Depósito não especificado na auditoria';
    END IF;
    -- Reexecutar aplicaria o ajuste duas vezes.
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Esta auditoria já foi concluída e os ajustes já foram aplicados.';
    END IF;
    -- Sem nenhum item contado a auditoria era concluída com 100% de acuracidade.
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'INVENTARIO_VAZIO: nenhum item foi contado; o inventário não pode ser concluído vazio.';
    END IF;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
    LOOP
        v_produto_id := (v_item->>'produto_id')::UUID;
        v_lote := v_item->>'lote';
        IF v_lote IS NULL OR v_lote = '' THEN
            v_lote := 'GERAL';
        END IF;

        IF v_item->>'data_validade' IS NOT NULL AND v_item->>'data_validade' != '' THEN
            v_validade := (v_item->>'data_validade')::DATE;
        ELSE
            v_validade := NULL;
        END IF;

        v_qtd_encontrada := COALESCE((v_item->>'quantidade_encontrada')::NUMERIC, 0);
        IF v_qtd_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;

        -- Saldo do sistema NO LOTE contado (saldos_estoque só tem uma linha "GERAL" por produto e
        -- depósito: contar por lote comparava o lote com o total).
        v_qtd_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto_id, v_deposito_id, v_lote);
        SELECT custo_medio INTO v_custo_medio
          FROM public.saldos_estoque
         WHERE tenant_id = p_tenant_id AND produto_id = v_produto_id AND deposito_id = v_deposito_id
         LIMIT 1;
        v_divergencia := v_qtd_encontrada - v_qtd_sistema;

        IF v_custo_medio IS NULL OR v_custo_medio = 0 THEN
            SELECT custo_medio INTO v_custo_medio FROM public.produtos WHERE id = v_produto_id;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        v_custo_divergencia := v_divergencia * v_custo_medio;
        v_total_custo_perdas := v_total_custo_perdas + v_custo_divergencia;

        v_total_items := v_total_items + 1;
        IF v_divergencia = 0 THEN
            v_total_acertos := v_total_acertos + 1;
        END IF;
        -- Acuracidade do item: 100% quando bate; cai na proporção da diferença (sobre o maior entre
        -- o saldo do sistema e o contado). Antes era tudo-ou-nada: 5% de diferença valia 0%.
        IF GREATEST(v_qtd_sistema, v_qtd_encontrada) = 0 THEN
            v_acuracia_item := 1;
        ELSE
            v_acuracia_item := 1 - LEAST(1, ABS(v_divergencia) / GREATEST(v_qtd_sistema, v_qtd_encontrada));
        END IF;
        v_soma_acuracia := v_soma_acuracia + v_acuracia_item;
        -- Falta (contou menos) é perda; sobra (contou mais) é ganho. Somar os dois com sinal
        -- escondia a perda e a tela mostrava sobra como "prejuízo".
        IF v_custo_divergencia < 0 THEN
            v_total_perdas := v_total_perdas - v_custo_divergencia;
        ELSE
            v_total_sobras := v_total_sobras + v_custo_divergencia;
        END IF;

        INSERT INTO public.auditoria_itens (
            auditoria_id, tenant_id, produto_id, lote, data_validade,
            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia
        ) VALUES (
            p_auditoria_id, p_tenant_id, v_produto_id, v_lote, v_validade,
            v_qtd_sistema, v_qtd_encontrada, v_divergencia, v_custo_divergencia
        );

        IF v_ajuste_automatico = TRUE AND v_divergencia != 0 THEN
            INSERT INTO public.movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, lote, data_validade,
                tipo, quantidade, custo_unitario, custo_total,
                origem, responsavel, observacao, data_movimentacao
            ) VALUES (
                p_tenant_id, v_fazenda_id, v_produto_id, v_deposito_id, NULLIF(v_lote, 'GERAL'), v_validade,
                CASE WHEN v_divergencia > 0 THEN 'ENTRADA' ELSE 'SAIDA' END,
                ABS(v_divergencia), v_custo_medio, ABS(v_custo_divergencia),
                'INVENTARIO', 'Sistema', 'Ajuste Automático de Inventário', NOW()
            );
        END IF;
    END LOOP;

    UPDATE public.auditorias_estoque
       SET status = 'completed',
           items_count = v_total_items,
           accuracy = CASE WHEN v_total_items > 0 THEN round((v_soma_acuracia / v_total_items::NUMERIC) * 100, 1) ELSE 100 END,
           custo_divergencia = v_total_custo_perdas,
           custo_perdas = v_total_perdas,
           custo_sobras = v_total_sobras
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;

-- public.execute_stock_transfer(uuid,uuid,uuid,uuid,numeric,text)
CREATE OR REPLACE FUNCTION public.execute_stock_transfer(p_tenant_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_responsavel text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_fazenda_origem UUID;
    v_fazenda_destino UUID;
    v_saldo_origem NUMERIC;
    v_custo_medio NUMERIC;
    v_mov_out_id UUID;
    v_mov_in_id UUID;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('logistica', 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF;
    IF p_quantidade <= 0 THEN
        RAISE EXCEPTION 'A quantidade a transferir deve ser maior que zero.';
    END IF;

    IF p_deposito_origem = p_deposito_destino THEN
        RAISE EXCEPTION 'O depósito de destino deve ser diferente da origem.';
    END IF;

    SELECT quantidade, custo_medio INTO v_saldo_origem, v_custo_medio
      FROM public.saldos_estoque
     WHERE tenant_id = p_tenant_id
       AND produto_id = p_produto_id
       AND deposito_id = p_deposito_origem;

    IF v_saldo_origem IS NULL OR v_saldo_origem < p_quantidade THEN
        RAISE EXCEPTION 'Saldo insuficiente no depósito de origem para realizar a transferência.';
    END IF;

    SELECT fazenda_id INTO v_fazenda_origem FROM public.depositos WHERE id = p_deposito_origem AND tenant_id = p_tenant_id;
    SELECT fazenda_id INTO v_fazenda_destino FROM public.depositos WHERE id = p_deposito_destino AND tenant_id = p_tenant_id;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
        custo_unitario, custo_total, origem, responsavel, observacao
    ) VALUES (
        p_tenant_id, v_fazenda_origem, p_produto_id, p_deposito_origem, 'SAIDA', p_quantidade,
        v_custo_medio, (p_quantidade * COALESCE(v_custo_medio, 0)), 'TRANSFERENCIA', p_responsavel,
        'Transferência para Depósito Destino'
    ) RETURNING id INTO v_mov_out_id;

    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
        custo_unitario, custo_total, origem, responsavel, observacao
    ) VALUES (
        p_tenant_id, v_fazenda_destino, p_produto_id, p_deposito_destino, 'ENTRADA', p_quantidade,
        v_custo_medio, (p_quantidade * COALESCE(v_custo_medio, 0)), 'TRANSFERENCIA', p_responsavel,
        'Transferência do Depósito Origem'
    ) RETURNING id INTO v_mov_in_id;

    RETURN jsonb_build_object(
        'success', true,
        'movimentacao_out', v_mov_out_id,
        'movimentacao_in', v_mov_in_id
    );
END;
$function$;

-- public.fn_custo_medio_em_info(uuid,uuid,uuid,date)
CREATE OR REPLACE FUNCTION public.fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS TABLE(custo_medio numeric, tem_historico boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_dep uuid;
    r RECORD;
    v_qtd numeric;
    v_cm numeric;
    v_teve boolean;
    v_nova numeric;
    v_origem_tipo text;
    v_origem_custo numeric;
    v_soma_q numeric := 0;
    v_soma_v numeric := 0;
    v_ultimo numeric := 0;
    v_tem boolean := false;
    v_atual numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Fallback: custo médio atual (do depósito, se pedido e houver; senão do produto).
    SELECT COALESCE(
               (SELECT NULLIF(s.custo_medio, 0) FROM public.saldos_estoque s
                 WHERE p_deposito_id IS NOT NULL AND s.produto_id = p_produto_id AND s.deposito_id = p_deposito_id),
               (SELECT p.custo_medio FROM public.produtos p WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id),
               0)
      INTO v_atual;

    IF p_produto_id IS NULL OR p_data IS NULL THEN
        RETURN QUERY SELECT v_atual, false;
        RETURN;
    END IF;

    FOR v_dep IN
        SELECT DISTINCT m.deposito_id FROM public.movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id IS NOT NULL
           AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
    LOOP
        v_qtd := 0; v_cm := 0; v_teve := false;
        FOR r IN
            SELECT m.id, m.tipo, m.quantidade, m.custo_unitario, m.observacao
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id = v_dep
               AND m.data_movimentacao::date <= p_data
             ORDER BY m.data_movimentacao ASC, m.created_at ASC
        LOOP
            IF r.tipo = 'ENTRADA' THEN
                v_teve := true;
                v_nova := v_qtd + r.quantidade;
                IF v_nova > 0 THEN
                    v_cm := ((v_qtd * v_cm) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova;
                END IF;
                v_qtd := v_nova;
            ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
                v_nova := v_qtd - r.quantidade;
                IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                    SELECT x.tipo, COALESCE(x.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                      FROM public.movimentacoes_estoque x
                     WHERE x.id = substring(r.observacao from 12)::uuid AND x.tenant_id = p_tenant_id;
                    IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova > 0 THEN
                        v_cm := GREATEST(((v_qtd * v_cm) - (r.quantidade * v_origem_custo)) / v_nova, 0);
                    END IF;
                END IF;
                v_qtd := v_nova;
            END IF;
        END LOOP;
        IF v_teve THEN
            IF p_deposito_id IS NOT NULL THEN
                v_tem := true; v_ultimo := v_cm;
            ELSIF v_qtd > 0 THEN
                v_tem := true; v_soma_q := v_soma_q + v_qtd; v_soma_v := v_soma_v + (v_qtd * v_cm);
            END IF;
        END IF;
    END LOOP;

    IF NOT v_tem THEN
        RETURN QUERY SELECT v_atual, false;
    ELSIF p_deposito_id IS NOT NULL THEN
        RETURN QUERY SELECT v_ultimo, true;
    ELSE
        RETURN QUERY SELECT v_soma_v / v_soma_q, true;
    END IF;
END;
$function$;

-- public.fn_nota_entrada_gerar_titulo(uuid,uuid,uuid,uuid,text,numeric,date,text,text,text)
CREATE OR REPLACE FUNCTION public.fn_nota_entrada_gerar_titulo(p_tenant_id uuid, p_nota_id uuid, p_fazenda_id uuid, p_fornecedor_id uuid, p_descricao text, p_valor numeric, p_vencimento date, p_metodo text, p_centro_custo text, p_tipo_retencao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;
  if not exists (select 1 from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id) then
    raise exception 'Nota de entrada não encontrada nesta empresa.';
  end if;
  insert into contas_pagar (
    tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento,
    status, metodo_pagamento, nota_entrada_id, centro_custo, tipo_retencao
  ) values (
    p_tenant_id, p_fazenda_id, p_fornecedor_id, p_descricao, p_valor, p_vencimento,
    'PENDENTE', p_metodo, p_nota_id, p_centro_custo, p_tipo_retencao
  );
end;
$function$;

-- public.fn_os_item_baixa_estoque()
CREATE OR REPLACE FUNCTION public.fn_os_item_baixa_estoque()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_os record;
    v_maquina text;
    v_mov uuid;
    v_custo numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar peças em ordens de serviço.' USING ERRCODE = '42501';
    END IF;

    SELECT o.id, o.tenant_id, o.fazenda_id, o.maquina_id, o.status, o.responsavel INTO v_os
      FROM public.manutencao_frota o WHERE o.id = NEW.manutencao_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF auth.uid() IS NOT NULL AND v_os.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_os.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: a ordem de serviço é de outro cliente.' USING ERRCODE = '42501';
    END IF;
    IF v_os.status = 'cancelled' THEN
        RAISE EXCEPTION 'Esta ordem de serviço está cancelada: reabra a OS antes de lançar peças.' USING ERRCODE = '22023';
    END IF;

    NEW.id := COALESCE(NEW.id, gen_random_uuid());
    NEW.tenant_id := v_os.tenant_id;
    NEW.fazenda_id := v_os.fazenda_id;

    IF NOT EXISTS (SELECT 1 FROM public.produtos p
                    WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id AND p.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Peça inválida ou excluída do cadastro de produtos.' USING ERRCODE = '23503';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.depositos d
                    WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id AND d.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde a peça sai.' USING ERRCODE = '23503';
    END IF;

    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_os.maquina_id;

    -- A saída é registrada no dia em que a peça é lançada (é quando ela deixa o almoxarifado).
    -- A data segue a mesma base do estorno do Estoque (CURRENT_DATE do banco): o kardex ordena
    -- por data e depois por horário, e saída + devolução + nova saída precisam cair na mesma data.
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
        origem_destino, responsavel, observacao, created_at
    ) VALUES (
        NEW.tenant_id, NEW.fazenda_id, NEW.produto_id, NEW.deposito_id, 'SAIDA', NEW.quantidade,
        CURRENT_DATE,
        'Manutenção: ' || COALESCE(v_maquina, 'máquina'),
        COALESCE(NULLIF(btrim(COALESCE(v_os.responsavel, '')), ''), 'Sistema'),
        'manutencao_item:' || NEW.id::text,
        -- horário real (não o do início da transação): ao trocar a quantidade de uma peça, a
        -- devolução e a nova saída acontecem na mesma gravação e o kardex ordena por este campo
        clock_timestamp()
    ) RETURNING id, custo_unitario INTO v_mov, v_custo;

    NEW.movimentacao_id := v_mov;
    NEW.custo_unitario := COALESCE(v_custo, 0);
    RETURN NEW;
END;
$function$;

-- public.fn_saldo_do_lote(uuid,uuid,uuid,text)
CREATE OR REPLACE FUNCTION public.fn_saldo_do_lote(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_total numeric;
BEGIN
    -- execute_audit_count roda com o usuário logado, que não tem acesso direto a fn_simula_lotes:
    -- esta função (definer) faz a ponte, só dentro do cliente da sessão.
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(s.quantidade), 0) INTO v_total
      FROM public.fn_simula_lotes(p_tenant_id, p_produto_id, p_deposito_id) s
     WHERE (NULLIF(NULLIF(btrim(COALESCE(p_lote, '')), ''), 'GERAL') IS NULL AND s.papel = 'SEM_LOTE')
        OR (s.papel = 'SALDO' AND s.lote = btrim(p_lote));
    RETURN v_total;
END;
$function$;

-- public.fn_tenant_autorizado(uuid)
CREATE OR REPLACE FUNCTION public.fn_tenant_autorizado(p_tenant_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth_helpers', 'auth'
AS $function$
  SELECT p_tenant_id IS NOT NULL AND (
       coalesce(auth.role(), '') = 'service_role'
    OR p_tenant_id = auth_helpers.get_auth_tenant()
    OR auth_helpers.suporte_sessao_vigente(p_tenant_id)
  );
$function$;

-- public.fn_usuario_acesso_info(uuid)
CREATE OR REPLACE FUNCTION public.fn_usuario_acesso_info(p_id uuid)
 RETURNS TABLE(ultimo_acesso timestamp with time zone, convite_pendente boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
  SELECT u.last_sign_in_at, (u.last_sign_in_at IS NULL)
    FROM auth.users u
   WHERE u.id = p_id
     AND (EXISTS (SELECT 1 FROM public.tenant_membros m WHERE m.user_id = u.id AND auth_helpers.pode_acessar_tenant(m.tenant_id))
          OR (auth_helpers.is_saas_admin() AND u.id = auth.uid()));
$function$;

-- public.fn_usuario_auth_info(uuid)
CREATE OR REPLACE FUNCTION public.fn_usuario_auth_info(p_id uuid)
 RETURNS TABLE(inativo boolean, mfa_ativo boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
  SELECT
    (u.banned_until IS NOT NULL AND u.banned_until > now()) AS inativo,
    EXISTS (SELECT 1 FROM auth.mfa_factors f WHERE f.user_id = u.id AND f.status = 'verified') AS mfa_ativo
  FROM auth.users u
  WHERE u.id = p_id
    AND (EXISTS (SELECT 1 FROM public.tenant_membros m WHERE m.user_id = u.id AND auth_helpers.pode_acessar_tenant(m.tenant_id))
          OR (auth_helpers.is_saas_admin() AND u.id = auth.uid()));
$function$;

-- public.generate_auto_purchase_request(uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION public.generate_auto_purchase_request(p_produto_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_produto record;
  v_estoque numeric;
  v_falta numeric;
  v_total numeric;
  v_id uuid;
begin
  -- Função DEFINER: o tenant vem do chamador, então a permissão é conferida aqui.
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (
      p_tenant_id = auth_helpers.get_auth_tenant()
      and (fn_pode_modulo('logistica', 'write') or fn_pode_modulo('compras_pedidos', 'write'))
    )
  ) then
    raise exception 'Acesso negado: sem permissão para solicitar compra nesta empresa.'
      using errcode = '42501';
  end if;

  if not exists (
    select 1 from public.fazendas where id = p_fazenda_id and tenant_id = p_tenant_id
  ) then
    raise exception 'Fazenda não encontrada para esta empresa.';
  end if;

  select p.id,
         p.nome,
         coalesce(nullif(p.unidade, ''), nullif(p.unidade_medida, ''), 'UN') as unidade,
         coalesce(p.estoque_minimo, 0) as estoque_minimo,
         coalesce(nullif(p.custo_medio, 0), nullif(p.custo_ultima_compra, 0),
                  nullif(p.custo_padrao, 0), 0) as custo,
         p.tipo,
         p.is_storable
    into v_produto
    from public.produtos p
   where p.id = p_produto_id
     and p.tenant_id = p_tenant_id
     and p.deleted_at is null;

  if not found then
    raise exception 'Produto não encontrado nesta empresa.';
  end if;

  if v_produto.estoque_minimo <= 0 then
    raise exception 'Defina o estoque mínimo de "%" antes de pedir a reposição.', v_produto.nome;
  end if;

  select coalesce(sum(s.quantidade), 0)
    into v_estoque
    from public.saldos_estoque s
   where s.produto_id = p_produto_id
     and s.tenant_id = p_tenant_id;

  if v_estoque >= v_produto.estoque_minimo then
    raise exception 'O estoque atual (% %) já atende o mínimo (% %). Não é necessário repor.',
      v_estoque, v_produto.unidade, v_produto.estoque_minimo, v_produto.unidade;
  end if;

  -- Não empilha solicitações do mesmo produto enquanto a anterior está em triagem.
  if exists (
    select 1
      from public.solicitacoes_compra sc
     where sc.tenant_id = p_tenant_id
       and sc.status = 'pending'
       and sc.itens @> jsonb_build_array(jsonb_build_object('produto_id', p_produto_id::text))
  ) then
    raise exception 'Já existe uma solicitação de compra em aberto para "%".', v_produto.nome;
  end if;

  v_falta := v_produto.estoque_minimo - v_estoque;
  v_total := round(v_falta * v_produto.custo, 2);

  insert into public.solicitacoes_compra (
    titulo, departamento, prioridade, valor_estimado, descricao, status, solicitante,
    fazenda_id, tenant_id, itens
  ) values (
    'Reposição de Insumo: ' || v_produto.nome,
    'Estoque',
    'high',
    v_total,
    'Reposição pedida pelo Estoque: saldo abaixo do mínimo. Saldo atual: ' || v_estoque || ' '
      || v_produto.unidade || ' | Mínimo: ' || v_produto.estoque_minimo || ' '
      || v_produto.unidade || '.'
      || case when v_produto.custo = 0
              then ' Produto ainda sem custo registrado: valor estimado a definir na cotação.'
              else '' end,
    'pending',
    'Estoque (reposição automática)',
    p_fazenda_id,
    p_tenant_id,
    jsonb_build_array(jsonb_build_object(
      'produto_id', p_produto_id::text,
      'nome', v_produto.nome,
      'quantidade', v_falta,
      'unidade', v_produto.unidade,
      'preco_unitario', v_produto.custo,
      'total', v_total,
      'tipo', v_produto.tipo,
      'is_storable', v_produto.is_storable
    ))
  )
  returning id into v_id;

  return v_id;
end;
$function$;

-- public.gerar_conta_pagar_abastecimento(uuid,uuid,date,text)
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_abastecimento(p_id uuid, p_tenant_id uuid, p_vencimento date, p_metodo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ab record;
    v_maquina text;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de abastecimento.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT a.* INTO v_ab FROM public.abastecimentos a
     WHERE a.id = p_id AND a.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(v_ab.is_interno, TRUE) THEN
        RAISE EXCEPTION 'Abastecimento na bomba interna não gera conta a pagar: o combustível já foi pago na compra.' USING ERRCODE = '22023';
    END IF;
    IF v_ab.fornecedor_id IS NULL THEN
        RAISE EXCEPTION 'Informe o posto (fornecedor) do abastecimento para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_ab.maquina_id;

    v_conta := public.fn_frota_titulo_grava(
        v_ab.conta_pagar_id, p_tenant_id, v_ab.fazenda_id, v_ab.fornecedor_id,
        left('Abastecimento — ' || COALESCE(v_maquina, 'máquina') || ' — '
             || public.fn_frota_num(v_ab.litros) || ' L'
             || COALESCE(' de ' || NULLIF(btrim(v_ab.tipo_combustivel), ''), '')
             || COALESCE(' — recibo ' || NULLIF(btrim(v_ab.numero_recibo), ''), ''), 200),
        v_ab.valor_total, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Combustível'),
        'Frota: ' || COALESCE(v_maquina, 'máquina'));

    UPDATE public.abastecimentos SET conta_pagar_id = v_conta WHERE id = p_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(COALESCE(v_ab.valor_total, 0), 2));
END;
$function$;

-- public.gerar_conta_pagar_manutencao(uuid,uuid,uuid,date,text)
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_manutencao(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_os record;
    v_maquina text;
    v_valor numeric;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de ordem de serviço.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT o.* INTO v_os FROM public.manutencao_frota o
     WHERE o.id = p_id AND o.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF v_os.status = 'cancelled' THEN
        RAISE EXCEPTION 'Ordem de serviço cancelada não gera conta a pagar.' USING ERRCODE = '22023';
    END IF;

    v_valor := COALESCE(v_os.custo_pecas_externas, 0) + COALESCE(v_os.custo_mao_obra, 0);
    IF v_valor <= 0 THEN
        RAISE EXCEPTION 'Esta OS não tem peças/serviços de fora nem mão de obra a pagar. (As peças do almoxarifado já foram pagas na compra.)'
            USING ERRCODE = '22023';
    END IF;
    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_os.maquina_id;

    v_conta := public.fn_frota_titulo_grava(
        v_os.conta_pagar_id, p_tenant_id, v_os.fazenda_id, p_fornecedor_id,
        left('Manutenção ' || v_os.tipo || ' — ' || COALESCE(v_maquina, 'máquina')
             || COALESCE(' — ' || NULLIF(btrim(v_os.descricao), ''), ''), 200),
        v_valor, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Manutenção de Frota'),
        'Frota: ' || COALESCE(v_maquina, 'máquina'));

    UPDATE public.manutencao_frota SET fornecedor_id = p_fornecedor_id, conta_pagar_id = v_conta
     WHERE id = p_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(v_valor, 2));
END;
$function$;

-- public.gerar_solicitacao_compra_lote(uuid,uuid[],uuid)
CREATE OR REPLACE FUNCTION public.gerar_solicitacao_compra_lote(p_tenant_id uuid, p_produto_ids uuid[], p_user_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_produto_id uuid;
    v_count integer := 0;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    -- A implementação real dependerá da existência do módulo de compras.
    -- Aqui criamos o contrato da RPC que será acionada pelo frontend.
    
    FOREACH v_produto_id IN ARRAY p_produto_ids
    LOOP
        v_count := v_count + 1;
        -- INSERT INTO solicitacoes_compra ... 
    END LOOP;

    RETURN jsonb_build_object('success', true, 'message', v_count || ' solicitações de compra geradas com sucesso');
END;
$function$;

-- public.get_abc_curve(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_abc_curve(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_total_value NUMERIC;
    v_result JSONB;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a curva ABC do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS quantidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0) * COALESCE(p.custo_medio, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade * s.custo_medio) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS valor_total
          FROM produtos p
         WHERE p.tenant_id = p_tenant_id AND p.is_active = TRUE AND p.deleted_at IS NULL
    ),
    ranked AS (SELECT * FROM base WHERE valor_total > 0)
    SELECT SUM(valor_total) INTO v_total_value FROM ranked;

    IF COALESCE(v_total_value, 0) <= 0 THEN
        RETURN '[]'::jsonb;
    END IF;

    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS quantidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0) * COALESCE(p.custo_medio, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade * s.custo_medio) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS valor_total
          FROM produtos p
         WHERE p.tenant_id = p_tenant_id AND p.is_active = TRUE AND p.deleted_at IS NULL
    ),
    cumulative AS (
        SELECT *,
               SUM(valor_total) OVER (ORDER BY valor_total DESC, nome) AS accumulated
          FROM base WHERE valor_total > 0
    ),
    classe_a AS (
        -- Classe A = itens até cruzar 80% (inclui o item que cruza; antes ele era descartado).
        SELECT *, ((accumulated - valor_total) / v_total_value) * 100 AS antes_pct
          FROM cumulative
         WHERE ((accumulated - valor_total) / v_total_value) * 100 < 80
         ORDER BY valor_total DESC, nome
         LIMIT 5
    )
    SELECT jsonb_agg(jsonb_build_object(
               'nome', nome,
               'valor_total', valor_total,
               'quantidade', quantidade,
               'unidade', unidade,
               'percentage', (valor_total / v_total_value) * 100,
               'classification', 'A'
           ) ORDER BY valor_total DESC, nome)
      INTO v_result
      FROM classe_a;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- public.get_average_ecc_latest(uuid,uuid,integer)
CREATE OR REPLACE FUNCTION public.get_average_ecc_latest(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 100)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    avg_ecc numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(AVG(ecc), 0) INTO avg_ecc
    FROM (
        SELECT ecc 
        FROM public.manejo_reproducao 
        WHERE tenant_id = p_tenant_id
          AND ecc IS NOT NULL
          AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
        ORDER BY created_at DESC
        LIMIT p_limit
    ) sub;
    
    RETURN avg_ecc;
END;
$function$;

-- public.get_average_weight_latest(uuid,uuid,integer)
CREATE OR REPLACE FUNCTION public.get_average_weight_latest(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 200)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    avg_weight numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(AVG(peso), 0) INTO avg_weight
    FROM (
        SELECT peso 
        FROM public.pesagens 
        WHERE tenant_id = p_tenant_id
          AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
        ORDER BY data_pesagem DESC
        LIMIT p_limit
    ) sub;
    
    RETURN avg_weight;
END;
$function$;

-- public.get_certificados_digitais(uuid)
CREATE OR REPLACE FUNCTION public.get_certificados_digitais(p_tenant_id uuid)
 RETURNS TABLE(id uuid, tenant_id uuid, company_id uuid, titular character varying, cnpj_cpf character varying, data_vencimento timestamp with time zone, created_at timestamp with time zone, updated_at timestamp with time zone, tem_senha boolean, tem_arquivo boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF NOT (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'read'))
  ) THEN
    RAISE EXCEPTION 'Acesso negado aos certificados deste tenant';
  END IF;

  RETURN QUERY
    SELECT c.id, c.tenant_id, c.company_id, c.titular, c.cnpj_cpf, c.data_vencimento,
           c.created_at, c.updated_at,
           (c.senha_cifrada IS NOT NULL) AS tem_senha,
           (c.pfx_base64 IS NOT NULL AND c.pfx_base64 <> '') AS tem_arquivo
    FROM public.certificados_digitais c
    WHERE c.tenant_id = p_tenant_id
    ORDER BY c.created_at DESC;
END;
$function$;

-- public.get_company_global_metrics(uuid)
CREATE OR REPLACE FUNCTION public.get_company_global_metrics(p_tenant_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_units int;
    v_matriz_count int;
    v_total_farms int;
    v_total_area numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    -- Contagem de Unidades (Empresas/Filiais)
    SELECT COUNT(*) INTO v_total_units 
    FROM unidades 
    WHERE tenant_id = p_tenant_id;
    
    -- Contagem de Matrizes
    SELECT COUNT(*) INTO v_matriz_count 
    FROM unidades 
    WHERE tenant_id = p_tenant_id AND (tipo ILIKE 'Matriz' OR tipo ILIKE 'Sede');
    
    -- Contagem de Fazendas e Área Total
    SELECT COUNT(*), COALESCE(SUM(CAST(area_total AS numeric)), 0)
    INTO v_total_farms, v_total_area
    FROM fazendas
    WHERE tenant_id = p_tenant_id;

    RETURN json_build_object(
        'totalUnits', v_total_units,
        'matrizCount', v_matriz_count,
        'totalFarms', v_total_farms,
        'totalArea', v_total_area
    );
END;
$function$;

-- public.get_finance_summary(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_payable DECIMAL := 0;
    v_total_receivable DECIMAL := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resumo financeiro.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_payable
    FROM public.contas_pagar
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'PENDENTE';

    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_receivable
    FROM public.contas_receber
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'PENDENTE';

    RETURN jsonb_build_object(
        'total_payable', v_total_payable,
        'total_receivable', v_total_receivable
    );
END;
$function$;

-- public.get_fleet_fuel_kpis(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_fleet_fuel_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(total_litros numeric, gasto_total numeric, preco_medio numeric, total_abastecimentos bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
  RETURN QUERY
  SELECT 
    COALESCE(SUM(litros), 0) AS total_litros,
    COALESCE(SUM(valor_total), 0) AS gasto_total,
    CASE 
      WHEN SUM(litros) > 0 THEN COALESCE(SUM(valor_total) / SUM(litros), 0)
      ELSE 0
    END AS preco_medio,
    COUNT(id) AS total_abastecimentos
  FROM abastecimentos
  WHERE tenant_id = p_tenant_id
    AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
END;
$function$;

-- public.get_ia_monte_carlo_projection(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_ia_monte_carlo_projection(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_revenue NUMERIC := 0;
    v_expenses NUMERIC := 0;
    v_base_profit NUMERIC := 0;
    v_sharpe NUMERIC := 0;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(valor_total), 0) INTO v_revenue
    FROM public.contas_receber
    WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(valor_total), 0) INTO v_expenses
    FROM public.contas_pagar
    WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    v_base_profit := v_revenue - v_expenses;

    -- Sharpe = margem liq / desvio estimado (15%)
    IF v_revenue > 0 THEN
        v_sharpe := ROUND((v_base_profit / v_revenue) / 0.15, 2);
    END IF;

    RETURN jsonb_build_object(
        'base_profit', v_base_profit,
        'total_receitas', v_revenue,
        'total_despesas', v_expenses,
        'var_95', ROUND(v_revenue * 0.15, 2),
        'sharpe_ratio', v_sharpe
    );
END;
$function$;

-- public.get_inventory_dashboard_stats(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_inventory_dashboard_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_capital numeric;
    v_rupturas integer;
    v_a_vencer integer;
    v_vencidos integer;
    v_saidas_90d numeric;
    v_giro numeric;
    v_acuracidade numeric;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Capital imobilizado (valor do estoque)
    -- Com fazenda: valor dos depósitos DELA (saldos_estoque x depositos.fazenda_id). Antes filtrava pela
    -- fazenda de cadastro do produto e somava o saldo da empresa inteira.
    SELECT COALESCE(SUM(s.quantidade * s.custo_medio), 0) INTO v_capital
      FROM public.saldos_estoque s
      JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_storable = true
      JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
     WHERE s.tenant_id = p_tenant_id
       AND s.quantidade > 0
       AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id);

    -- Rupturas (abaixo do mínimo)
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND COALESCE(p.estoque_minimo, 0) > 0
       AND (SELECT COALESCE(SUM(s.quantidade), 0)
              FROM public.saldos_estoque s
              JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
             WHERE s.produto_id = p.id
               AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)) < p.estoque_minimo;

    -- Vencimentos: produtos com saldo em lote que vence em até 30 dias (ou já venceu)
    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + 30),
           COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade < v_hoje)
      INTO v_a_vencer, v_vencidos
      FROM public.get_lotes_estoque(p_tenant_id, p_fazenda_id, NULL) l
     WHERE l.validade IS NOT NULL;

    -- Giro anualizado: valor consumido nos últimos 90 dias (sem transferências e estornos)
    -- projetado para 365 dias, dividido pelo capital atual.
    SELECT COALESCE(SUM(m.quantidade * COALESCE(m.custo_unitario, 0)), 0) INTO v_saidas_90d
      FROM public.movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
       AND m.deleted_at IS NULL
       AND m.data_movimentacao >= v_hoje - 90
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.origem, '') NOT IN ('INVENTARIO', 'AJUSTE')
       AND COALESCE(m.origem_destino, '') !~* '^[[:space:]]*(Perda|Quebra|Ajuste|Vencimento|Doa[cç][aã]o|Descarte)'
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT);
    v_giro := CASE WHEN v_capital > 0 THEN ROUND((v_saidas_90d * 365.0 / 90.0) / v_capital, 2) ELSE 0 END;

    -- Acuracidade: média das contagens (inventários) concluídas nos últimos 180 dias
    SELECT ROUND(AVG(a.accuracy), 1) INTO v_acuracidade
      FROM public.auditorias_estoque a
     WHERE a.tenant_id = p_tenant_id
       AND a.status = 'completed'
       AND a.accuracy IS NOT NULL
       AND a.data >= v_hoje - 180
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    RETURN json_build_object(
        'capital_imobilizado', v_capital,
        'itens_ruptura', v_rupturas,
        'itens_maturidade', COALESCE(v_a_vencer, 0),
        'itens_vencidos', COALESCE(v_vencidos, 0),
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;

-- public.get_inventory_kpis(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_inventory_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_movimentos integer;
    v_entradas integer;
    v_saidas integer;
    v_transferencias integer;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COUNT(*) INTO v_total_movimentos
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COUNT(*) INTO v_entradas
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND tipo IN ('ENTRADA', 'in');

    SELECT COUNT(*) INTO v_saidas
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND tipo IN ('SAIDA', 'CONSUMO', 'out');

    SELECT COUNT(*) INTO v_transferencias
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND tipo IN ('TRANSFERENCIA', 'transfer');

    RETURN json_build_object(
        'total', v_total_movimentos,
        'entradas', v_entradas,
        'saidas', v_saidas,
        'transferencias', v_transferencias
    );
END;
$function$;

-- public.get_livestock_metrics(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_livestock_metrics(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    avg_arroba numeric;
    avg_margem numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(AVG(custo_por_arroba), 0), COALESCE(AVG(((computed_weight / 30) * COALESCE(valor_arroba_venda, 300)) - custo_total_acumulado), 0) INTO avg_arroba, avg_margem
    FROM public.vw_custeio_cabeca_diario
    WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    
    RETURN json_build_object('custo_arroba', avg_arroba, 'margem', avg_margem);
END;
$function$;

-- public.get_lotes_estoque(uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_lotes_estoque(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_produto_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(produto_id uuid, produto_nome text, deposito_id uuid, lote text, validade date, quantidade numeric, dias_para_vencer integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar lotes de estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT g.pid, g.pnome, g.did, s.lote, s.validade, s.quantidade,
           CASE WHEN s.validade IS NULL THEN NULL ELSE (s.validade - v_hoje)::int END
      FROM (
            SELECT DISTINCT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome
              FROM movimentacoes_estoque m
              JOIN produtos p ON p.id = m.produto_id AND p.deleted_at IS NULL
             WHERE m.tenant_id = p_tenant_id
               AND m.deposito_id IS NOT NULL
               AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
               AND m.deleted_at IS NULL
               AND NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') IS NOT NULL
               AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
               AND (p_produto_id IS NULL OR m.produto_id = p_produto_id)
           ) g
     CROSS JOIN LATERAL public.fn_simula_lotes(p_tenant_id, g.pid, g.did) s
     WHERE s.papel = 'SALDO'
     ORDER BY g.pid, g.did, s.validade NULLS LAST, s.lote;
END;
$function$;

-- public.get_manutencao_stats(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_manutencao_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_custo NUMERIC := 0;
    v_total_intervencoes INT := 0;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(custo), 0), COUNT(*)
    INTO v_total_custo, v_total_intervencoes
    FROM public.manutencao_frota
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    RETURN json_build_object(
        'total_custo', v_total_custo,
        'total_intervencoes', v_total_intervencoes,
        'custo_medio', CASE WHEN v_total_intervencoes > 0 THEN v_total_custo / v_total_intervencoes ELSE 0 END
    );
END;
$function$;

-- public.get_paddock_support_capacity(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_paddock_support_capacity(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_area_total NUMERIC := 0;
    v_capacidade_total NUMERIC := 0;
    v_animais_ativos INT := 0;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(area), 0), COALESCE(SUM(capacidade_ua), 0)
    INTO v_area_total, v_capacidade_total
    FROM public.pastos
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    -- Se capacidade_ua não estiver preenchida, estima 2.5 UA/ha
    IF v_capacidade_total = 0 AND v_area_total > 0 THEN
        v_capacidade_total := v_area_total * 2.5;
    END IF;

    SELECT COUNT(*) INTO v_animais_ativos
    FROM public.animais
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND LOWER(status) = 'ativo';

    RETURN json_build_object(
        'capacidade_total', ROUND(v_capacidade_total),
        'area_total', v_area_total,
        'animais_ativos', v_animais_ativos,
        'taxa_ocupacao', CASE WHEN v_capacidade_total > 0 THEN ROUND((v_animais_ativos::NUMERIC / v_capacidade_total) * 100, 1) ELSE 0 END,
        'ndvi_medio', 0.72
    );
END;
$function$;

-- public.get_sales_performance(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_sales_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_faturamento NUMERIC := 0;
    v_carteira    NUMERIC := 0;
    v_ticket      NUMERIC := 0;
    v_volume      INT := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('comercial', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o desempenho de vendas.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(valor_total) FILTER (WHERE status = 'delivered'), 0),
           COALESCE(SUM(valor_total), 0),
           COUNT(*)
      INTO v_faturamento, v_carteira, v_volume
      FROM public.pedidos_venda
     WHERE tenant_id = p_tenant_id
       AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND lower(coalesce(status, '')) NOT IN ('canceled', 'cancelled', 'cancelado');

    IF v_volume > 0 THEN v_ticket := v_carteira / v_volume; END IF;

    RETURN json_build_object(
        'faturamento_total', v_faturamento,
        'carteira_total', v_carteira,
        'ticket_medio', v_ticket,
        'volume_pedidos', v_volume
    );
END;
$function$;

-- public.get_stock_coverage(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_stock_coverage(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result JSONB;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a cobertura do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    WITH consumo AS (
        -- Consumo real dos últimos 30 dias: sem transferências entre depósitos,
        -- sem estornos e sem saídas que foram estornadas.
        SELECT m.produto_id, SUM(m.quantidade) AS q_saida
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.tipo IN ('SAIDA', 'CONSUMO')
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
           AND m.data_movimentacao >= CURRENT_DATE - 30
           AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND (p_warehouse_id IS NULL OR m.deposito_id = p_warehouse_id)
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT)
         GROUP BY m.produto_id
    ),
    cobertura AS (
        SELECT p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS estoque,
               c.q_saida / 30.0 AS consumo_diario
          FROM consumo c
          JOIN produtos p ON p.id = c.produto_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND c.q_saida > 0
    ),
    criticos AS (
        SELECT nome, unidade, estoque, consumo_diario, FLOOR(estoque / consumo_diario) AS dias
          FROM cobertura
         WHERE FLOOR(estoque / consumo_diario) <= 15
         ORDER BY FLOOR(estoque / consumo_diario) ASC, nome
         LIMIT 4
    )
    SELECT jsonb_agg(jsonb_build_object(
               'nome', nome,
               'unidade', unidade,
               'currentStock', estoque,
               'dailyConsumption', consumo_diario,
               'days', dias
           ) ORDER BY dias ASC, nome)
      INTO v_result
      FROM criticos;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- public.get_tenant_storage_usage(uuid)
CREATE OR REPLACE FUNCTION public.get_tenant_storage_usage(p_tenant_id uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_bytes BIGINT;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    -- This assumes Supabase Storage objects are in the storage.objects table.
    -- We assume the object name typically starts with the tenant_id or contains it in metadata.
    -- Since we might not have permissions or exact bucket structure knowledge inside the RPC,
    -- we query it safely.
    SELECT COALESCE(SUM(metadata->>'size')::BIGINT, 0)
    INTO v_total_bytes
    FROM storage.objects
    WHERE name LIKE p_tenant_id::TEXT || '/%'
       OR metadata->>'tenant_id' = p_tenant_id::TEXT
       OR owner = p_tenant_id;
       
    RETURN v_total_bytes;
EXCEPTION
    WHEN OTHERS THEN
        -- Fallback to 0 if storage schema is inaccessible or other errors occur
        RETURN 0;
END;
$function$;

-- public.get_total_bank_balance(uuid)
CREATE OR REPLACE FUNCTION public.get_total_bank_balance(p_tenant_id uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    total numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o saldo bancário.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(saldo_atual), 0) INTO total
    FROM public.contas_bancarias
    WHERE tenant_id = p_tenant_id;
    
    RETURN total;
END;
$function$;

-- public.get_total_inventory_value(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    total numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o valor do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(estoque_atual * custo_medio), 0) INTO total
    FROM public.produtos
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
      
    RETURN total;
END;
$function$;

-- public.processar_entrada_nfe(jsonb)
CREATE OR REPLACE FUNCTION public.processar_entrada_nfe(payload jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_tenant_id uuid;
    v_company_id uuid;
    v_nota_id uuid;
    v_item jsonb;
    v_parcela jsonb;
    v_deposito_id uuid;
    v_is_storable boolean;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND (((payload->>'tenant_id')::uuid IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente((payload->>'tenant_id')::uuid)) OR (NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('compras', 'write'))) THEN RAISE EXCEPTION 'Acesso Negado: tenant ou permissao invalidos para lancar nota de entrada.' USING ERRCODE = '42501'; END IF;
    v_tenant_id := (payload->>'tenant_id')::uuid;
    v_company_id := NULLIF(payload->>'company_id', '')::uuid;

    INSERT INTO public.notas_fiscais (
        tenant_id, company_id, chave_acesso, numero_nota, serie,
        data_emissao, parceiro_id, valor_total, status, tipo
    ) VALUES (
        v_tenant_id,
        v_company_id,
        payload->>'access_key',
        payload->>'invoice_number',
        payload->>'series',
        (payload->>'issue_date')::date,
        NULLIF(payload->>'supplier_id', '')::uuid,
        (payload->>'total_value')::numeric,
        'PROCESSADA',
        'ENTRADA'
    ) RETURNING id INTO v_nota_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'items')
    LOOP
        IF (v_item->>'produto_id') IS NOT NULL AND (v_item->>'produto_id') != '' THEN
            v_deposito_id := NULLIF(v_item->>'deposito_id', '')::uuid;

            INSERT INTO public.nota_fiscal_itens (
                tenant_id, nota_fiscal_id, produto_id, deposito_id,
                quantidade, preco_unitario, total, ncm
            ) VALUES (
                v_tenant_id,
                v_nota_id,
                (v_item->>'produto_id')::uuid,
                v_deposito_id,
                (v_item->>'quantidade')::numeric,
                (v_item->>'preco_unitario')::numeric,
                (v_item->>'total')::numeric,
                v_item->>'xml_ncm'
            );

            SELECT COALESCE(is_storable, true) INTO v_is_storable
            FROM public.produtos WHERE id = (v_item->>'produto_id')::uuid;

            IF v_is_storable AND v_deposito_id IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito do item % para dar entrada no estoque.', COALESCE((SELECT nome FROM public.produtos WHERE id = (v_item->>'produto_id')::uuid), v_item->>'produto_id') USING ERRCODE = 'P0001';
            END IF;

            IF v_is_storable AND v_deposito_id IS NOT NULL THEN
                INSERT INTO public.movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                    custo_unitario, origem, observacao
                ) VALUES (
                    v_tenant_id,
                    v_company_id,
                    (v_item->>'produto_id')::uuid,
                    v_deposito_id,
                    'ENTRADA',
                    (v_item->>'quantidade')::numeric,
                    (v_item->>'preco_unitario')::numeric,
                    'NF-E',
                    'nota_fiscal_id=' || v_nota_id::text
                );
            END IF;
        END IF;
    END LOOP;

    IF (payload->>'generate_financial')::boolean = true THEN
        FOR v_parcela IN SELECT * FROM jsonb_array_elements(payload->'installments')
        LOOP
            INSERT INTO public.contas_pagar (
                tenant_id, fazenda_id, fornecedor_id, descricao,
                valor_total, data_vencimento, status
            ) VALUES (
                v_tenant_id,
                v_company_id,
                NULLIF(payload->>'supplier_id', '')::uuid,
                'NF-e ' || (payload->>'invoice_number') || ' - Parcela ' || (v_parcela->>'id'),
                (v_parcela->>'value')::numeric,
                (v_parcela->>'dueDate')::date,
                'PENDENTE'
            );
        END LOOP;
    END IF;

    RETURN v_nota_id;
END;
$function$;

-- public.proximo_numero_documento(uuid,text)
CREATE OR REPLACE FUNCTION public.proximo_numero_documento(p_tenant uuid, p_tipo text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_seed bigint := 0;
    v_n    bigint;
BEGIN
    IF p_tenant IS NULL OR NOT (p_tenant = auth_helpers.get_auth_tenant() OR auth_helpers.suporte_sessao_vigente(p_tenant)) THEN
        RAISE EXCEPTION 'Empresa inválida para gerar numeração.';
    END IF;
    IF p_tipo NOT IN ('pedido_venda', 'nota_saida') THEN
        RAISE EXCEPTION 'Tipo de documento desconhecido: %', p_tipo;
    END IF;

    -- Primeira vez: parte do maior número que já existe (dados anteriores à sequência).
    IF NOT EXISTS (SELECT 1 FROM public.doc_sequences WHERE tenant_id = p_tenant AND tipo = p_tipo) THEN
        IF p_tipo = 'pedido_venda' THEN
            SELECT COALESCE(MAX(substring(numero_pedido FROM '^PV-(\d{1,9})$')::bigint), 0) INTO v_seed
              FROM public.pedidos_venda WHERE tenant_id = p_tenant;
        ELSE
            SELECT COALESCE(MAX(numero_nota::bigint), 0) INTO v_seed
              FROM public.notas_saida WHERE tenant_id = p_tenant AND numero_nota ~ '^\d{1,9}$';
        END IF;
    END IF;

    INSERT INTO public.doc_sequences AS s (tenant_id, tipo, ultimo)
    VALUES (p_tenant, p_tipo, v_seed + 1)
    ON CONFLICT (tenant_id, tipo) DO UPDATE SET ultimo = s.ultimo + 1
    RETURNING ultimo INTO v_n;

    RETURN CASE WHEN p_tipo = 'pedido_venda' THEN 'PV-' || lpad(v_n::text, 4, '0') ELSE v_n::text END;
END
$function$;

-- public.rebuild_kardex_fn(uuid,uuid,uuid)
CREATE OR REPLACE FUNCTION public.rebuild_kardex_fn(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_estoque_atual numeric := 0;
    v_custo_medio numeric := 0;
    v_nova_quantidade numeric;
    v_origem_custo numeric;
    v_origem_tipo text;
    r RECORD;
BEGIN
    IF auth.uid() IS NOT NULL AND pg_trigger_depth() = 0 AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para reconstruir o saldo de estoque.' USING ERRCODE = '42501';
    END IF;
    /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    IF p_deposito_id IS NULL THEN
        RETURN;
    END IF;

    FOR r IN
        SELECT id, tipo, quantidade, custo_unitario, origem, observacao
        FROM public.movimentacoes_estoque
        WHERE tenant_id = p_tenant_id
          AND produto_id = p_produto_id
          AND deposito_id = p_deposito_id
        ORDER BY data_movimentacao ASC, created_at ASC
    LOOP
        IF r.tipo = 'ENTRADA' THEN
            v_nova_quantidade := v_estoque_atual + r.quantidade;
            IF v_nova_quantidade > 0 THEN
                v_custo_medio := ((v_estoque_atual * v_custo_medio) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova_quantidade;
            END IF;
            v_estoque_atual := v_nova_quantidade;

        ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
            v_nova_quantidade := v_estoque_atual - r.quantidade;

            -- Estorno de uma ENTRADA: retira da média o valor que aquela entrada trouxe.
            IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                SELECT tipo, COALESCE(custo_unitario, 0)
                  INTO v_origem_tipo, v_origem_custo
                  FROM public.movimentacoes_estoque
                 WHERE id = substring(r.observacao from 12)::uuid
                   AND tenant_id = p_tenant_id;
                IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova_quantidade > 0 THEN
                    v_custo_medio := GREATEST(
                        ((v_estoque_atual * v_custo_medio) - (r.quantidade * v_origem_custo)) / v_nova_quantidade,
                        0);
                END IF;
            END IF;
            -- Saída comum não muda o custo médio. O custo da linha é definido no INSERT
            -- (fn_movimentacao_prepara); o razão é imutável e NÃO é tocado aqui.
            v_estoque_atual := v_nova_quantidade;
        END IF;
    END LOOP;

    INSERT INTO public.saldos_estoque (tenant_id, produto_id, deposito_id, quantidade, custo_medio, valor_total)
    VALUES (p_tenant_id, p_produto_id, p_deposito_id, v_estoque_atual, v_custo_medio, v_estoque_atual * v_custo_medio)
    ON CONFLICT (produto_id, deposito_id)
    DO UPDATE SET
        quantidade = EXCLUDED.quantidade,
        custo_medio = EXCLUDED.custo_medio,
        valor_total = EXCLUDED.valor_total,
        updated_at = now();

    UPDATE public.produtos
    SET
        estoque_atual = (SELECT SUM(quantidade) FROM public.saldos_estoque WHERE produto_id = p_produto_id),
        custo_medio = COALESCE((
            SELECT SUM(custo_medio * quantidade) / NULLIF(SUM(quantidade), 0)
            FROM public.saldos_estoque
            WHERE produto_id = p_produto_id AND quantidade > 0
        ), custo_medio)
    WHERE id = p_produto_id;

    -- O custo do consumo (sanidade, trato) fica congelado no lançamento: não é reescrito aqui.
END;
$function$;

-- public.recalcular_custos_animal(uuid,date,numeric)
CREATE OR REPLACE FUNCTION public.recalcular_custos_animal(p_produto_id uuid, p_data_inicio date, p_novo_custo_medio numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
BEGIN
    IF auth.uid() IS NOT NULL AND pg_trigger_depth() = 0 AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para recalcular o custo dos animais.' USING ERRCODE = '42501';
    END IF;
    /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = p_produto_id AND auth_helpers.pode_acessar_tenant(pr.tenant_id)) THEN RAISE EXCEPTION 'Acesso Negado: produto de outro tenant.' USING ERRCODE = '42501'; END IF; 
  UPDATE public.custos_animal
  SET
    valor_unitario_aplicado = p_novo_custo_medio,
    valor_total_aplicado    = quantidade_consumida * p_novo_custo_medio
  WHERE produto_id = p_produto_id
    AND data_consumo >= p_data_inicio;

  UPDATE public.sanidade_animais
  SET
    valor_unitario_aplicado = p_novo_custo_medio,
    valor_total_aplicado    = quantidade_dose * p_novo_custo_medio
  WHERE produto_id = p_produto_id
    AND data_aplicacao >= p_data_inicio;
END;
$function$;

-- public.registrar_abastecimento(jsonb)
CREATE OR REPLACE FUNCTION public.registrar_abastecimento(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (payload->>'tenant_id')::uuid;
    v_fazenda uuid := NULLIF(payload->>'fazenda_id', '')::uuid;
    v_maquina uuid := NULLIF(payload->>'maquina_id', '')::uuid;
    v_maquina_nome text;
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_interno boolean := COALESCE((payload->>'is_interno')::boolean, TRUE);
    v_item jsonb;
    v_produto record;
    v_qtd numeric;
    v_fator numeric;
    v_deposito uuid;
    v_litros numeric := 0;
    v_valor numeric := 0;
    v_combustivel text;
    v_id uuid := gen_random_uuid();
    v_mov_id uuid;
    v_custo numeric;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar abastecimentos.';
    END IF;
    IF v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    IF v_maquina IS NULL THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: selecione a máquina ou veículo abastecido.';
    END IF;
    SELECT m.nome INTO v_maquina_nome FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: máquina inválida para este cliente.';
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data do abastecimento (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY');
    END IF;
    IF jsonb_typeof(payload->'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(payload->'itens') = 0 THEN
        RAISE EXCEPTION 'ITENS_OBRIGATORIOS: informe o combustível e a quantidade abastecida.';
    END IF;

    -- cabeçalho primeiro (a baixa do estoque referencia o abastecimento)
    INSERT INTO abastecimentos (id, tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor,
                                tipo_combustivel, responsavel, is_interno, fornecedor_id, numero_recibo,
                                origem_abastecimento, tanque_cheio)
    VALUES (v_id, v_tenant, v_fazenda, v_maquina, v_data, 0.0001, 0, NULLIF(payload->>'valor_medidor', '')::numeric,
            NULL, NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), v_interno,
            NULLIF(payload->>'fornecedor_id', '')::uuid, NULLIF(btrim(COALESCE(payload->>'numero_recibo', '')), ''),
            CASE WHEN v_interno THEN 'interno' ELSE 'externo' END,
            COALESCE((payload->>'tanque_cheio')::boolean, FALSE));

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
        v_qtd := (v_item->>'quantidade')::numeric;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: a quantidade de cada item deve ser maior que zero.';
        END IF;
        SELECT p.id, p.nome, p.unidade INTO v_produto
          FROM produtos p
         WHERE p.id = (v_item->>'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: combustível inválido para este cliente.';
        END IF;
        v_fator := public.fn_fator_unidade(v_produto.unidade, 'L');
        IF v_fator IS NULL THEN
            RAISE EXCEPTION 'UNIDADE_COMBUSTIVEL: o item "%" está em "%" e não pode ser convertido para litros.', v_produto.nome, v_produto.unidade;
        END IF;
        v_litros := v_litros + v_qtd * v_fator;
        v_combustivel := COALESCE(v_combustivel, v_produto.nome);

        IF v_interno THEN
            v_deposito := NULLIF(v_item->>'deposito_id', '')::uuid;
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o tanque de onde sai o combustível.';
            END IF;
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_tenant, v_fazenda, v_produto.id, v_deposito, 'SAIDA', v_qtd, v_data,
                'Abastecimento: ' || v_maquina_nome,
                COALESCE(NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), 'Sistema'),
                'abastecimento_id:' || v_id::text
            ) RETURNING id, custo_unitario INTO v_mov_id, v_custo;
            v_valor := v_valor + v_qtd * COALESCE(v_custo, 0);
        ELSE
            v_valor := v_valor + v_qtd * COALESCE((v_item->>'custo_unitario')::numeric, 0);
        END IF;
    END LOOP;

    UPDATE abastecimentos
       SET litros = round(v_litros, 3), valor_total = round(v_valor, 2),
           tipo_combustivel = v_combustivel
     WHERE id = v_id;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'litros', round(v_litros, 3), 'valor_total', round(v_valor, 2));
END;
$function$;

-- public.registrar_nota_saida(jsonb,jsonb,jsonb)
CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR (v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar notas de saída.' USING ERRCODE = '42501';
    END IF;
    -- Sem a RLS, tudo que vem no payload precisa ser do tenant da sessão.
    IF v_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = v_fazenda AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.parceiros c WHERE c.id = (p_nota->>'cliente_id')::uuid AND c.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Cliente inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
                WHERE (nullif(i->>'produto_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = (i->>'produto_id')::uuid AND pr.tenant_id = v_tenant))
                   OR (nullif(i->>'deposito_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.depositos dp WHERE dp.id = (i->>'deposito_id')::uuid AND dp.tenant_id = v_tenant))) THEN
        RAISE EXCEPTION 'Produto ou depósito inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;

    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > CURRENT_DATE), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    IF v_total_titulos > 0 AND v_romaneio IS NULL THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, CURRENT_DATE),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio;

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_pedido IS NULL THEN
            BEGIN
                SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, CURRENT_DATE), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido na unidade em que o acerto foi fechado (@ de carcaça, kg vivo ou cabeça),
                -- com o rendimento no texto: o pedido conta a venda como ela aconteceu.
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                SELECT v_tenant, v_pedido,
                       'Animais - romaneio ' || v_rom.codigo || ': ' || COALESCE(v_rom.animais_qtd, 0) || ' cab.'
                       || CASE WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0
                               THEN ', ' || round(v_rom.peso_carcaca_kg) || ' kg de carcaça'
                                    || COALESCE(', rendimento ' || round(v_rom.rendimento_real_pct, 1) || '%', '')
                               WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0
                               THEN ', ' || round(v_rom.peso_vivo_acerto_kg) || ' kg vivos'
                               ELSE '' END,
                       x.q, x.u, x.pr, 0, (p_nota->>'valor_total')::numeric
                  FROM LATERAL (
                       SELECT CASE
                                WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0
                                    THEN round(v_rom.peso_carcaca_kg / 15, 3)
                                WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0
                                    THEN v_rom.peso_vivo_acerto_kg
                                ELSE GREATEST(COALESCE(v_rom.animais_qtd, 1), 1)::numeric END AS q,
                              CASE
                                WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0 THEN '@'
                                WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                                ELSE 'cab' END AS u,
                              CASE
                                WHEN v_rom.acerto_base IN ('CARCACA', 'PESO_VIVO') AND COALESCE(v_rom.preco_acerto, 0) > 0
                                     AND ((v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0)
                                          OR (v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0))
                                    THEN v_rom.preco_acerto
                                ELSE round((p_nota->>'valor_total')::numeric / GREATEST(COALESCE(v_rom.animais_qtd, 1), 1), 2) END AS pr
                  ) x;
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, CURRENT_DATE), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto')
          FROM jsonb_array_elements(p_titulos) t;
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok);
END
$function$;

-- public.rpc_excluir_nota_entrada(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_prods uuid[];
  v_contas uuid[];
  v_pref text;
  v_mesmo_forn int;
  v_mesmo_num int;
  v_p uuid;
  v_c numeric;
  v_res jsonb;
  v_estornos int := 0;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
  end if;

  select array_agg(distinct produto_id) into v_prods
    from notas_entrada_itens where nota_id = p_nota_id and produto_id is not null;

  -- Parcelas: pelo vínculo; notas antigas (sem vínculo) pelo texto da descrição, só quando o
  -- número não se repete para o mesmo fornecedor.
  v_pref := 'NF ' || v_nota.numero_nota || ' - Parcela';
  select count(*) into v_mesmo_forn from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.fornecedor_id is not distinct from v_nota.fornecedor_id
     and n2.numero_nota = v_nota.numero_nota;
  select array_agg(c.id) into v_contas from contas_pagar c
   where c.tenant_id = p_tenant_id
     and (
       c.nota_entrada_id = p_nota_id
       or (c.nota_entrada_id is null
           and c.fornecedor_id is not distinct from v_nota.fornecedor_id
           and left(c.descricao, length(v_pref)) = v_pref
           and v_mesmo_forn = 1)
     );

  if exists (
    select 1 from contas_pagar c where c.id = any(v_contas) and upper(coalesce(c.status, '')) = 'PAGO'
  ) then
    raise exception 'Não é possível excluir a nota: existem parcelas já pagas. Cancele o pagamento no financeiro primeiro.';
  end if;

  if exists (
    select 1 from adiantamentos_compensacoes c
     where c.tenant_id = p_tenant_id and c.titulo_tipo = 'PAGAR'
       and c.titulo_id = any(v_contas) and not c.estornada
  ) then
    raise exception 'NOTA_COM_COMPENSACAO: há adiantamento compensado nas parcelas desta nota. Estorne a compensação em Financeiro > Adiantamentos antes de excluir.'
      using errcode = '22023';
  end if;

  -- o estoque sai porque a nota está sendo excluída (INT-19)
  perform set_config('tauze.estorno_pelo_documento', '1', true);
  -- Estoque: contra-lançamento. Se já foi consumido, o servidor recusa e nada é excluído.
  v_res := estornar_movimentacoes_por_origem(
    p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota || ' #' || left(p_nota_id::text, 8), 'ENTRADA');
  v_estornos := coalesce((v_res->>'movimentacoes_estornadas')::int, 0);

  -- Formato antigo (sem o id na origem) só quando o número é único no tenant.
  select count(*) into v_mesmo_num from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.numero_nota = v_nota.numero_nota;
  if v_mesmo_num <= 1 then
    v_res := estornar_movimentacoes_por_origem(
      p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota, 'ENTRADA');
    v_estornos := v_estornos + coalesce((v_res->>'movimentacoes_estornadas')::int, 0);
  end if;

  perform set_config('tauze.estorno_pelo_documento', '', true);

  delete from contas_pagar where id = any(v_contas) and tenant_id = p_tenant_id;
  delete from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;

  -- O pedido volta a "liberado" (sem notas) ou "recebido parcial", conforme o que restou.
  if v_nota.pedido_id is not null then
    perform public.fn_pedido_recalcula_status(p_tenant_id, v_nota.pedido_id);
  end if;

  -- "Custo da última compra" volta para a compra anterior (ou para o custo médio).
  foreach v_p in array coalesce(v_prods, '{}'::uuid[]) loop
    select i.custo_unitario_estoque into v_c
      from notas_entrada_itens i join notas_entrada n on n.id = i.nota_id
     where i.tenant_id = p_tenant_id and i.produto_id = v_p
     order by n.data_entrada desc nulls last, n.created_at desc
     limit 1;
    if v_c is null then
      select nullif(custo_medio, 0) into v_c from produtos where id = v_p and tenant_id = p_tenant_id;
    end if;
    if v_c is not null then
      update produtos set custo_ultima_compra = v_c, custo_padrao = v_c
       where id = v_p and tenant_id = p_tenant_id;
    end if;
  end loop;

  return jsonb_build_object(
    'success', true,
    'movimentacoes_estornadas', v_estornos,
    'parcelas_removidas', coalesce(array_length(v_contas, 1), 0)
  );
end;
$function$;

-- public.rpc_excluir_parceiro(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_excluir_parceiro(p_tenant_id uuid, p_parceiro_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_nome text;
  v_ped int;
  v_nf int;
  v_cp int;
  v_cr int;
  v_lotes int;
  v_cot int;
  v_partes text[] := '{}';
  v_apagados int;
begin
  if not (auth_helpers.suporte_sessao_vigente(p_tenant_id) or p_tenant_id = auth_helpers.get_auth_tenant()) then
    raise exception 'Acesso negado: cadastro de outra empresa.';
  end if;

  select nome into v_nome from parceiros where id = p_parceiro_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'Cadastro não encontrado.';
  end if;

  select count(*) into v_ped from pedidos_compra where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_nf from notas_entrada where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_cp from contas_pagar where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_cr from contas_receber where tenant_id = p_tenant_id and cliente_id = p_parceiro_id;
  select count(*) into v_lotes from lotes_compra where tenant_id = p_tenant_id and fornecedor_id = p_parceiro_id;
  select count(*) into v_cot from mapas_cotacao
   where tenant_id = p_tenant_id
     and dados_fornecedores @> jsonb_build_array(jsonb_build_object('supplier_id', p_parceiro_id::text));

  if v_ped > 0 then v_partes := v_partes || (v_ped || ' pedido(s) de compra'); end if;
  if v_nf > 0 then v_partes := v_partes || (v_nf || ' nota(s) fiscal(is) de entrada'); end if;
  if v_cp > 0 then v_partes := v_partes || (v_cp || ' título(s) a pagar'); end if;
  if v_cr > 0 then v_partes := v_partes || (v_cr || ' título(s) a receber'); end if;
  if v_lotes > 0 then v_partes := v_partes || (v_lotes || ' compra(s) de animais'); end if;
  if v_cot > 0 then v_partes := v_partes || (v_cot || ' cotação(ões)'); end if;

  if array_length(v_partes, 1) > 0 then
    raise exception 'PARCEIRO_COM_HISTORICO: "%" tem histórico (%). Para parar de usar este cadastro, inative-o em vez de excluir.',
      v_nome, array_to_string(v_partes, ', ');
  end if;

  begin
    delete from parceiros where id = p_parceiro_id and tenant_id = p_tenant_id;
    get diagnostics v_apagados = row_count;
  exception when foreign_key_violation then
    raise exception 'PARCEIRO_COM_HISTORICO: "%" está em uso em outros registros. Inative o cadastro em vez de excluir.', v_nome;
  end;

  if v_apagados = 0 then
    raise exception 'Acesso negado: seu perfil não pode excluir este cadastro.';
  end if;

  return jsonb_build_object('success', true, 'nome', v_nome);
end;
$function$;

-- public.rpc_registrar_nota_entrada(uuid,jsonb,jsonb,jsonb)
CREATE OR REPLACE FUNCTION public.rpc_registrar_nota_entrada(p_tenant_id uuid, p_nota jsonb, p_itens jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_nota_id uuid := nullif(p_nota->>'id', '')::uuid;
  v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
  v_numero text := btrim(coalesce(p_nota->>'numero_nota', ''));
  v_serie text := coalesce(p_nota->>'serie', '');
  v_modelo text := coalesce(nullif(p_nota->>'modelo_fiscal', ''), '55');
  v_forn uuid := nullif(p_nota->>'fornecedor_id', '')::uuid;
  v_emissao date := nullif(p_nota->>'data_emissao', '')::date;
  v_entrada date;
  v_total numeric := coalesce(nullif(p_nota->>'valor_total', '')::numeric, 0);
  v_frete numeric := greatest(coalesce(nullif(p_nota->>'frete', '')::numeric, 0), 0);
  v_outras numeric := greatest(coalesce(nullif(p_nota->>'outras_despesas', '')::numeric, 0), 0);
  v_desc_nota numeric := greatest(coalesce(nullif(p_nota->>'desconto', '')::numeric, 0), 0);
  v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
  v_item jsonb;
  v_conta jsonb;
  v_prod record;
  v_q numeric;
  v_fator numeric;
  v_preco numeric;
  v_desp numeric;
  v_desc numeric;
  v_vt numeric;
  v_qe numeric;
  v_base numeric := 0;
  v_extras numeric;
  v_rateio numeric;
  v_custo numeric;
  v_lote text;
  v_validade date;
  v_dep uuid;
  v_n int := 0;
  v_origem text;
  v_pedido uuid := nullif(p_nota->>'pedido_id', '')::uuid;
  v_ped record;
  v_status_pedido text;
  v_aliq numeric := greatest(coalesce(nullif(p_nota->>'funrural_aliquota', '')::numeric, 0), 0);
  v_funrural numeric := 0;
  v_f_inss numeric := 0;
  v_f_rat numeric := 0;
  v_f_senar numeric := 0;
  v_soma_contas numeric := 0;
  v_pf record;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;

  if v_nota_id is null then
    v_nota_id := gen_random_uuid();
  end if;
  v_entrada := coalesce(nullif(p_nota->>'data_entrada', '')::date, v_emissao, v_hoje);

  if v_numero = '' then
    raise exception 'Informe o número da nota fiscal.';
  end if;
  if v_forn is null then
    raise exception 'Selecione o fornecedor emissor da nota.';
  end if;
  if v_emissao is null then
    raise exception 'Informe a data de emissão.';
  end if;
  if v_emissao > v_hoje then
    raise exception 'A data de emissão não pode ser futura.';
  end if;
  if not exists (select 1 from parceiros where id = v_forn and tenant_id = p_tenant_id) then
    raise exception 'Fornecedor não encontrado nesta empresa.';
  end if;
  if v_pedido is not null then
    select status, fornecedor_id into v_ped
      from pedidos_compra where id = v_pedido and tenant_id = p_tenant_id for update;
    if not found then
      raise exception 'Pedido de compra não encontrado nesta empresa.';
    end if;
    if v_ped.status not in ('ordered', 'partial') then
      raise exception 'PEDIDO_INVALIDO: o pedido está "%" — só pedido liberado, com recebimento em aberto, pode ser vinculado à nota.', v_ped.status;
    end if;
    if v_ped.fornecedor_id is distinct from v_forn then
      raise exception 'O fornecedor da nota é diferente do fornecedor do pedido.';
    end if;
  end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'Adicione pelo menos um item à nota.';
  end if;

  if exists (
    select 1 from notas_entrada
     where tenant_id = p_tenant_id and fornecedor_id = v_forn
       and numero_nota = v_numero and coalesce(serie, '') = v_serie
       and coalesce(modelo_fiscal, '') = v_modelo
  ) then
    raise exception 'NOTA_DUPLICADA: já existe a nota % (série %, modelo %) deste fornecedor.',
      v_numero, coalesce(nullif(v_serie, ''), 's/n'), v_modelo;
  end if;

  -- Passo 1: valida os itens e soma a base do rateio.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := coalesce(nullif(v_item->>'quantidade', '')::numeric, 0);
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    if nullif(v_item->>'produto_id', '') is null then
      raise exception 'Há item sem produto. Escolha o produto ou remova a linha.';
    end if;
    if v_q <= 0 then
      raise exception 'Quantidade deve ser maior que zero em todos os itens.';
    end if;
    if v_preco < 0 then
      raise exception 'Preço unitário não pode ser negativo.';
    end if;
    if v_fator <= 0 then
      raise exception 'Fator de embalagem inválido (deve ser maior que zero).';
    end if;
    v_base := v_base + greatest(
      v_q * v_preco
        + coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0)
        - coalesce(nullif(v_item->>'desconto', '')::numeric, 0), 0);
  end loop;
  -- frete e outras despesas somam ao custo; o desconto da nota o reduz (tudo rateado por item)
  v_extras := v_frete + v_outras - v_desc_nota;

  -- Funrural/SENAR: o comprador (pessoa jurídica) retém do produtor rural PESSOA FÍSICA e recolhe
  -- à Receita. A retenção sai do valor pago ao fornecedor; o custo do estoque segue o valor bruto.
  if v_aliq > 0 then
    if v_aliq > 5 then
      raise exception 'FUNRURAL_ALIQUOTA: a alíquota de Funrural/SENAR deve estar entre 0 e 5%%.';
    end if;
    select produtor_rural, tipo_pessoa into v_pf
      from parceiros where id = v_forn and tenant_id = p_tenant_id;
    if not coalesce(v_pf.produtor_rural, false) or coalesce(v_pf.tipo_pessoa, '') <> 'PF' then
      raise exception 'FUNRURAL_FORNECEDOR: a retenção de Funrural só vale para fornecedor marcado como produtor rural pessoa física.';
    end if;
    v_funrural := round(v_total * v_aliq / 100, 2);
    if jsonb_typeof(p_contas) = 'array' then
      select coalesce(sum((c->>'valor_total')::numeric), 0) into v_soma_contas from jsonb_array_elements(p_contas) c;
    end if;
    if v_soma_contas > v_total - v_funrural + 0.01 then
      raise exception 'FUNRURAL_PARCELAS: as parcelas do fornecedor (R$ %) passam do valor da nota menos o Funrural retido (R$ %).',
        v_soma_contas, v_total - v_funrural;
    end if;
  end if;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas, desconto, pedido_id, centro_custo,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido,
    funrural_aliquota, funrural_retido, impostos_xml
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, nullif(p_nota->>'chave_xml', ''), nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras, v_desc_nota, v_pedido, nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''),
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural,
    case when v_funrural > 0 then v_aliq else 0 end, v_funrural,
    -- Impostos destacados no XML (só valores numéricos conhecidos; ausente em nota lançada à mão).
    case when jsonb_typeof(p_nota->'impostos_xml') = 'object' then jsonb_strip_nulls(jsonb_build_object(
      'vICMS', nullif(p_nota->'impostos_xml'->>'vICMS', '')::numeric,
      'vST', nullif(p_nota->'impostos_xml'->>'vST', '')::numeric,
      'vIPI', nullif(p_nota->'impostos_xml'->>'vIPI', '')::numeric,
      'vPIS', nullif(p_nota->'impostos_xml'->>'vPIS', '')::numeric,
      'vCOFINS', nullif(p_nota->'impostos_xml'->>'vCOFINS', '')::numeric,
      'vCBS', nullif(p_nota->'impostos_xml'->>'vCBS', '')::numeric,
      'vIBS', nullif(p_nota->'impostos_xml'->>'vIBS', '')::numeric
    )) end
  );

  v_origem := 'Nota Fiscal ' || v_numero || ' #' || left(v_nota_id::text, 8);

  -- Passo 2: itens, estoque e custo.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := (v_item->>'quantidade')::numeric;
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    v_desp := coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0);
    v_desc := coalesce(nullif(v_item->>'desconto', '')::numeric, 0);
    v_vt := greatest(v_q * v_preco + v_desp - v_desc, 0);
    v_qe := v_q * v_fator;
    v_dep := nullif(v_item->>'deposito_id', '')::uuid;
    v_lote := nullif(btrim(coalesce(v_item->>'lote', '')), '');
    v_validade := nullif(v_item->>'data_validade', '')::date;

    select p.id, p.nome, coalesce(p.is_storable, true) as is_storable,
           coalesce(p.controla_lote, false) as controla_lote
      into v_prod
      from produtos p
     where p.id = (v_item->>'produto_id')::uuid and p.tenant_id = p_tenant_id and p.deleted_at is null;
    if not found then
      raise exception 'Produto do item não encontrado nesta empresa.';
    end if;

    if v_prod.is_storable then
      if v_dep is null then
        raise exception 'DEPOSITO_OBRIGATORIO: informe o depósito de destino de "%".', v_prod.nome;
      end if;
      if v_prod.controla_lote and v_lote is null then
        raise exception 'LOTE_OBRIGATORIO: informe o lote de "%" (produto com controle de lote).', v_prod.nome;
      end if;
      if v_validade is not null and v_validade < v_entrada then
        raise exception 'Validade de "%" é anterior à data de entrada: produto vencido não entra no estoque.', v_prod.nome;
      end if;
    end if;

    -- Frete e outras despesas da nota entram no custo na proporção do valor de cada item.
    v_rateio := case when v_base > 0 then v_extras * v_vt / v_base else 0 end;
    v_custo := round((v_vt + v_rateio) / v_qe, 6);

    insert into notas_entrada_itens (
      tenant_id, nota_id, produto_id, descricao, quantidade, unidade, embalagem_fator,
      quantidade_estoque, preco_unitario, despesa_adicional, desconto, valor_total,
      custo_unitario_estoque, deposito_id, lote, data_validade, is_storable, impostos_xml
    ) values (
      p_tenant_id, v_nota_id, v_prod.id, coalesce(v_item->>'descricao', v_prod.nome), v_q,
      nullif(v_item->>'unidade', ''), v_fator, v_qe, v_preco, v_desp, v_desc, v_vt, v_custo,
      v_dep, v_lote, v_validade, v_prod.is_storable,
      case when jsonb_typeof(v_item->'impostos_xml') = 'object' then v_item->'impostos_xml' end
    );

    if v_prod.is_storable then
      insert into movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
        responsavel, deposito_id, custo_unitario, origem, lote, data_validade
      ) values (
        p_tenant_id, v_fazenda, v_prod.id, 'ENTRADA', v_qe, v_entrada, v_origem,
        'Sistema', v_dep, v_custo, 'COMPRA', v_lote, v_validade
      );
    end if;

    if v_preco > 0 then
      update produtos
         set custo_ultima_compra = v_custo, custo_padrao = v_custo
       where id = v_prod.id and tenant_id = p_tenant_id;
    end if;
    v_n := v_n + 1;
  end loop;

  -- Passo 3: contas a pagar ligadas à nota.
  if jsonb_typeof(p_contas) = 'array' then
    for v_conta in select * from jsonb_array_elements(p_contas) loop
      if coalesce(nullif(v_conta->>'valor_total', '')::numeric, 0) <= 0 then
        raise exception 'Parcela com valor inválido: deve ser maior que zero.';
      end if;
      if nullif(v_conta->>'data_vencimento', '') is null then
        raise exception 'Parcela sem data de vencimento.';
      end if;
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        nullif(v_conta->>'metodo_pagamento', ''),
        nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), null
      );
    end loop;
  end if;

  -- Títulos da retenção (obrigação do comprador com a Receita; vence dia 20 do mês seguinte).
  -- O valor retido é repartido na proporção legal 1,2 (INSS) : 0,1 (RAT) : 0,2 (SENAR); o último
  -- título absorve o arredondamento, então a soma é sempre exatamente v_funrural.
  if v_funrural > 0 then
    v_f_inss := round(v_funrural * 12 / 15, 2);
    v_f_rat := round(v_funrural * 1 / 15, 2);
    v_f_senar := v_funrural - v_f_inss - v_f_rat;
    for v_conta in
      select to_jsonb(t) from (values
        ('FUNRURAL_INSS', 'Funrural INSS', v_f_inss),
        ('FUNRURAL_RAT', 'Funrural RAT', v_f_rat),
        ('FUNRURAL_SENAR', 'SENAR', v_f_senar)
      ) as t(tipo, rotulo, valor)
      where t.valor > 0
    loop
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, null,
        (v_conta->>'rotulo') || ' retido - NF ' || v_numero || ' (recolher à Receita)',
        (v_conta->>'valor')::numeric,
        (date_trunc('month', v_entrada) + interval '1 month' + interval '19 days')::date,
        'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_conta->>'tipo'
      );
    end loop;
  end if;

  -- Nota lançada contra o pedido: recebido (tudo chegou) ou recebido parcial (falta quantidade).
  if v_pedido is not null then
    v_status_pedido := public.fn_pedido_recalcula_status(p_tenant_id, v_pedido);
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'pedido_status', v_status_pedido,
    'funrural_retido', v_funrural,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2)
  );
end;
$function$;

-- public.rpc_soft_delete_pesagem(uuid,uuid)
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_pesagem(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    -- fn_pode_modulo já libera ADMIN/SAAS_ADMIN; chamadas internas (sem auth.uid) seguem.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pesagem', 'delete') THEN
        RAISE EXCEPTION 'Sem permissão para excluir pesagens.';
    END IF;

    UPDATE public.pesagens
       SET deleted_at = NOW()
     WHERE id = p_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
END;
$function$;

-- public.salvar_contagem_parcial(uuid,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.salvar_contagem_parcial(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_deposito uuid;
    v_status text;
    v_item jsonb;
    v_produto uuid;
    v_lote text;
    v_encontrada numeric;
    v_sistema numeric;
    v_n integer := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para contar inventários.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT deposito_id, status INTO v_deposito, v_status
      FROM public.auditorias_estoque WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Inventário não encontrado.';
    END IF;
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Este inventário já foi concluído.';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' THEN
        RAISE EXCEPTION 'Contagem inválida.';
    END IF;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id AND tenant_id = p_tenant_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_produto := (v_item->>'produto_id')::uuid;
        v_lote := COALESCE(NULLIF(btrim(COALESCE(v_item->>'lote', '')), ''), 'GERAL');
        v_encontrada := COALESCE((v_item->>'quantidade_encontrada')::numeric, 0);
        IF v_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;
        v_sistema := public.fn_saldo_do_lote(p_tenant_id, v_produto, v_deposito, v_lote);
        INSERT INTO public.auditoria_itens (auditoria_id, tenant_id, produto_id, lote, data_validade,
                                            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia)
        VALUES (p_auditoria_id, p_tenant_id, v_produto, v_lote, NULLIF(v_item->>'data_validade', '')::date,
                v_sistema, v_encontrada, v_encontrada - v_sistema, 0);
        v_n := v_n + 1;
    END LOOP;
    RETURN v_n;
END;
$function$;

-- public.salvar_manutencao_frota(jsonb)
CREATE OR REPLACE FUNCTION public.salvar_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_item jsonb;
    v_manter uuid[] := ARRAY[]::uuid[];
    v_qtd numeric;
    v_com_itens boolean;
BEGIN
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Cliente (tenant) não informado.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.manutencao_frota (
            tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, responsavel, status,
            valor_medidor, custo_pecas_externas, custo_mao_obra
        ) VALUES (
            v_tenant, NULLIF(payload->>'fazenda_id', '')::uuid, NULLIF(payload->>'maquina_id', '')::uuid,
            payload->>'tipo', NULLIF(btrim(COALESCE(payload->>'descricao', '')), ''),
            COALESCE(NULLIF(payload->>'data_inicio', '')::date, (timezone('America/Sao_Paulo', now()))::date),
            NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), COALESCE(payload->>'status', 'open'),
            NULLIF(payload->>'valor_medidor', '')::numeric,
            COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0),
            COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0)
        ) RETURNING id INTO v_id;
    ELSIF NOT EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.id = v_id AND o.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;

    v_com_itens := payload ? 'itens' AND jsonb_typeof(payload->'itens') = 'array';

    -- 1º devolve as peças retiradas da lista
    IF v_com_itens THEN
        SELECT COALESCE(array_agg((e->>'id')::uuid), ARRAY[]::uuid[]) INTO v_manter
          FROM jsonb_array_elements(payload->'itens') e
         WHERE NULLIF(e->>'id', '') IS NOT NULL;

        DELETE FROM public.manutencao_frota_itens i
         WHERE i.manutencao_id = v_id AND i.tenant_id = v_tenant AND NOT (i.id = ANY (v_manter));
    END IF;

    -- 2º atualiza a OS (cancelar devolve o que ainda estiver lançado; reabrir libera novas peças)
    IF NULLIF(payload->>'id', '') IS NOT NULL THEN
        UPDATE public.manutencao_frota o
           SET maquina_id = COALESCE(NULLIF(payload->>'maquina_id', '')::uuid, o.maquina_id),
               tipo = COALESCE(payload->>'tipo', o.tipo),
               descricao = CASE WHEN payload ? 'descricao' THEN NULLIF(btrim(COALESCE(payload->>'descricao', '')), '') ELSE o.descricao END,
               data_inicio = COALESCE(NULLIF(payload->>'data_inicio', '')::date, o.data_inicio),
               responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END,
               status = COALESCE(payload->>'status', o.status),
               valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
               custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
               custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END
         WHERE o.id = v_id AND o.tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para alterá-la.' USING ERRCODE = '42501';
        END IF;
    END IF;

    -- 3º baixa as peças novas (OS cancelada não recebe peça)
    IF v_com_itens
       AND (SELECT o.status FROM public.manutencao_frota o WHERE o.id = v_id) IS DISTINCT FROM 'cancelled' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
            CONTINUE WHEN NULLIF(v_item->>'id', '') IS NOT NULL;
            CONTINUE WHEN NULLIF(v_item->>'produto_id', '') IS NULL;
            v_qtd := NULLIF(v_item->>'quantidade', '')::numeric;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Informe a quantidade de cada peça (maior que zero).' USING ERRCODE = '22023';
            END IF;
            IF NULLIF(v_item->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde cada peça sai.' USING ERRCODE = '22023';
            END IF;
            INSERT INTO public.manutencao_frota_itens (tenant_id, manutencao_id, produto_id, deposito_id, quantidade)
            VALUES (v_tenant, v_id, (v_item->>'produto_id')::uuid, (v_item->>'deposito_id')::uuid, v_qtd);
        END LOOP;
    END IF;

    RETURN (SELECT jsonb_build_object('success', true, 'id', o.id, 'custo', o.custo,
                                      'custo_pecas_estoque', o.custo_pecas_estoque)
              FROM public.manutencao_frota o WHERE o.id = v_id);
END;
$function$;

-- public.suspend_user_account(uuid,text)
CREATE OR REPLACE FUNCTION public.suspend_user_account(p_user_id uuid, p_action text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'auth'
AS $function$
BEGIN
  -- Verificar se quem chama é SAAS_ADMIN (segurança)
  IF NOT auth_helpers.is_saas_admin() THEN
    RAISE EXCEPTION 'Acesso negado. Apenas administradores podem suspender contas.';
  END IF;
  -- PCT-03c: so conta de quem pertence ao proprio cliente ou a um cliente com sessao de suporte vigente.
  IF NOT EXISTS (
       SELECT 1 FROM public.tenant_membros m WHERE m.user_id = p_user_id AND auth_helpers.pode_acessar_tenant(m.tenant_id)
       UNION ALL
       SELECT 1 FROM public.profiles pf WHERE pf.id = p_user_id AND auth_helpers.pode_acessar_tenant(pf.tenant_id)) THEN
    RAISE EXCEPTION 'Acesso negado: abra o acesso de suporte ao cliente desta pessoa antes de suspender a conta.' USING ERRCODE = '42501';
  END IF;

  IF p_action = 'suspend' OR p_action = 'block' THEN
    UPDATE auth.users
    SET banned_until = '2099-12-31 23:59:59Z'
    WHERE id = p_user_id;
  ELSIF p_action = 'reactivate' THEN
    UPDATE auth.users
    SET banned_until = NULL
    WHERE id = p_user_id;
  END IF;

  RETURN true;
END;
$function$;

-- public.transfer_inventory_transaction(uuid,uuid,uuid,uuid,uuid,numeric,numeric,timestamp with time zone,text)
CREATE OR REPLACE FUNCTION public.transfer_inventory_transaction(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_custo_unitario numeric, p_data_movimentacao timestamp with time zone, p_responsavel text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_out_id uuid;
    v_in_id uuid;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('logistica', 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF; 
    -- 1. Registra a Saída (Débito)
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id,
        tipo, quantidade, custo_unitario, custo_total,
        origem_destino, responsavel, data_movimentacao
    ) VALUES (
        p_tenant_id, p_fazenda_id, p_produto_id, p_deposito_origem,
        'SAIDA', p_quantidade, p_custo_unitario, p_quantidade * p_custo_unitario,
        'Transferência para depósito destino', p_responsavel, COALESCE(p_data_movimentacao, now())
    ) RETURNING id INTO v_out_id;

    -- 2. Registra a Entrada (Crédito)
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id,
        tipo, quantidade, custo_unitario, custo_total,
        origem_destino, responsavel, data_movimentacao
    ) VALUES (
        p_tenant_id, p_fazenda_id, p_produto_id, p_deposito_destino,
        'ENTRADA', p_quantidade, p_custo_unitario, p_quantidade * p_custo_unitario,
        'Transferência de depósito origem', p_responsavel, COALESCE(p_data_movimentacao, now())
    ) RETURNING id INTO v_in_id;

    -- Return success payload
    RETURN json_build_object(
        'success', true,
        'out_movement_id', v_out_id,
        'in_movement_id', v_in_id
    );
END;
$function$;

-- public.upsert_certificado_digital(uuid,uuid,text,text,text,text,timestamp with time zone,uuid)
CREATE OR REPLACE FUNCTION public.upsert_certificado_digital(p_tenant_id uuid, p_company_id uuid, p_titular text, p_cnpj_cpf text, p_senha text, p_pfx_base64 text, p_data_vencimento timestamp with time zone, p_existing_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_result_id uuid;
BEGIN
  IF NOT (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write'))
  ) THEN
    RAISE EXCEPTION 'Acesso negado: sem permissão para gravar certificados deste tenant';
  END IF;

  IF p_existing_id IS NOT NULL THEN
    UPDATE public.certificados_digitais SET
      company_id      = p_company_id,
      titular         = p_titular,
      cnpj_cpf        = p_cnpj_cpf,
      senha           = COALESCE(p_senha, ''),
      pfx_base64      = COALESCE(NULLIF(p_pfx_base64, ''), pfx_base64),
      data_vencimento = p_data_vencimento,
      updated_at      = now()
    WHERE id = p_existing_id AND tenant_id = p_tenant_id
    RETURNING id INTO v_result_id;
  ELSE
    IF COALESCE(p_senha, '') = '' OR COALESCE(p_pfx_base64, '') = '' THEN
      RAISE EXCEPTION 'Informe o arquivo do certificado e a senha';
    END IF;
    INSERT INTO public.certificados_digitais
      (tenant_id, company_id, titular, cnpj_cpf, senha, pfx_base64, data_vencimento)
    VALUES
      (p_tenant_id, p_company_id, p_titular, p_cnpj_cpf, p_senha, p_pfx_base64, p_data_vencimento)
    ON CONFLICT (tenant_id, company_id)
      DO UPDATE SET
        titular         = EXCLUDED.titular,
        cnpj_cpf        = EXCLUDED.cnpj_cpf,
        senha           = EXCLUDED.senha,
        pfx_base64      = EXCLUDED.pfx_base64,
        data_vencimento = EXCLUDED.data_vencimento,
        updated_at      = now()
    RETURNING id INTO v_result_id;
  END IF;

  IF v_result_id IS NULL THEN
    RAISE EXCEPTION 'Certificado não encontrado para atualizar';
  END IF;
  RETURN v_result_id;
END;
$function$;

-- view public.profiles_view (dono do banco: a RLS nao a alcanca)
CREATE OR REPLACE VIEW public.profiles_view AS
SELECT m.user_id AS id,
    p.full_name AS name,
    p.email,
    m.tenant_id,
    m.role AS base_role,
    m.perfil_id,
    pu.nome AS profile_name,
    m.created_at,
    m.cargo_id,
    m.fazendas_permitidas,
        CASE
            WHEN COALESCE(a.inativo, false) OR NOT m.ativo THEN 'inactive'::text
            ELSE 'active'::text
        END AS status,
    COALESCE(a.mfa_ativo, false) AS mfa_enabled,
    x.ultimo_acesso,
    COALESCE(x.convite_pendente, false) AS convite_pendente
   FROM tenant_membros m
     JOIN profiles p ON p.id = m.user_id
     LEFT JOIN perfis_usuario pu ON m.perfil_id = pu.id
     LEFT JOIN LATERAL fn_usuario_auth_info(m.user_id) a(inativo, mfa_ativo) ON true
     LEFT JOIN LATERAL fn_usuario_acesso_info(m.user_id) x(ultimo_acesso, convite_pendente) ON true
  WHERE m.tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.suporte_sessao_vigente(m.tenant_id);
