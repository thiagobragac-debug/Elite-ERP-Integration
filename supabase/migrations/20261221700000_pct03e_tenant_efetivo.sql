-- PCT-03e · "Tenant efetivo": funcoes sem parametro de tenant passam a agir no cliente da sessao de suporte
--
-- Seguimento do PCT-03c: ~45 funcoes de dado do cliente NAO recebem p_tenant_id; usam auth_helpers.get_auth_tenant() (tenant do
-- PERFIL do chamador). Com o acesso de suporte aberto em um cliente, o super admin via a tela do cliente, mas essas funcoes
-- (financeiro_*, periodo_contabil_*, rebanho_*, frota_frete_*, adiantamentos, admin_atualizar_membro, admin_set_user_ban,
-- salvar_protocolo_*, get_animal_timeline...) liam e gravavam no tenant do PROPRIO super admin (Elite Agro), nao no do cliente.
-- Nao era furo (so alcancava o proprio cliente), mas gravava dado no lugar errado e nao servia ao suporte.
--
-- Desenho: funcao NOVA auth_helpers.get_tenant_efetivo(); get_auth_tenant() NAO muda.
--   * super admin (is_saas_admin) com sessao de suporte vigente (saas_suporte_sessoes: admin_id = auth.uid(), encerrada_em nulo,
--     expira_em > now(); a mais recente) -> tenant da sessao;
--   * qualquer outro caso (sem sessao, sessao vencida/encerrada, usuario comum, auth.uid() nulo) -> get_auth_tenant(), igual hoje.
--   Sem sessao o super admin segue no proprio cliente: nada de "agir como suporte" em cliente alheio. Usuario comum nunca cai
--   na sessao: a consulta exige admin_id = auth.uid() e is_saas_admin().
-- Por que nao tornar get_auth_tenant() ciente da sessao: ela e o "tenant proprio" em 494 policies, na restritiva
--   suporte_restringe_super_admin (que ja libera "proprio OU sessao"), em pode_acessar_tenant e em ~60 funcoes do PCT-03c/03c2.
--   Mudar o que ela devolve tiraria o cliente proprio do super admin durante a sessao (a leitura do proprio perfil/membros
--   cairia na restritiva) e exigiria reaplicar a restricao em todas as tabelas. Nenhuma coluna tem DEFAULT get_auth_tenant().
-- Recursao: is_saas_admin() so le profiles; get_tenant_efetivo() chama get_auth_tenant() e is_saas_admin(), nenhum chama de volta.
-- Custo: STABLE; as chamadas das funcoes ficam em variavel/InitPlan, uma por execucao.
--
-- Troca mecanica "auth_helpers.get_auth_tenant()" -> "auth_helpers.get_tenant_efetivo()" em 46 funcoes, a partir da
-- definicao VIVA em 09/12/2026 (apos os PCT-04 e PCT-07), so essa troca muda.
-- NAO alteradas de proposito: get_auth_tenant (base), check_saas_admin_role (gatilho de profiles), block_ip_address e
-- check_ip_banned (seguranca de login do usuario, tenant proprio), politica_senha_do_meu_tenant (politica de senha de quem
-- esta logado, tenant proprio).
-- Cenario: supabase/tests/cenario_pct03e_tenant_efetivo.sql. Idempotente (CREATE OR REPLACE).

CREATE OR REPLACE FUNCTION auth_helpers.get_tenant_efetivo()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
  SELECT COALESCE(
    (SELECT s.tenant_id
       FROM public.saas_suporte_sessoes s
      WHERE s.admin_id = (SELECT auth.uid())
        AND s.encerrada_em IS NULL
        AND s.expira_em > now()
        AND (SELECT auth_helpers.is_saas_admin())
      ORDER BY s.inicio DESC
      LIMIT 1),
    (SELECT auth_helpers.get_auth_tenant())
  );
$$;

REVOKE ALL ON FUNCTION auth_helpers.get_tenant_efetivo() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION auth_helpers.get_tenant_efetivo() TO authenticated, service_role;

-- adiantamentos_saldo(uuid,text)
CREATE OR REPLACE FUNCTION public.adiantamentos_saldo(p_parceiro uuid, p_tipo text)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT COALESCE(SUM(valor - valor_utilizado), 0)
      FROM public.adiantamentos
     WHERE parceiro_id = p_parceiro AND tipo = upper(p_tipo) AND status = 'ABERTO'
       AND tenant_id = auth_helpers.get_tenant_efetivo()
$function$;

-- admin_atualizar_membro(uuid,uuid,uuid,uuid[],text)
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

  UPDATE public.tenant_membros
     SET role = v_novo, perfil_id = p_perfil_id, cargo_id = p_cargo_id, fazendas_permitidas = p_fazendas
   WHERE user_id = p_user_id AND tenant_id = v_tenant;
END;
$function$;

-- admin_set_user_ban(uuid,boolean)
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

-- apply_health_protocol(json)
CREATE OR REPLACE FUNCTION public.apply_health_protocol(p_payload json)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_fazenda_id UUID;
    item JSON;
BEGIN
    v_auth_tenant := auth_helpers.get_tenant_efetivo();
    
    -- Validação de segurança básica e extração da fazenda
    IF json_array_length(p_payload) > 0 THEN
        item := p_payload->0;
        IF (item->>'tenant_id')::UUID != v_auth_tenant THEN
            RAISE EXCEPTION 'Acesso Negado: Tentativa de injetar dados em outro tenant.';
        END IF;
        v_fazenda_id := (item->>'fazenda_id')::UUID;
        
        -- Encaminha a payload JSON inteira para a RPC de registro completo
        PERFORM register_health_event(p_payload, v_auth_tenant, v_fazenda_id);
    END IF;
END;
$function$;

-- cancelar_adiantamento(uuid,text)
CREATE OR REPLACE FUNCTION public.cancelar_adiantamento(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    a        public.adiantamentos%ROWTYPE;
    m        public.movimentos_bancarios%ROWTYPE;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status = 'CANCELADO' THEN RAISE EXCEPTION 'Adiantamento já cancelado.' USING ERRCODE = '22023'; END IF;
    IF a.valor_utilizado > 0 THEN
        RAISE EXCEPTION 'Este adiantamento já foi compensado (R$ %). Estorne as compensações antes de cancelar.', public.fmt_brl(a.valor_utilizado) USING ERRCODE = '22023';
    END IF;
    IF a.origem = 'BARTER' THEN
        RAISE EXCEPTION 'Adiantamento de barter nasce do recebimento da contrapartida e não pode ser cancelado aqui.' USING ERRCODE = '22023';
    END IF;

    IF a.movimento_id IS NOT NULL THEN
        SELECT * INTO m FROM public.movimentos_bancarios WHERE id = a.movimento_id;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de adiantamento — ' || v_motivo, 300), 'ESTORNO', 'ADIANTAMENTO', a.id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    UPDATE public.adiantamentos SET status = 'CANCELADO', cancelado_motivo = v_motivo WHERE id = a.id;
    RETURN jsonb_build_object('cancelado', true);
END $function$;

-- compensar_adiantamento(uuid,text,uuid,numeric,date)
CREATE OR REPLACE FUNCTION public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tt     text := upper(COALESCE(p_titulo_tipo, ''));
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    a        public.adiantamentos%ROWTYPE;
    t        record;
    v_resta  numeric;
    v_quita  boolean;
    v_parc   uuid;
BEGIN
    IF v_tt NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode compensar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor a compensar deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data da compensação não pode ser futura.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO a FROM public.adiantamentos WHERE id = p_adiantamento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status <> 'ABERTO' THEN RAISE EXCEPTION 'Este adiantamento não tem saldo (situação: %).', lower(a.status) USING ERRCODE = '22023'; END IF;
    IF (a.tipo = 'CLIENTE') <> (v_tt = 'RECEBER') THEN
        RAISE EXCEPTION 'Adiantamento de % só compensa título a %.', lower(a.tipo), CASE WHEN a.tipo = 'CLIENTE' THEN 'receber' ELSE 'pagar' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(a.valor - a.valor_utilizado, 2) THEN
        RAISE EXCEPTION 'O valor excede o saldo do adiantamento (saldo R$ %).', public.fmt_brl(a.valor - a.valor_utilizado) USING ERRCODE = '22023';
    END IF;

    IF v_tt = 'RECEBER' THEN
        SELECT id, descricao, valor_total, status, cliente_id AS parceiro INTO t FROM public.contas_receber WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT id, descricao, valor_total, status, fornecedor_id AS parceiro INTO t FROM public.contas_pagar WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título está % e não pode receber compensação.', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;
    IF t.parceiro IS DISTINCT FROM a.parceiro_id THEN
        RAISE EXCEPTION 'O título pertence a outro %.', CASE WHEN a.tipo = 'CLIENTE' THEN 'cliente' ELSE 'fornecedor' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(t.valor_total, 2) THEN
        RAISE EXCEPTION 'O valor excede o em aberto do título (R$ %).', public.fmt_brl(t.valor_total) USING ERRCODE = '22023';
    END IF;

    v_resta := round(t.valor_total - v_valor, 2);
    v_quita := v_resta = 0;

    INSERT INTO public.adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
    VALUES (v_tenant, a.id, v_tt, p_titulo, v_valor, v_quita, v_data) RETURNING id INTO v_parc;
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, valor_movimento, tipo, compensacao_id)
    VALUES (v_tenant, v_tt, p_titulo, v_data, v_valor, 0, 'COMPENSACAO', v_parc);
    PERFORM public.fn_titulo_recalcula_baixas(v_tt, p_titulo);
    UPDATE public.adiantamentos
       SET valor_utilizado = round(valor_utilizado + v_valor, 2),
           status = CASE WHEN round(valor_utilizado + v_valor, 2) >= valor THEN 'QUITADO' ELSE 'ABERTO' END
     WHERE id = a.id;
    RETURN jsonb_build_object('compensacao', v_parc, 'titulo_quitado', v_quita, 'resta_titulo', v_resta,
                              'saldo_adiantamento', round(a.valor - a.valor_utilizado - v_valor, 2));
END $function$;

-- definir_alcada_contrato(numeric)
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
    INSERT INTO public.vendas_config AS c (tenant_id, contrato_alcada_valor, updated_by, updated_at)
    VALUES (v_tenant, NULLIF(p_valor, 0), auth.uid(), now())
    ON CONFLICT (tenant_id) DO UPDATE
        SET contrato_alcada_valor = NULLIF(p_valor, 0), updated_by = auth.uid(), updated_at = now();
    RETURN jsonb_build_object('alcada', NULLIF(p_valor, 0));
END
$function$;

-- estornar_compensacao(uuid,text)
CREATE OR REPLACE FUNCTION public.estornar_compensacao(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    c        public.adiantamentos_compensacoes%ROWTYPE;
    a        public.adiantamentos%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar compensações.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO c FROM public.adiantamentos_compensacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Compensação não encontrada.' USING ERRCODE = '23503'; END IF;
    IF c.estornada THEN RAISE EXCEPTION 'Compensação já estornada.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = c.adiantamento_id FOR UPDATE;

    IF c.titulo_tipo = 'RECEBER' THEN
        PERFORM 1 FROM public.contas_receber WHERE id = c.titulo_id FOR UPDATE;
    ELSE
        PERFORM 1 FROM public.contas_pagar WHERE id = c.titulo_id FOR UPDATE;
    END IF;

    PERFORM set_config('app.adiant_estorno', '1', true);
    UPDATE public.adiantamentos_compensacoes SET estornada = true, estornada_motivo = v_motivo WHERE id = c.id;
    UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE compensacao_id = c.id;
    PERFORM public.fn_titulo_recalcula_baixas(c.titulo_tipo, c.titulo_id);
    PERFORM set_config('app.adiant_estorno', '', true);

    UPDATE public.adiantamentos SET valor_utilizado = round(valor_utilizado - c.valor, 2), status = 'ABERTO' WHERE id = a.id AND status <> 'CANCELADO';
    RETURN jsonb_build_object('estornada', true, 'valor', c.valor);
END $function$;

-- financeiro_aging(text,uuid)
CREATE OR REPLACE FUNCTION public.financeiro_aging(p_tipo text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(parceiro_id uuid, parceiro text, a_vencer numeric, d1_30 numeric, d31_60 numeric, d61_90 numeric, d90_mais numeric, total numeric, titulos bigint, mais_antigo date)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo   text := upper(COALESCE(p_tipo, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    RETURN QUERY
    WITH t AS (
        SELECT CASE WHEN v_tipo = 'PAGAR' THEN c.fornecedor_id ELSE NULL END AS pid, c.valor_total vt, c.data_vencimento dv
          FROM public.contas_pagar c
         WHERE v_tipo = 'PAGAR' AND c.tenant_id = v_tenant AND c.status = 'PENDENTE' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT c.cliente_id, c.valor_total, c.data_vencimento
          FROM public.contas_receber c
         WHERE v_tipo = 'RECEBER' AND c.tenant_id = v_tenant AND c.status = 'PENDENTE' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
    )
    SELECT t.pid, COALESCE(p.nome, 'Sem ' || CASE WHEN v_tipo = 'PAGAR' THEN 'fornecedor' ELSE 'cliente' END),
           COALESCE(sum(t.vt) FILTER (WHERE t.dv >= v_hoje), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 1 AND 30), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 31 AND 60), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 61 AND 90), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv > 90), 0),
           sum(t.vt), count(*), min(t.dv)
      FROM t LEFT JOIN public.parceiros p ON p.id = t.pid
     GROUP BY t.pid, p.nome
     ORDER BY COALESCE(sum(t.vt) FILTER (WHERE t.dv < v_hoje), 0) DESC, sum(t.vt) DESC;
END $function$;

-- financeiro_ajustar_saldo_conta(uuid,numeric,text)
CREATE OR REPLACE FUNCTION public.financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    c        record;
    v_dif    numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ajustar saldo de conta.' USING ERRCODE = '42501';
    END IF;
    IF p_novo_saldo IS NULL THEN
        RAISE EXCEPTION 'Informe o novo saldo.' USING ERRCODE = '22023';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do ajuste (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO c FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Conta bancária não encontrada.' USING ERRCODE = '23503';
    END IF;
    v_dif := round(p_novo_saldo, 2) - round(COALESCE(c.saldo_atual, 0), 2);
    IF v_dif = 0 THEN
        RETURN jsonb_build_object('ajustado', false, 'saldo_conta', c.saldo_atual);
    END IF;
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
    VALUES (v_tenant, p_conta_id, v_hoje, CASE WHEN v_dif > 0 THEN 'CREDITO' ELSE 'DEBITO' END, abs(v_dif),
            left('Ajuste de saldo: ' || btrim(p_motivo), 300), 'AJUSTE');
    UPDATE public.contas_bancarias SET saldo_atual = round(p_novo_saldo, 2) WHERE id = p_conta_id;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('ajustado', true, 'diferenca', v_dif, 'saldo_conta', round(p_novo_saldo, 2));
END $function$;

-- financeiro_baixar_parcial(text,uuid,uuid,date,numeric,numeric,numeric)
CREATE OR REPLACE FUNCTION public.financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date, p_valor_principal numeric, p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_princ  numeric := round(COALESCE(p_valor_principal, 0), 2);
    v_juros  numeric := round(COALESCE(p_juros, 0), 2);
    v_desc   numeric := round(COALESCE(p_desconto, 0), 2);
    v_mov_v  numeric;
    v_conta  record;
    t        record;
    v_mov    uuid;
    v_baixa  uuid;
    v_saldo  numeric;
    v_novo   record;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura (hoje é %).', to_char(v_hoje, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_data < DATE '2000-01-01' THEN RAISE EXCEPTION 'Data da baixa inválida.' USING ERRCODE = '22023'; END IF;
    IF v_princ < 0 OR v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Valor pago, juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    v_mov_v := round(v_princ + v_juros, 2);
    IF v_mov_v <= 0 THEN RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO v_conta FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) da baixa.' USING ERRCODE = '22023'; END IF;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título "%" está % e não pode ser baixado.', COALESCE(t.descricao, '—'), lower(COALESCE(t.status, 'sem situação'))
            USING ERRCODE = '22023';
    END IF;
    v_saldo := round(t.valor_total, 2);
    IF round(v_princ + v_desc, 2) > v_saldo THEN
        RAISE EXCEPTION 'O valor (R$ % + desconto R$ %) é maior que o saldo em aberto do título (R$ %).',
            public.fmt_brl(v_princ), public.fmt_brl(v_desc), public.fmt_brl(v_saldo) USING ERRCODE = '22023';
    END IF;
    IF round(v_princ + v_desc, 2) <= 0 THEN
        RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_tenant, p_conta_id, v_data, CASE WHEN v_tipo = 'PAGAR' THEN 'DEBITO' ELSE 'CREDITO' END, v_mov_v,
            left(CASE WHEN v_tipo = 'PAGAR' THEN 'Pagamento' ELSE 'Recebimento' END
                 || CASE WHEN round(v_princ + v_desc, 2) < v_saldo THEN ' parcial' ELSE '' END
                 || ': ' || COALESCE(t.descricao, 'título'), 200), v_tipo, v_tipo, p_id)
    RETURNING id INTO v_mov;
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'PAGAR' THEN -v_mov_v ELSE v_mov_v END, 2)
     WHERE id = p_conta_id;

    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto,
                                       valor_movimento, conta_bancaria_id, movimento_id, tipo)
    VALUES (v_tenant, v_tipo, p_id, v_data, v_princ, v_juros, v_desc, v_mov_v, p_conta_id, v_mov, 'DINHEIRO')
    RETURNING id INTO v_baixa;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('baixa', v_baixa, 'movimento', v_mov, 'valor_movimento', v_mov_v,
        'quitado', v_novo.status <> 'PENDENTE',
        'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;

-- financeiro_baixar_titulos(text,uuid[],uuid,date,numeric,numeric)
CREATE OR REPLACE FUNCTION public.financeiro_baixar_titulos(p_tipo text, p_ids uuid[], p_conta_id uuid, p_data date, p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_tipo    text := upper(COALESCE(p_tipo, ''));
    v_ids     uuid[];
    v_id      uuid;
    v_saldo   numeric;
    v_juros   numeric := round(COALESCE(p_juros, 0), 2);
    v_desc    numeric := round(COALESCE(p_desconto, 0), 2);
    v_total   numeric := 0;
    v_n       int := 0;
    r         jsonb;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    SELECT array_agg(DISTINCT x) INTO v_ids FROM unnest(COALESCE(p_ids, '{}'::uuid[])) x WHERE x IS NOT NULL;
    IF v_ids IS NULL OR cardinality(v_ids) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um título.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 200 THEN
        RAISE EXCEPTION 'Baixe no máximo 200 títulos por vez.' USING ERRCODE = '22023';
    END IF;
    IF v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 1 AND (v_juros <> 0 OR v_desc <> 0) THEN
        RAISE EXCEPTION 'Juros, multa e desconto só valem na baixa de um título por vez.' USING ERRCODE = '22023';
    END IF;

    FOREACH v_id IN ARRAY v_ids LOOP
        IF v_tipo = 'PAGAR' THEN
            SELECT valor_total INTO v_saldo FROM public.contas_pagar WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        ELSE
            SELECT valor_total INTO v_saldo FROM public.contas_receber WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        END IF;
        IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
        IF v_desc > v_saldo THEN
            RAISE EXCEPTION 'O desconto é maior que o saldo do título.' USING ERRCODE = '22023';
        END IF;
        r := public.financeiro_baixar_parcial(v_tipo, v_id, p_conta_id, p_data, round(v_saldo - v_desc, 2), v_juros, v_desc);
        v_total := v_total + (r->>'valor_movimento')::numeric;
        v_n := v_n + 1;
    END LOOP;
    RETURN jsonb_build_object('baixados', v_n, 'total', v_total,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;

-- financeiro_conciliar_linha(uuid,uuid,boolean)
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_tipo   text;
    v_valor  numeric;
    v_status text;
    v_dif    numeric;
    v_mov    uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;

    v_tipo := CASE WHEN l.valor < 0 THEN 'PAGAR' ELSE 'RECEBER' END;
    IF v_tipo = 'PAGAR' THEN
        SELECT valor_total, status INTO v_valor, v_status FROM public.contas_pagar WHERE id = p_titulo_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT valor_total, status INTO v_valor, v_status FROM public.contas_receber WHERE id = p_titulo_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Título não encontrado (saída do banco concilia com conta a pagar; entrada, com conta a receber).' USING ERRCODE = '23503';
    END IF;
    IF upper(COALESCE(v_status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título já está % e não pode ser conciliado.', lower(COALESCE(v_status, '—')) USING ERRCODE = '22023';
    END IF;

    v_dif := round(abs(l.valor) - v_valor, 2);   -- >0 o banco movimentou a mais (juros/multa); <0 a menos (desconto)
    IF v_dif <> 0 AND NOT COALESCE(p_aceitar_diferenca, false) THEN
        RAISE EXCEPTION 'DIFERENCA: o extrato tem R$ % e o título R$ %. Confirme para registrar a diferença como %.',
            to_char(abs(l.valor), 'FM999G999G990D00'), to_char(v_valor, 'FM999G999G990D00'),
            CASE WHEN v_dif > 0 THEN 'juros/multa' ELSE 'desconto' END USING ERRCODE = '22023';
    END IF;

    PERFORM public.financeiro_baixar_titulos(v_tipo, ARRAY[p_titulo_id], l.conta_bancaria_id, l.data,
                                             greatest(v_dif, 0), greatest(-v_dif, 0));
    SELECT m.id INTO v_mov FROM public.movimentos_bancarios m
     WHERE m.tenant_id = v_tenant AND m.titulo_id = p_titulo_id AND m.origem IN ('PAGAR', 'RECEBER')
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id)
     ORDER BY m.created_at DESC LIMIT 1;

    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', titulo_tipo = v_tipo, titulo_id = p_titulo_id, movimento_id = v_mov, resolvido_em = now()
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'tipo', v_tipo, 'diferenca', v_dif);
END $function$;

-- financeiro_conciliar_linha_nova(uuid,text,uuid,uuid)
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_nova(p_linha_id uuid, p_descricao text, p_categoria_id uuid, p_fazenda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_id     uuid;
    v_desc   text := btrim(COALESCE(p_descricao, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' THEN
        RAISE EXCEPTION 'Informe a descrição do lançamento.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = p_fazenda_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a fazenda do lançamento.' USING ERRCODE = '22023';
    END IF;
    IF p_categoria_id IS NOT NULL THEN
        PERFORM 1 FROM public.categorias_sistema WHERE id = p_categoria_id AND tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023';
        END IF;
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;

    IF l.valor < 0 THEN
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, metodo_pagamento)
        VALUES (v_tenant, p_fazenda_id, left(v_desc, 200), abs(l.valor), l.data, 'PENDENTE', p_categoria_id, 'Débito em conta')
        RETURNING id INTO v_id;
    ELSE
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, metodo_recebimento)
        VALUES (v_tenant, p_fazenda_id, left(v_desc, 200), l.valor, l.data, 'PENDENTE', p_categoria_id, 'Crédito em conta')
        RETURNING id INTO v_id;
    END IF;

    PERFORM public.financeiro_conciliar_linha(p_linha_id, v_id, false);
    UPDATE public.extrato_linhas SET titulo_criado = true WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'titulo_id', v_id);
END $function$;

-- financeiro_contratar_financiamento(jsonb)
CREATE OR REPLACE FUNCTION public.financeiro_contratar_financiamento(p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_tipo   text := upper(COALESCE(p_dados->>'tipo', ''));
    v_sis    text := upper(COALESCE(p_dados->>'sistema', ''));
    v_valor  numeric := round(COALESCE((p_dados->>'valor')::numeric, 0), 2);
    v_ano    numeric := COALESCE((p_dados->>'taxa_juros_ano')::numeric, -1);
    v_n      int := COALESCE((p_dados->>'num_parcelas')::int, 0);
    v_dc     date := (p_dados->>'data_contratacao')::date;
    v_pv     date := (p_dados->>'primeiro_vencimento')::date;
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_conta  uuid := NULLIF(p_dados->>'conta_bancaria_id', '')::uuid;
    v_i      numeric;           -- taxa mensal equivalente
    v_m0     int;               -- meses da contratação ao 1º vencimento
    v_saldo  numeric;
    v_amort  numeric;
    v_juros  numeric;
    v_pmt    numeric;
    v_parc   numeric;
    v_acum   numeric := 0;
    v_fin    uuid;
    v_cat    uuid;
    k        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode contratar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' OR v_tipo NOT IN ('CUSTEIO', 'INVESTIMENTO', 'CPR', 'OUTRO') OR v_sis NOT IN ('SAC', 'PRICE', 'BULLET') THEN
        RAISE EXCEPTION 'Informe descrição, tipo e sistema de amortização.' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 OR v_ano < 0 OR v_ano > 200 OR v_n < 1 OR v_n > 240 OR v_dc IS NULL OR v_pv IS NULL THEN
        RAISE EXCEPTION 'Valor, taxa, número de parcelas e datas são obrigatórios e devem ser válidos.' USING ERRCODE = '22023';
    END IF;
    IF v_pv <= v_dc THEN
        RAISE EXCEPTION 'O primeiro vencimento deve ser depois da contratação.' USING ERRCODE = '22023';
    END IF;
    IF v_sis = 'BULLET' THEN v_n := 1; END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a fazenda do contrato.' USING ERRCODE = '22023'; END IF;
    IF v_conta IS NOT NULL THEN
        PERFORM 1 FROM public.contas_bancarias WHERE id = v_conta AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Conta bancária inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    v_i  := power(1 + v_ano / 100, 1.0 / 12) - 1;
    v_m0 := greatest(1, (extract(year FROM age(v_pv, v_dc)) * 12 + extract(month FROM age(v_pv, v_dc)))::int);
    v_saldo := round(v_valor * power(1 + v_i, v_m0 - 1), 2);   -- capitaliza os juros da carência
    v_pmt := CASE WHEN v_sis = 'PRICE' AND v_i > 0 THEN round(v_saldo * v_i / (1 - power(1 + v_i, -v_n)), 2)
                  WHEN v_sis = 'PRICE' THEN round(v_saldo / v_n, 2) END;
    v_amort := round(v_saldo / v_n, 2);

    INSERT INTO public.financiamentos (tenant_id, fazenda_id, descricao, tipo, instituicao, valor, taxa_juros_ano, sistema,
                                       data_contratacao, primeiro_vencimento, num_parcelas, conta_bancaria_id)
    VALUES (v_tenant, v_faz, v_desc, v_tipo, NULLIF(btrim(COALESCE(p_dados->>'instituicao', '')), ''), v_valor, v_ano, v_sis,
            v_dc, v_pv, v_n, v_conta)
    RETURNING id INTO v_fin;
    v_cat := public.fn_categoria_financeira(v_tenant, 'Financiamentos', '#7c3aed');

    FOR k IN 1..v_n LOOP
        v_juros := round(v_saldo * v_i, 2);
        IF v_sis = 'BULLET' THEN
            v_parc := round(v_saldo * power(1 + v_i, 1) , 2);       -- principal capitalizado + juros do último mês
            v_amort := v_saldo;
        ELSIF v_sis = 'SAC' THEN
            IF k = v_n THEN v_amort := v_saldo; END IF;               -- última: zera o saldo
            v_parc := v_amort + v_juros;
        ELSE
            IF k = v_n THEN v_amort := v_saldo; v_parc := v_amort + v_juros; ELSE v_parc := v_pmt; v_amort := v_pmt - v_juros; END IF;
        END IF;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id,
                                         metodo_pagamento, centro_custo, financiamento_id, parcela_num, parcela_total)
        VALUES (v_tenant, v_faz, left(v_desc, 170) || ' — parcela ' || k || '/' || v_n, v_parc,
                (v_pv + make_interval(months => k - 1))::date, 'PENDENTE', v_cat, 'Débito em conta', 'administrativo', v_fin, k, v_n);
        v_acum := v_acum + v_parc;
        v_saldo := round(v_saldo - v_amort, 2);
    END LOOP;
    UPDATE public.financiamentos SET total_a_pagar = round(v_acum, 2) WHERE id = v_fin;

    IF v_conta IS NOT NULL THEN
        -- liberação do crédito entra no extrato da conta como ajuste identificado
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
        VALUES (v_tenant, v_conta, LEAST(v_dc, v_hoje), 'CREDITO', v_valor, left('Liberação de crédito: ' || v_desc, 300), 'AJUSTE');
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = v_conta;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    RETURN jsonb_build_object('financiamento_id', v_fin, 'parcelas', v_n, 'total_a_pagar', round(v_acum, 2),
                              'juros_totais', round(v_acum - v_valor, 2));
END $function$;

-- financeiro_criar_parcelado(text,jsonb,integer,text)
CREATE OR REPLACE FUNCTION public.financeiro_criar_parcelado(p_tipo text, p_dados jsonb, p_parcelas integer, p_modo text DEFAULT 'DIVIDIR'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_modo   text := upper(COALESCE(p_modo, 'DIVIDIR'));
    v_total  numeric := round(COALESCE((p_dados->>'valor_total')::numeric, 0), 2);
    v_venc   date := (p_dados->>'data_vencimento')::date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_lote   uuid := NULLIF(p_dados->>'lote_id', '')::uuid;
    v_parc   uuid := NULLIF(p_dados->>'parceiro_id', '')::uuid;
    v_cat    uuid := NULLIF(p_dados->>'categoria_id', '')::uuid;
    v_grupo  uuid := gen_random_uuid();
    v_valor  numeric;
    v_resto  numeric;
    v_ids    uuid[] := '{}';
    v_id     uuid;
    i        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') OR v_modo NOT IN ('DIVIDIR', 'REPETIR') THEN
        RAISE EXCEPTION 'Tipo ou modo inválido.' USING ERRCODE = '22023';
    END IF;
    IF p_parcelas IS NULL OR p_parcelas < 2 OR p_parcelas > 120 THEN
        RAISE EXCEPTION 'Informe de 2 a 120 parcelas.' USING ERRCODE = '22023';
    END IF;
    IF v_desc = '' OR v_total <= 0 OR v_venc IS NULL THEN
        RAISE EXCEPTION 'Informe descrição, valor e primeiro vencimento.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione uma fazenda.' USING ERRCODE = '22023'; END IF;
    IF v_lote IS NOT NULL THEN
        PERFORM 1 FROM public.lotes WHERE id = v_lote AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Lote inválido.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_parc IS NOT NULL THEN
        PERFORM 1 FROM public.parceiros WHERE id = v_parc AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Fornecedor/cliente inválido.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_cat IS NOT NULL THEN
        PERFORM 1 FROM public.categorias_sistema WHERE id = v_cat AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    IF v_modo = 'DIVIDIR' THEN
        v_valor := trunc(v_total / p_parcelas, 2);
        v_resto := round(v_total - v_valor * p_parcelas, 2);   -- centavos que sobram vão na última parcela
        IF v_valor <= 0 THEN RAISE EXCEPTION 'Valor pequeno demais para % parcelas.', p_parcelas USING ERRCODE = '22023'; END IF;
    ELSE
        v_valor := v_total;
        v_resto := 0;
    END IF;

    FOR i IN 1..p_parcelas LOOP
        IF v_tipo = 'PAGAR' THEN
            INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                   categoria_id, metodo_pagamento, centro_custo, documento, data_emissao, lote_id, grupo_parcelas, parcela_num, parcela_total)
            VALUES (v_tenant, v_faz, v_parc, left(v_desc, 190) || ' (' || i || '/' || p_parcelas || ')',
                    v_valor + CASE WHEN i = p_parcelas THEN v_resto ELSE 0 END,
                    (v_venc + make_interval(months => i - 1))::date, 'PENDENTE', v_cat,
                    NULLIF(p_dados->>'metodo', ''), NULLIF(p_dados->>'centro_custo', ''), NULLIF(p_dados->>'documento', ''),
                    NULLIF(p_dados->>'data_emissao', '')::date, v_lote, v_grupo, i, p_parcelas)
            RETURNING id INTO v_id;
        ELSE
            INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status,
                   categoria_id, metodo_recebimento, centro_custo, documento, data_emissao, lote_id, grupo_parcelas, parcela_num, parcela_total)
            VALUES (v_tenant, v_faz, v_parc, left(v_desc, 190) || ' (' || i || '/' || p_parcelas || ')',
                    v_valor + CASE WHEN i = p_parcelas THEN v_resto ELSE 0 END,
                    (v_venc + make_interval(months => i - 1))::date, 'PENDENTE', v_cat,
                    NULLIF(p_dados->>'metodo', ''), NULLIF(p_dados->>'centro_custo', ''), NULLIF(p_dados->>'documento', ''),
                    NULLIF(p_dados->>'data_emissao', '')::date, v_lote, v_grupo, i, p_parcelas)
            RETURNING id INTO v_id;
        END IF;
        v_ids := v_ids || v_id;
    END LOOP;
    RETURN jsonb_build_object('grupo', v_grupo, 'parcelas', p_parcelas, 'ids', to_jsonb(v_ids),
                              'total', CASE WHEN v_modo = 'DIVIDIR' THEN v_total ELSE v_total * p_parcelas END);
END $function$;

-- financeiro_custo_por_lote(uuid)
CREATE OR REPLACE FUNCTION public.financeiro_custo_por_lote(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, status text, cabecas bigint, despesas numeric, receitas numeric, custo_por_cabeca numeric, resultado numeric, despesas_em_aberto numeric, cabecas_entraram bigint, perdas_qtd bigint, custo_aquisicao numeric, custo_nutricao numeric, custo_sanidade numeric, custo_outros numeric, custo_perdas numeric, custo_animais numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH desp AS (
        SELECT x.l, sum(CASE WHEN x.st = 'PAGO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) pago,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_pagar c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_pagar c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'PAGAR'
          ) x GROUP BY x.l
    ), rec AS (
        SELECT x.l, sum(CASE WHEN x.st = 'RECEBIDO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) recebido,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_receber c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_receber c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'RECEBER'
          ) x GROUP BY x.l
    ), cab AS (
        -- Motor único: os animais que passaram pelo lote (vivos, vendidos, abatidos e baixados).
        SELECT r.lote_id AS l,
               count(*) AS entraram,
               count(*) FILTER (WHERE r.e_perda) AS perdas_qtd,
               sum(r.aquisicao) AS aquis,
               sum(r.nutricao) AS nut,
               sum(r.sanidade) AS san,
               sum(r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas) AS outros,
               sum(r.total) FILTER (WHERE r.e_perda) AS perdas,
               sum(r.total) AS total
          FROM public.custo_animais_resumo(v_tenant) r
         WHERE r.lote_id IS NOT NULL
         GROUP BY r.lote_id
    )
    SELECT l.id, l.nome, l.status,
           (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'),
           round(COALESCE(d.pago, 0) + COALESCE(d.aberto, 0), 2),
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0), 2),
           CASE WHEN COALESCE(c.entraram, 0) > 0 THEN round(c.total / c.entraram, 2) END,
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0) - COALESCE(d.pago, 0) - COALESCE(d.aberto, 0), 2),
           round(COALESCE(d.aberto, 0), 2),
           COALESCE(c.entraram, 0),
           COALESCE(c.perdas_qtd, 0),
           round(COALESCE(c.aquis, 0), 2),
           round(COALESCE(c.nut, 0), 2),
           round(COALESCE(c.san, 0), 2),
           round(COALESCE(c.outros, 0), 2),
           round(COALESCE(c.perdas, 0), 2),
           round(COALESCE(c.total, 0), 2)
      FROM public.lotes l
      LEFT JOIN desp d ON d.l = l.id
      LEFT JOIN rec r ON r.l = l.id
      LEFT JOIN cab c ON c.l = l.id
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND (d.l IS NOT NULL OR r.l IS NOT NULL OR c.l IS NOT NULL)
     ORDER BY COALESCE(c.total, 0) + COALESCE(d.pago, 0) + COALESCE(d.aberto, 0) DESC;
END $function$;

-- financeiro_desfazer_linha(uuid)
CREATE OR REPLACE FUNCTION public.financeiro_desfazer_linha(p_linha_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR l.status = 'PENDENTE' THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou ainda pendente.' USING ERRCODE = '22023';
    END IF;

    IF l.status = 'CONCILIADA' AND l.titulo_id IS NOT NULL THEN
        PERFORM public.financeiro_estornar_baixa(l.titulo_tipo, l.titulo_id, 'Conciliação desfeita');
        IF l.titulo_criado THEN
            -- o título só existia por causa desta linha: não deixa lançamento órfão em aberto
            IF l.titulo_tipo = 'PAGAR' THEN
                DELETE FROM public.contas_pagar WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            ELSE
                DELETE FROM public.contas_receber WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            END IF;
        END IF;
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'PENDENTE', titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false, movimento_id = NULL,
           observacao = NULL, resolvido_em = NULL
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('desfeita', true);
END $function$;

-- financeiro_estornar_baixa(text,uuid,text,uuid)
CREATE OR REPLACE FUNCTION public.financeiro_estornar_baixa(p_tipo text, p_id uuid, p_motivo text, p_baixa uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    t        record;
    b        record;
    m        record;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    v_pago   text;
    v_achou  boolean;
    v_valor  numeric := 0;
    v_novo   record;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar baixas.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    v_pago := CASE WHEN v_tipo = 'PAGAR' THEN 'PAGO' ELSE 'RECEBIDO' END;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) NOT IN ('PENDENTE', v_pago) THEN
        RAISE EXCEPTION 'Só se estorna título com baixa (situação atual: %).', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;

    SELECT * INTO b FROM public.titulos_baixas
     WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id AND NOT estornada AND tipo = 'DINHEIRO'
       AND (p_baixa IS NULL OR id = p_baixa)
     ORDER BY created_at DESC, id DESC LIMIT 1;
    v_achou := FOUND;
    IF NOT v_achou AND (p_baixa IS NOT NULL OR upper(COALESCE(t.status, '')) = 'PENDENTE') THEN
        RAISE EXCEPTION 'Este título não tem baixa em dinheiro para estornar.' USING ERRCODE = '22023';
    END IF;

    IF NOT v_achou AND EXISTS (SELECT 1 FROM public.titulos_baixas z
                                WHERE z.titulo_tipo = v_tipo AND z.titulo_id = p_id AND NOT z.estornada) THEN
        RAISE EXCEPTION 'Este título foi quitado por compensação de adiantamento. Estorne a compensação em Financeiro > Adiantamentos.'
            USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);

    IF v_achou THEN
        SELECT mv.* INTO m FROM public.movimentos_bancarios mv WHERE mv.id = b.movimento_id;
    ELSE
        -- título pago anterior ao livro e sem linha: usa o último movimento não estornado, como antes
        SELECT mv.* INTO m FROM public.movimentos_bancarios mv
         WHERE mv.tenant_id = v_tenant AND mv.titulo_tipo = v_tipo AND mv.titulo_id = p_id AND mv.origem IN ('PAGAR', 'RECEBER')
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
         ORDER BY mv.created_at DESC LIMIT 1;
    END IF;
    IF m.id IS NOT NULL THEN
        v_valor := m.valor;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END,
                m.valor, left('Estorno: ' || COALESCE(t.descricao, 'título') || ' — ' || v_motivo, 300), 'ESTORNO',
                v_tipo, p_id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
    END IF;

    IF v_achou THEN
        UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE id = b.id;
    ELSE
        -- sem linha no livro: reabre o título inteiro
        IF v_tipo = 'PAGAR' THEN
            UPDATE public.contas_pagar SET valor_pago = 0 WHERE id = p_id;
        ELSE
            UPDATE public.contas_receber SET valor_pago = 0 WHERE id = p_id;
        END IF;
    END IF;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('estornado', true, 'movimento_estornado', m.id IS NOT NULL, 'valor', v_valor,
                              'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END);
END $function$;

-- financeiro_estornar_transferencia(uuid,text)
CREATE OR REPLACE FUNCTION public.financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    m        record;
    n        int := 0;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar transferências.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (
        SELECT conta_bancaria_id FROM public.movimentos_bancarios WHERE transferencia_id = p_transferencia_id AND tenant_id = v_tenant)
        ORDER BY id FOR UPDATE;
    PERFORM set_config('app.fin_saldo', '1', true);
    FOR m IN SELECT * FROM public.movimentos_bancarios mv
              WHERE mv.tenant_id = v_tenant AND mv.transferencia_id = p_transferencia_id AND mv.origem = 'TRANSFERENCIA'
                AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id) LOOP
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, estorno_de, transferencia_id)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de transferência — ' || btrim(p_motivo), 300), 'ESTORNO', m.id, p_transferencia_id);
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        n := n + 1;
    END LOOP;
    PERFORM set_config('app.fin_saldo', '', true);
    IF n = 0 THEN
        RAISE EXCEPTION 'Transferência não encontrada ou já estornada.' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object('estornada', true, 'movimentos', n);
END $function$;

-- financeiro_fluxo_caixa(date,date,uuid)
CREATE OR REPLACE FUNCTION public.financeiro_fluxo_caixa(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_realizado jsonb;
    v_pagar     jsonb;
    v_receber   jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Período inválido: a data final não pode ser anterior à inicial.' USING ERRCODE = '22023';
    END IF;

    -- Realizado: movimentos do extrato (mesmo critério de conta usado no saldo consolidado).
    SELECT COALESCE(jsonb_agg(
               COALESCE(tit.j, '{}'::jsonb) || jsonb_build_object(
                   'id', m.id,
                   'movimento_id', m.id,
                   'titulo_id', CASE WHEN m.titulo_tipo IN ('PAGAR', 'RECEBER') THEN m.titulo_id END,
                   'date', m.data,
                   'ordem', m.data,
                   'atrasado', false,
                   'amount', m.valor,
                   'type', CASE WHEN m.tipo = 'CREDITO' THEN 'inflow' ELSE 'outflow' END,
                   'category', COALESCE(tit.categoria,
                                 CASE m.origem WHEN 'ADIANTAMENTO' THEN 'Adiantamento'
                                               WHEN 'AJUSTE' THEN 'Ajuste de saldo'
                                               WHEN 'ESTORNO' THEN 'Estorno'
                                               ELSE 'Sem categoria' END),
                   'description', COALESCE(NULLIF(m.descricao, ''), '---'),
                   'status', 'paid',
                   'origem', m.origem,
                   'entity', CASE m.titulo_tipo WHEN 'PAGAR' THEN 'contas_pagar' WHEN 'RECEBER' THEN 'contas_receber' END
               ) ORDER BY m.data, m.created_at), '[]'::jsonb)
      INTO v_realizado
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias cb ON cb.id = m.conta_bancaria_id
      LEFT JOIN LATERAL (
            SELECT to_jsonb(c) AS j, cs.nome AS categoria
              FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'PAGAR' AND c.id = m.titulo_id
            UNION ALL
            SELECT to_jsonb(c), cs.nome
              FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'RECEBER' AND c.id = m.titulo_id
      ) tit ON true
     WHERE m.tenant_id = v_tenant
       AND m.data BETWEEN p_inicio AND LEAST(p_fim, v_hoje)
       AND m.origem NOT IN ('TRANSFERENCIA', 'SALDO_INICIAL')
       AND (p_fazenda IS NULL
            OR cb.fazenda_id = p_fazenda
            OR COALESCE(cb.is_global, false)
            OR (cb.unidade_id IS NOT NULL AND cb.unidade_id = (SELECT f.unidade_id FROM public.fazendas f WHERE f.id = p_fazenda))
            OR (cb.fazenda_id IS NULL AND cb.unidade_id IS NULL));

    -- Previsto: títulos em aberto, vencidos ou a vencer até p_fim. Vencido entra na data de hoje, marcado "atrasado".
    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'outflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_pagar'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_pagar
      FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'inflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_receber'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_receber
      FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    RETURN v_realizado || v_pagar || v_receber;
END $function$;

-- financeiro_ignorar_linha(uuid,text)
CREATE OR REPLACE FUNCTION public.financeiro_ignorar_linha(p_linha_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 3 THEN
        RAISE EXCEPTION 'Informe o motivo (ex.: transferência entre contas minhas).' USING ERRCODE = '22023';
    END IF;
    UPDATE public.extrato_linhas SET status = 'IGNORADA', observacao = left(btrim(p_motivo), 200), resolvido_em = now()
     WHERE id = p_linha_id AND tenant_id = v_tenant AND status = 'PENDENTE';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou já tratado.' USING ERRCODE = '22023';
    END IF;
END $function$;

-- financeiro_importar_extrato(uuid,text,jsonb)
CREATE OR REPLACE FUNCTION public.financeiro_importar_extrato(p_conta_id uuid, p_arquivo text, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_total  int;
    v_ins    int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode importar extrato.' USING ERRCODE = '42501';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Escolha a conta bancária do extrato.' USING ERRCODE = '22023';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'O arquivo não tem lançamentos.' USING ERRCODE = '22023';
    END IF;
    v_total := jsonb_array_length(p_linhas);
    IF v_total > 3000 THEN
        RAISE EXCEPTION 'Importe no máximo 3000 lançamentos por arquivo (este tem %).', v_total USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo)
    SELECT v_tenant, p_conta_id, l.data, left(btrim(COALESCE(NULLIF(l.descricao, ''), 'Sem descrição')), 300),
           round(l.valor, 2), btrim(l.chave), left(p_arquivo, 200)
      FROM jsonb_to_recordset(p_linhas) AS l(data date, descricao text, valor numeric, chave text)
     WHERE l.data IS NOT NULL AND l.data BETWEEN DATE '2000-01-01' AND v_hoje + 1
       AND l.valor IS NOT NULL AND round(l.valor, 2) <> 0
       AND COALESCE(btrim(l.chave), '') <> ''
    ON CONFLICT (conta_bancaria_id, chave) DO NOTHING;
    GET DIAGNOSTICS v_ins = ROW_COUNT;

    RETURN jsonb_build_object('lidas', v_total, 'inseridas', v_ins, 'ja_importadas_ou_invalidas', v_total - v_ins);
END $function$;

-- financeiro_livro_caixa(date,date,uuid)
CREATE OR REPLACE FUNCTION public.financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data date, conta text, tipo text, valor numeric, descricao text, origem text, categoria text, natureza_lcdpr text, parceiro text, documento text, centro_custo text, lote text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
    SELECT m.data, COALESCE(b.descricao, b.banco), m.tipo, m.valor, m.descricao, m.origem,
           COALESCE(cat.nome, ''), COALESCE(cat.natureza_lcdpr, ''), COALESCE(par.nome, ''),
           COALESCE(t.documento, ''), COALESCE(t.centro_custo, ''), COALESCE(l.nome, '')
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias b ON b.id = m.conta_bancaria_id
      LEFT JOIN LATERAL (
          SELECT cp.documento, cp.centro_custo, cp.categoria_id, cp.fornecedor_id pid, cp.lote_id
            FROM public.contas_pagar cp WHERE m.titulo_tipo = 'PAGAR' AND cp.id = m.titulo_id
          UNION ALL
          SELECT cr.documento, cr.centro_custo, cr.categoria_id, cr.cliente_id, cr.lote_id
            FROM public.contas_receber cr WHERE m.titulo_tipo = 'RECEBER' AND cr.id = m.titulo_id
      ) t ON true
      LEFT JOIN public.categorias_sistema cat ON cat.id = t.categoria_id
      LEFT JOIN public.parceiros par ON par.id = t.pid
      LEFT JOIN public.lotes l ON l.id = t.lote_id
     WHERE m.tenant_id = v_tenant AND m.data BETWEEN p_inicio AND p_fim AND (p_conta IS NULL OR m.conta_bancaria_id = p_conta)
     ORDER BY m.data, m.created_at
     LIMIT 20000;
END $function$;

-- financeiro_plano_contas_padrao()
CREATE OR REPLACE FUNCTION public.financeiro_plano_contas_padrao()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_novas  int := 0;
    v_atual  int := 0;
    r        record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar o plano de contas.' USING ERRCODE = '42501';
    END IF;
    FOR r IN SELECT * FROM (VALUES
        ('Venda de Animais', 'RECEITA', '01'), ('Venda de Leite e Produtos Animais', 'RECEITA', '01'),
        ('Venda de Grãos e Produtos Vegetais', 'RECEITA', '02'), ('Arrendamento e Parceria Recebidos', 'RECEITA', '03'),
        ('Subvenções e Incentivos', 'RECEITA', '04'), ('Indenizações e Seguros Recebidos', 'RECEITA', '05'),
        ('Receita Operacional', 'RECEITA', '09'), ('Rendimentos Financeiros', 'RECEITA', '09'),
        ('Insumos Agrícolas', 'DESPESA', '11'), ('Arrendamento e Parceria Pagos', 'DESPESA', '12'),
        ('Mão de Obra', 'DESPESA', '13'), ('Benfeitorias e Instalações', 'DESPESA', '14'),
        ('Máquinas e Implementos', 'DESPESA', '15'), ('Manutenção de Frota', 'DESPESA', '15'),
        ('Compra de Animais', 'DESPESA', '16'), ('Combustível', 'DESPESA', '17'),
        ('Energia e Comunicações', 'DESPESA', '18'), ('Serviços de Terceiros', 'DESPESA', '19'),
        ('Impostos e Taxas', 'DESPESA', '20'), ('Funrural e SENAR', 'DESPESA', '20'),
        ('Seguros da Atividade Rural', 'DESPESA', '21'), ('Nutrição Animal', 'DESPESA', '22'),
        ('Sanidade Animal', 'DESPESA', '22'), ('Despesa Administrativa', 'DESPESA', '29'),
        ('Juros e Encargos Financeiros', 'DESPESA', '29'), ('Tarifas Bancárias', 'DESPESA', '29'),
        ('Financiamentos', 'DESPESA', '29')
    ) AS t(nome, tipo, nat) LOOP
        UPDATE public.categorias_sistema c
           SET tipo_financeiro = COALESCE(c.tipo_financeiro, r.tipo), natureza_lcdpr = COALESCE(c.natureza_lcdpr, r.nat)
         WHERE c.tenant_id = v_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(r.nome);
        IF FOUND THEN
            v_atual := v_atual + 1;
        ELSE
            INSERT INTO public.categorias_sistema (tenant_id, modulo, nome, cor, is_active, tipo_item, tipo_financeiro, natureza_lcdpr)
            VALUES (v_tenant, 'financeiro', r.nome, CASE r.tipo WHEN 'RECEITA' THEN '#10b981' ELSE '#64748b' END, true, 'ambos', r.tipo, r.nat);
            v_novas := v_novas + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('criadas', v_novas, 'classificadas', v_atual);
END $function$;

-- financeiro_projecao_vendas(uuid)
CREATE OR REPLACE FUNCTION public.financeiro_projecao_vendas(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, fazenda_id uuid, data_prevista date, cabecas bigint, peso_atual_medio numeric, peso_projetado numeric, arrobas numeric, preco_arroba numeric, valor_previsto numeric, gmd_usado numeric, gmd_do_lote boolean, data_do_lote boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH base AS (
        SELECT l.id, l.nome, l.fazenda_id AS faz, l.data_fim_prevista,
               count(a.id) cab, avg(a.peso_atual) pm,
               COALESCE(l.gmd_alvo, 0.8) gmd, (l.gmd_alvo IS NOT NULL) gmd_lote,
               COALESCE(l.peso_alvo, NULLIF(f.configuracoes->'pecuaria'->>'pesoBoiGordo', '')::numeric, f.peso_meta_abate, 500) meta,
               COALESCE(f.rendimento_carcaca, 52) rend, f.valor_arroba_venda preco
          FROM public.lotes l
          JOIN public.fazendas f ON f.id = l.fazenda_id
          JOIN public.animais a ON a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO' AND COALESCE(a.peso_atual, 0) > 0
         WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND (COALESCE(l.finalidade, '') ILIKE '%corte%' OR COALESCE(l.finalidade, '') ILIKE '%engorda%')
         GROUP BY l.id, l.nome, l.fazenda_id, l.data_fim_prevista, l.gmd_alvo, l.peso_alvo, f.configuracoes, f.peso_meta_abate, f.rendimento_carcaca, f.valor_arroba_venda
    ), calc AS (
        SELECT b.*, COALESCE(b.data_fim_prevista,
                             v_hoje + least(540, greatest(0, ceil((b.meta - b.pm) / NULLIF(b.gmd, 0))))::int) AS dt
          FROM base b
    )
    SELECT c.id, c.nome, c.faz, greatest(c.dt, v_hoje), c.cab, round(c.pm, 1),
           round(least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))), 1),
           round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15, 1),
           c.preco,
           CASE WHEN c.preco IS NOT NULL THEN round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15 * c.preco, 2) END,
           c.gmd, c.gmd_lote, (c.data_fim_prevista IS NOT NULL)
      FROM calc c ORDER BY 4;
END $function$;

-- financeiro_ratear_titulo(text,uuid,jsonb)
CREATE OR REPLACE FUNCTION public.financeiro_ratear_titulo(p_tipo text, p_id uuid, p_rateio jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_soma   numeric;
    v_n      int;
    v_ok     boolean;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ratear lançamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    IF v_tipo = 'PAGAR' THEN
        SELECT EXISTS (SELECT 1 FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    ELSE
        SELECT EXISTS (SELECT 1 FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    END IF;
    IF NOT v_ok THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF p_rateio IS NULL OR jsonb_typeof(p_rateio) <> 'array' THEN
        RAISE EXCEPTION 'Informe o rateio.' USING ERRCODE = '22023';
    END IF;
    v_n := jsonb_array_length(p_rateio);
    IF v_n > 30 THEN RAISE EXCEPTION 'Rateie entre no máximo 30 lotes.' USING ERRCODE = '22023'; END IF;

    DELETE FROM public.titulos_rateio_lotes WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id;
    IF v_n = 0 THEN
        RETURN jsonb_build_object('rateio', 0);
    END IF;
    SELECT COALESCE(sum((x->>'percentual')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_rateio) x;
    IF abs(v_soma - 100) > 0.001 THEN
        RAISE EXCEPTION 'Os percentuais somam % e devem somar 100.', round(v_soma, 3) USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rateio) x
                WHERE NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = (x->>'lote_id')::uuid AND l.tenant_id = v_tenant)) THEN
        RAISE EXCEPTION 'Algum lote do rateio é inválido.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.titulos_rateio_lotes (tenant_id, titulo_tipo, titulo_id, lote_id, percentual)
    SELECT v_tenant, v_tipo, p_id, (x->>'lote_id')::uuid, (x->>'percentual')::numeric FROM jsonb_array_elements(p_rateio) x;
    -- com rateio, o lote único do título deixa de valer (senão o custo contaria duas vezes)
    IF v_tipo = 'PAGAR' THEN UPDATE public.contas_pagar SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant;
    ELSE UPDATE public.contas_receber SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant; END IF;
    RETURN jsonb_build_object('rateio', v_n);
END $function$;

-- financeiro_resumo_titulos(text,uuid)
CREATE OR REPLACE FUNCTION public.financeiro_resumo_titulos(p_tipo text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_mes    date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
    r        jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF upper(COALESCE(p_tipo, '')) = 'PAGAR' THEN
        SELECT jsonb_build_object(
            'total_qtd',        count(*) FILTER (WHERE status <> 'CANCELADO'),
            'em_aberto_valor',  COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
            'em_aberto_qtd',    count(*) FILTER (WHERE status = 'PENDENTE'),
            'vencido_valor',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje), 0),
            'vencido_qtd',      count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
            'a_vencer_30_valor',COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento BETWEEN v_hoje AND v_hoje + 30), 0),
            'baixado_mes_valor',COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'PAGO' AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes), 0),
            'baixado_mes_qtd',  count(*) FILTER (WHERE status = 'PAGO' AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes),
            'baixado_total',    COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'PAGO'), 0),
            'proximo_vencimento', min(data_vencimento) FILTER (WHERE status = 'PENDENTE' AND data_vencimento >= v_hoje),
            'ultima_baixa',     max((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date) FILTER (WHERE status = 'PAGO')
        ) INTO r FROM public.contas_pagar
        WHERE tenant_id = v_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    ELSIF upper(COALESCE(p_tipo, '')) = 'RECEBER' THEN
        SELECT jsonb_build_object(
            'total_qtd',        count(*) FILTER (WHERE status <> 'CANCELADO'),
            'em_aberto_valor',  COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
            'em_aberto_qtd',    count(*) FILTER (WHERE status = 'PENDENTE'),
            'vencido_valor',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje), 0),
            'vencido_qtd',      count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
            'a_vencer_30_valor',COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento BETWEEN v_hoje AND v_hoje + 30), 0),
            'baixado_mes_valor',COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'RECEBIDO' AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes), 0),
            'baixado_mes_qtd',  count(*) FILTER (WHERE status = 'RECEBIDO' AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes),
            'baixado_total',    COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'RECEBIDO'), 0),
            'proximo_vencimento', min(data_vencimento) FILTER (WHERE status = 'PENDENTE' AND data_vencimento >= v_hoje),
            'ultima_baixa',     max((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date) FILTER (WHERE status = 'RECEBIDO')
        ) INTO r FROM public.contas_receber
        WHERE tenant_id = v_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    ELSE
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    RETURN r;
END $function$;

-- financeiro_transferir(uuid,uuid,numeric,date,text)
CREATE OR REPLACE FUNCTION public.financeiro_transferir(p_origem uuid, p_destino uuid, p_valor numeric, p_data date, p_descricao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_id     uuid := gen_random_uuid();
    o        record;
    d        record;
    v_txt    text := left(btrim(COALESCE(p_descricao, '')), 150);
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode transferir entre contas.' USING ERRCODE = '42501';
    END IF;
    IF p_origem IS NULL OR p_destino IS NULL OR p_origem = p_destino THEN
        RAISE EXCEPTION 'Escolha duas contas diferentes.' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'Informe um valor maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje OR v_data < DATE '2000-01-01' THEN
        RAISE EXCEPTION 'A data da transferência não pode ser futura.' USING ERRCODE = '22023';
    END IF;
    -- trava as duas contas sempre na mesma ordem (sem impasse entre transferências opostas)
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (p_origem, p_destino) AND tenant_id = v_tenant ORDER BY id FOR UPDATE;
    SELECT * INTO o FROM public.contas_bancarias WHERE id = p_origem AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta de origem não encontrada.' USING ERRCODE = '23503'; END IF;
    SELECT * INTO d FROM public.contas_bancarias WHERE id = p_destino AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta de destino não encontrada.' USING ERRCODE = '23503'; END IF;

    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, transferencia_id)
    VALUES (v_tenant, p_origem, v_data, 'DEBITO', v_valor,
            left('Transferência para ' || COALESCE(d.descricao, d.banco) || COALESCE(' — ' || NULLIF(v_txt, ''), ''), 300), 'TRANSFERENCIA', v_id);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, transferencia_id)
    VALUES (v_tenant, p_destino, v_data, 'CREDITO', v_valor,
            left('Transferência de ' || COALESCE(o.descricao, o.banco) || COALESCE(' — ' || NULLIF(v_txt, ''), ''), 300), 'TRANSFERENCIA', v_id);
    UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual - v_valor, 2) WHERE id = p_origem;
    UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = p_destino;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('transferencia_id', v_id, 'valor', v_valor);
END $function$;

-- fn_lgpd_exige_admin()
CREATE OR REPLACE FUNCTION public.fn_lgpd_exige_admin()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_role text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT p.role::text INTO v_role FROM profiles p WHERE p.id = auth.uid();
    IF upper(COALESCE(v_role, '')) NOT IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN') THEN
        RAISE EXCEPTION 'Acesso Negado: só o administrador pode tratar dados pessoais de titulares.' USING ERRCODE = '42501';
    END IF;
    RETURN v_tenant;
END $function$;

-- frota_frete_excluir(uuid)
CREATE OR REPLACE FUNCTION public.frota_frete_excluir(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_f public.frota_fretes%ROWTYPE;
BEGIN
    IF v_t IS NULL OR NOT public.fn_pode_modulo('frota', 'delete') THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para excluir fretes.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_f FROM public.frota_fretes WHERE id = p_id AND tenant_id = v_t FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Frete não encontrado.' USING ERRCODE = 'P0002';
    END IF;
    -- confere os dois títulos antes de apagar qualquer coisa (pago/recebido trava)
    PERFORM public.fn_frota_titulo_remove(v_f.conta_pagar_id, v_t, 'excluir este frete', true);
    IF v_f.conta_receber_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.contas_receber c WHERE c.id = v_f.conta_receber_id AND c.tenant_id = v_t AND upper(COALESCE(c.status, '')) = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A conta a receber deste frete já foi recebida: estorne o recebimento no Financeiro antes de excluir este frete.'
            USING ERRCODE = '22023';
    END IF;
    DELETE FROM public.frota_fretes WHERE id = p_id AND tenant_id = v_t;
    PERFORM public.fn_frota_titulo_remove(v_f.conta_pagar_id, v_t, 'excluir este frete');
    PERFORM public.fn_frota_recebivel_remove(v_f.conta_receber_id, v_t, 'excluir este frete');
    IF v_f.apontamento_id IS NOT NULL THEN
        DELETE FROM public.frota_apontamentos WHERE id = v_f.apontamento_id AND tenant_id = v_t;
    END IF;
END;
$function$;

-- frota_frete_salvar(jsonb)
CREATE OR REPLACE FUNCTION public.frota_frete_salvar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_id uuid := NULLIF(p->>'id', '')::uuid;
    v_old public.frota_fretes%ROWTYPE;
    v_tipo text := upper(btrim(COALESCE(p->>'tipo', '')));
    v_data date := COALESCE(NULLIF(p->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_origem text := NULLIF(btrim(COALESCE(p->>'origem', '')), '');
    v_destino text := NULLIF(btrim(COALESCE(p->>'destino', '')), '');
    v_lote uuid := NULLIF(p->>'lote_id', '')::uuid;
    v_cabecas integer := NULLIF(p->>'cabecas', '')::integer;
    v_peso numeric := NULLIF(p->>'peso_kg', '')::numeric;
    v_maq uuid := NULLIF(p->>'maquina_id', '')::uuid;
    v_uso numeric := NULLIF(p->>'uso', '')::numeric;
    v_oper text := NULLIF(btrim(COALESCE(p->>'operador', '')), '');
    v_transp uuid := NULLIF(p->>'transportadora_id', '')::uuid;
    v_terc numeric := COALESCE(NULLIF(p->>'valor_terceiro', '')::numeric, 0);
    v_venc_pag date := NULLIF(p->>'vencimento_pagar', '')::date;
    v_metodo text := NULLIF(btrim(COALESCE(p->>'metodo_pagamento', '')), '');
    v_cli uuid := NULLIF(p->>'cliente_id', '')::uuid;
    v_cobr numeric := COALESCE(NULLIF(p->>'valor_cobrado', '')::numeric, 0);
    v_venc_rec date := NULLIF(p->>'vencimento_receber', '')::date;
    v_obs text := NULLIF(btrim(COALESCE(p->>'observacao', '')), '');
    v_fazenda uuid;
    v_apont uuid;
    v_conta_pag uuid;
    v_conta_rec uuid;
    v_rotulo text;
    v_desc text;
    v_centro text;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    -- frete de VENDA é despesa da venda daquela carga: o apontamento do caminhão NÃO vai para o lote
    -- (senão o custo cairia nos animais que ficaram). O lote continua em frota_fretes.lote_id.
    v_lote_apont uuid;
BEGIN
    IF v_t IS NULL OR NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para lançar fretes.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('COMPRA', 'VENDA', 'INTERNO', 'PRESTACAO') THEN
        RAISE EXCEPTION 'Escolha o tipo do frete (compra, venda, interno ou prestação a terceiros).' USING ERRCODE = '22023';
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do frete (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_origem IS NULL OR v_destino IS NULL THEN
        RAISE EXCEPTION 'Informe a origem e o destino do frete.' USING ERRCODE = '22023';
    END IF;
    IF v_terc < 0 OR v_cobr < 0 THEN
        RAISE EXCEPTION 'Valores do frete não podem ser negativos.' USING ERRCODE = '22023';
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_old FROM public.frota_fretes WHERE id = v_id AND tenant_id = v_t FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Frete não encontrado.' USING ERRCODE = 'P0002';
        END IF;
        IF v_old.tipo <> v_tipo THEN
            RAISE EXCEPTION 'O frete não muda de tipo: exclua e lance de novo.' USING ERRCODE = '22023';
        END IF;
    END IF;

    -- fonte de custo / receita por tipo
    IF v_maq IS NULL AND v_terc <= 0 THEN
        RAISE EXCEPTION 'Informe o custo do frete: caminhão próprio (máquina e uso) ou valor da transportadora.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NOT NULL AND COALESCE(v_uso, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o uso do caminhão (km ou horas) neste frete.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NULL AND v_uso IS NOT NULL THEN
        RAISE EXCEPTION 'Selecione o caminhão do uso informado.' USING ERRCODE = '22023';
    END IF;
    IF v_terc > 0 AND v_transp IS NULL AND v_venc_pag IS NOT NULL THEN
        RAISE EXCEPTION 'Informe a transportadora para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    IF v_tipo = 'PRESTACAO' THEN
        IF v_maq IS NULL THEN
            RAISE EXCEPTION 'Prestação de serviço usa caminhão próprio: selecione a máquina.' USING ERRCODE = '22023';
        END IF;
        IF v_cobr <= 0 OR v_cli IS NULL THEN
            RAISE EXCEPTION 'Informe o cliente e o valor cobrado pelo frete.' USING ERRCODE = '22023';
        END IF;
        v_lote := NULL;
    ELSE
        IF v_cobr > 0 OR v_cli IS NOT NULL THEN
            RAISE EXCEPTION 'Só a prestação de serviço a terceiros tem valor cobrado e cliente.' USING ERRCODE = '22023';
        END IF;
    END IF;
    IF v_lote IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = v_lote AND l.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Lote inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros x WHERE x.id = v_transp AND x.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Transportadora inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_maq IS NOT NULL THEN
        SELECT m.fazenda_id INTO v_fazenda FROM public.maquinas m WHERE m.id = v_maq AND m.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Caminhão inválido para este cliente.' USING ERRCODE = '23503';
        END IF;
    END IF;
    IF v_fazenda IS NULL AND v_lote IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda FROM public.lotes l WHERE l.id = v_lote;
    END IF;

    v_lote_apont := CASE WHEN v_tipo = 'VENDA' THEN NULL ELSE v_lote END;

    v_rotulo := CASE v_tipo WHEN 'COMPRA' THEN 'compra de animais' WHEN 'VENDA' THEN 'venda de animais'
                            WHEN 'INTERNO' THEN 'interno' ELSE 'prestação a terceiros' END;
    v_desc := 'Frete (' || v_rotulo || '): ' || v_origem || ' → ' || v_destino;
    v_centro := 'Frota: frete';

    -- apontamento do caminhão próprio (custo congelado no dia, rateado por cabeça-dia)
    IF v_maq IS NOT NULL THEN
        IF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.frota_apontamentos a WHERE a.id = v_old.apontamento_id) THEN
            IF v_old.maquina_id IS DISTINCT FROM v_maq THEN
                PERFORM set_config('frota.frete_apagando', 'on', true);
                DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
                v_apont := NULL;
            ELSE
                UPDATE public.frota_apontamentos
                   SET data = v_data, uso = v_uso, atividade = v_desc, lote_id = v_lote_apont, operador = v_oper
                 WHERE id = v_old.apontamento_id;
                v_apont := v_old.apontamento_id;
            END IF;
        END IF;
        IF v_apont IS NULL THEN
            INSERT INTO public.frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador, observacao)
            VALUES (v_t, v_maq, v_data, v_uso, v_desc, v_lote_apont, v_oper, 'Gerado pelo frete')
            RETURNING id INTO v_apont;
        END IF;
    ELSIF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL THEN
        PERFORM set_config('frota.frete_apagando', 'on', true);
        DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
    END IF;

    -- conta a pagar da transportadora
    v_conta_pag := CASE WHEN v_id IS NOT NULL THEN v_old.conta_pagar_id END;
    IF v_terc > 0 AND v_venc_pag IS NOT NULL THEN
        v_conta_pag := public.fn_frota_titulo_grava(v_conta_pag, v_t, v_fazenda, v_transp, v_desc, v_terc, v_venc_pag,
                                                    v_metodo, public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro);
    ELSIF v_conta_pag IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(v_conta_pag, v_t, 'tirar o valor de transportadora deste frete');
        v_conta_pag := NULL;
    END IF;

    -- conta a receber (prestação a terceiros)
    v_conta_rec := CASE WHEN v_id IS NOT NULL THEN v_old.conta_receber_id END;
    IF v_tipo = 'PRESTACAO' AND v_venc_rec IS NOT NULL THEN
        v_conta_rec := public.fn_frota_recebivel_grava(v_conta_rec, v_t, v_fazenda, v_cli, v_desc, v_cobr, v_venc_rec,
                                                       public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro);
    ELSIF v_conta_rec IS NOT NULL THEN
        PERFORM public.fn_frota_recebivel_remove(v_conta_rec, v_t, 'tirar a cobrança deste frete');
        v_conta_rec := NULL;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.frota_fretes (tenant_id, fazenda_id, tipo, data, origem, destino, lote_id, cabecas, peso_kg,
                                         maquina_id, uso, operador, apontamento_id, transportadora_id, valor_terceiro,
                                         conta_pagar_id, cliente_id, valor_cobrado, conta_receber_id, observacao)
        VALUES (v_t, v_fazenda, v_tipo, v_data, v_origem, v_destino, v_lote, v_cabecas, v_peso,
                v_maq, v_uso, v_oper, v_apont, v_transp, v_terc,
                v_conta_pag, v_cli, v_cobr, v_conta_rec, v_obs)
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.frota_fretes
           SET fazenda_id = v_fazenda, data = v_data, origem = v_origem, destino = v_destino, lote_id = v_lote,
               cabecas = v_cabecas, peso_kg = v_peso, maquina_id = v_maq, uso = v_uso, operador = v_oper,
               apontamento_id = v_apont, transportadora_id = v_transp, valor_terceiro = v_terc,
               conta_pagar_id = v_conta_pag, cliente_id = v_cli, valor_cobrado = v_cobr,
               conta_receber_id = v_conta_rec, observacao = v_obs
         WHERE id = v_id AND tenant_id = v_t;
    END IF;
    RETURN v_id;
END;
$function$;

-- get_animal_timeline(uuid,integer)
CREATE OR REPLACE FUNCTION public.get_animal_timeline(p_animal_id uuid, p_limit integer DEFAULT 50)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    result JSON;
    v_auth_tenant UUID;
BEGIN
    v_auth_tenant := auth_helpers.get_tenant_efetivo();

    SELECT json_agg(t) INTO result
    FROM (
        SELECT * FROM public.animal_events_timeline
        WHERE animal_id = p_animal_id
          AND tenant_id = v_auth_tenant
        ORDER BY event_date DESC, created_at DESC
        LIMIT p_limit
    ) t;

    RETURN COALESCE(result, '[]');
END;
$function$;

-- listar_acessos_suporte()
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
         CASE l.action_type WHEN 'IMPERSONATE' THEN 'inicio' WHEN 'IMPERSONATE_END' THEN 'fim' ELSE 'mfa' END,
         l.details ->> 'motivo',
         NULLIF(l.details ->> 'expira_em', '')::timestamptz,
         l.details ->> 'origem',
         l.details ->> 'email'
    FROM public.saas_audit_logs l
   WHERE l.target_tenant_id = v_tenant
     AND l.action_type IN ('IMPERSONATE', 'IMPERSONATE_END', 'MFA_REDEFINIDO')
   ORDER BY l.created_at DESC
   LIMIT 200;
END;
$function$;

-- periodo_contabil_fechar(uuid,integer,integer)
CREATE OR REPLACE FUNCTION public.periodo_contabil_fechar(p_fazenda uuid, p_ano integer, p_mes integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
END $function$;

-- periodo_contabil_reabrir(uuid,text)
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
END $function$;

-- periodo_contabil_resumo(uuid,integer,integer)
CREATE OR REPLACE FUNCTION public.periodo_contabil_resumo(p_fazenda uuid, p_ano integer, p_mes integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
END $function$;

-- rebanho_fechar_periodo(uuid,integer,integer)
CREATE OR REPLACE FUNCTION public.rebanho_fechar_periodo(p_fazenda_id uuid, p_ano integer, p_mes integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
END $function$;

-- rebanho_reabrir_periodo(uuid,text)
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
END $function$;

-- receber_barter(uuid,uuid)
CREATE OR REPLACE FUNCTION public.receber_barter(p_id uuid, p_deposito uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    b public.contratos_barter%ROWTYPE;
    c public.contratos%ROWTYPE;
    v_valor numeric;
    v_adiant uuid;
BEGIN
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não pode registrar o recebimento da contrapartida.';
    END IF;
    SELECT * INTO b FROM public.contratos_barter WHERE id = p_id AND tenant_id = auth_helpers.get_tenant_efetivo() FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Contrapartida não encontrada.';
    END IF;
    IF b.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Esta contrapartida não está pendente (status %).', lower(b.status);
    END IF;
    SELECT * INTO c FROM public.contratos WHERE id = b.contrato_id;
    v_valor := round(b.quantidade * b.valor_unitario, 2);

    IF b.produto_id IS NOT NULL THEN
        IF p_deposito IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito onde a contrapartida será recebida.';
        END IF;
        INSERT INTO public.movimentacoes_estoque
            (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, custo_total,
             origem_destino, observacao)
        VALUES (b.tenant_id, c.fazenda_id, b.produto_id, p_deposito, 'ENTRADA', b.quantidade, b.valor_unitario,
                v_valor,
                'Barter contrato ' || COALESCE(c.numero_contrato, left(c.id::text, 8)) || ' #' || left(b.id::text, 8),
                'Contrapartida em espécie: ' || b.descricao);
    END IF;

    UPDATE public.contratos_barter
       SET status = 'RECEBIDO', recebido_em = now(), deposito_id = p_deposito
     WHERE id = b.id;

    -- Crédito do cliente (sem movimento bancário): compensa contra os títulos a receber do contrato.
    IF c.cliente_id IS NOT NULL AND v_valor > 0 THEN
        INSERT INTO public.adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, contrato_id, barter_id, descricao)
        VALUES (b.tenant_id, c.fazenda_id, c.cliente_id, 'CLIENTE', 'BARTER', v_valor,
                (now() AT TIME ZONE 'America/Sao_Paulo')::date, c.id, b.id,
                'Barter: ' || b.descricao || ' (contrato ' || COALESCE(c.numero_contrato, left(c.id::text, 8)) || ')')
        RETURNING id INTO v_adiant;
    END IF;

    RETURN jsonb_build_object('id', b.id, 'estoque', b.produto_id IS NOT NULL, 'adiantamento', v_adiant, 'valor', v_valor);
END
$function$;

-- register_reproduction_event_idem(text,jsonb,uuid,text,jsonb,jsonb)
CREATE OR REPLACE FUNCTION public.register_reproduction_event_idem(p_chave text, p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_n      int;
    v_id     uuid;
    v_res    jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (v_tenant, p_chave, 'reproducao_evento')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia
         WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    v_id := public.register_reproduction_event(p_repro_payload, p_animal_id, p_resultado, p_produtos, p_insert_payload, NULL);
    v_res := jsonb_build_object('event_id', v_id, 'duplicado', false);
    UPDATE public.operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_res;
END $function$;

-- registrar_adiantamento(uuid,text,numeric,date,uuid,text,uuid,uuid)
CREATE OR REPLACE FUNCTION public.registrar_adiantamento(p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid, p_descricao text DEFAULT NULL::text, p_contrato uuid DEFAULT NULL::uuid, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_id     uuid := gen_random_uuid();
    v_mov    uuid := gen_random_uuid();
    v_nome   text;
BEGIN
    IF v_tipo NOT IN ('CLIENTE', 'FORNECEDOR') THEN RAISE EXCEPTION 'Tipo de adiantamento inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor do adiantamento deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data do adiantamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    SELECT nome INTO v_nome FROM public.parceiros WHERE id = p_parceiro AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cliente/fornecedor não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) do adiantamento.' USING ERRCODE = '22023'; END IF;
    IF p_contrato IS NOT NULL THEN
        PERFORM 1 FROM public.contratos WHERE id = p_contrato AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    END IF;

    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (id, tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_mov, v_tenant, p_conta, v_data, CASE WHEN v_tipo = 'CLIENTE' THEN 'CREDITO' ELSE 'DEBITO' END, v_valor,
            left(CASE WHEN v_tipo = 'CLIENTE' THEN 'Adiantamento recebido: ' ELSE 'Adiantamento pago: ' END || COALESCE(v_nome, 'parceiro'), 200),
            'ADIANTAMENTO', 'ADIANTAMENTO', v_id);
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'CLIENTE' THEN v_valor ELSE -v_valor END, 2)
     WHERE id = p_conta;
    PERFORM set_config('app.fin_saldo', '', true);

    INSERT INTO public.adiantamentos (id, tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, conta_bancaria_id, movimento_id, contrato_id, descricao)
    VALUES (v_id, v_tenant, p_fazenda, p_parceiro, v_tipo, 'DINHEIRO', v_valor, v_data, p_conta, v_mov, p_contrato, NULLIF(btrim(p_descricao), ''));
    RETURN jsonb_build_object('id', v_id, 'valor', v_valor);
END $function$;

-- salvar_protocolo_sanitario_template(uuid,uuid,text,text,text,jsonb)
CREATE OR REPLACE FUNCTION public.salvar_protocolo_sanitario_template(p_template_id uuid, p_fazenda_id uuid, p_nome text, p_categoria text, p_descricao text, p_etapas jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_id      uuid;
    v_sistema boolean;
    v_dono    uuid;
    v_etapa   jsonb;
    v_idx     int := 0;
    v_prod    uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para salvar protocolos sanitários.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    p_etapas := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' THEN
        RAISE EXCEPTION 'Etapas inválidas.';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda inválida para este tenant.';
    END IF;

    IF p_template_id IS NULL THEN
        INSERT INTO protocolo_sanitario_templates (tenant_id, fazenda_id, nome, descricao, categoria, is_sistema)
        VALUES (v_tenant, p_fazenda_id, btrim(p_nome), NULLIF(btrim(COALESCE(p_descricao, '')), ''),
                COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), 'VACINAÇÃO'), false)
        RETURNING id INTO v_id;
    ELSE
        SELECT is_sistema, tenant_id INTO v_sistema, v_dono
          FROM protocolo_sanitario_templates WHERE id = p_template_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Protocolo não encontrado.';
        END IF;
        IF v_sistema THEN
            RAISE EXCEPTION 'Protocolos do sistema são somente leitura. Copie para personalizar.';
        END IF;
        IF v_dono IS DISTINCT FROM v_tenant THEN
            RAISE EXCEPTION 'Protocolo não pertence ao seu tenant.';
        END IF;
        v_id := p_template_id;
        UPDATE protocolo_sanitario_templates
           SET nome = btrim(p_nome),
               descricao = NULLIF(btrim(COALESCE(p_descricao, '')), ''),
               categoria = COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), categoria)
         WHERE id = v_id;
        DELETE FROM protocolo_sanitario_etapas WHERE template_id = v_id;
    END IF;

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        v_idx := v_idx + 1;
        v_prod := NULLIF(v_etapa->>'produto_id', '')::uuid;
        IF v_prod IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM produtos WHERE id = v_prod AND tenant_id = v_tenant
        ) THEN
            RAISE EXCEPTION 'A etapa % referencia um produto que não é do seu tenant.', v_idx;
        END IF;
        IF btrim(COALESCE(v_etapa->>'produto_nome', '')) = '' AND v_prod IS NULL THEN
            RAISE EXCEPTION 'A etapa % está sem produto.', v_idx;
        END IF;
        INSERT INTO protocolo_sanitario_etapas (
            template_id, dia_relativo, produto_id, produto_nome, dose, via, ordem
        ) VALUES (
            v_id,
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            v_prod,
            NULLIF(btrim(COALESCE(v_etapa->>'produto_nome', '')), ''),
            NULLIF(btrim(COALESCE(v_etapa->>'dose', '')), ''),
            NULLIF(btrim(COALESCE(v_etapa->>'via', '')), ''),
            v_idx - 1
        );
    END LOOP;

    RETURN v_id;
END;
$function$;

-- salvar_protocolo_template(uuid,text,text,text,jsonb)
CREATE OR REPLACE FUNCTION public.salvar_protocolo_template(p_template_id uuid, p_nome text, p_tipo text, p_descricao text, p_etapas jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_id      uuid;
    v_sistema boolean;
    v_dono    uuid;
    v_etapa   jsonb;
    v_idx     int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para salvar templates de protocolo.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do template.';
    END IF;
    p_etapas := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' THEN
        RAISE EXCEPTION 'Etapas inválidas.';
    END IF;

    IF p_template_id IS NULL THEN
        INSERT INTO protocolo_templates (tenant_id, nome, tipo, descricao, is_sistema)
        VALUES (v_tenant, btrim(p_nome), COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'IATF'),
                NULLIF(btrim(COALESCE(p_descricao, '')), ''), false)
        RETURNING id INTO v_id;
    ELSE
        SELECT is_sistema, tenant_id INTO v_sistema, v_dono
          FROM protocolo_templates WHERE id = p_template_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Template não encontrado.';
        END IF;
        IF v_sistema THEN
            IF NOT auth_helpers.is_saas_admin() THEN
                RAISE EXCEPTION 'Templates do sistema são somente leitura. Duplique para personalizar.';
            END IF;
        ELSIF v_dono IS DISTINCT FROM v_tenant THEN
            RAISE EXCEPTION 'Template não pertence ao seu tenant.';
        END IF;
        v_id := p_template_id;
        UPDATE protocolo_templates
           SET nome = btrim(p_nome),
               tipo = COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), tipo),
               descricao = NULLIF(btrim(COALESCE(p_descricao, '')), '')
         WHERE id = v_id;
        DELETE FROM protocolo_template_etapas WHERE template_id = v_id;
    END IF;

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        v_idx := v_idx + 1;
        IF btrim(COALESCE(v_etapa->>'nome_etapa', '')) = '' THEN
            RAISE EXCEPTION 'A etapa % está sem nome.', v_idx;
        END IF;
        INSERT INTO protocolo_template_etapas (
            template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem
        ) VALUES (
            v_id, btrim(v_etapa->>'nome_etapa'),
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            COALESCE(NULLIF(v_etapa->>'tipo_acao', ''), 'farmaco'),
            NULLIF(btrim(COALESCE(v_etapa->>'instrucao', '')), ''),
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            v_idx
        );
    END LOOP;

    RETURN v_id;
END;
$function$;

-- sanidade_calendario_pendencias(integer)
CREATE OR REPLACE FUNCTION public.sanidade_calendario_pendencias(p_dias_aviso integer DEFAULT 30)
 RETURNS TABLE(item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid, ultima_aplicacao date, vencimento date, situacao text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    p_dias_aviso := GREATEST(0, LEAST(COALESCE(p_dias_aviso, 30), 365));

    RETURN QUERY
    WITH base AS (
        SELECT c.id AS cid, c.nome, c.obrigatoria AS obrig, c.intervalo_dias, c.idade_min_meses, c.idade_max_meses,
               a.id AS aid, a.brinco AS br, a.lote_id AS lid, a.data_nascimento,
               CASE WHEN a.data_nascimento IS NULL THEN NULL
                    ELSE (extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                          + extract(month FROM age(v_hoje, a.data_nascimento)))::int END AS idade_meses,
               (SELECT max(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
                   AND (s.animal_id = a.id OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id))
                   AND lower(COALESCE(s.titulo, '')) LIKE '%' || lower(btrim(c.titulo_busca)) || '%') AS ultima
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL AND upper(COALESCE(a.status, '')) = 'ATIVO'
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (c.categoria IS NULL OR lower(a.categoria::text) = lower(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
    ), calc AS (
        SELECT b.*,
               CASE WHEN b.ultima IS NOT NULL AND b.intervalo_dias IS NOT NULL THEN b.ultima + b.intervalo_dias END AS venc,
               (b.idade_min_meses = 0 AND b.idade_max_meses IS NULL) AS sem_faixa
          FROM base b
    )
    SELECT k.cid, k.nome, k.obrig, k.aid, k.br, k.lid, k.ultima,
           CASE WHEN k.ultima IS NULL AND k.data_nascimento IS NOT NULL
                THEN (k.data_nascimento + make_interval(months => k.idade_min_meses))::date
                ELSE k.venc END,
           CASE WHEN k.ultima IS NULL THEN 'NUNCA'
                WHEN k.venc < v_hoje THEN 'VENCIDA'
                ELSE 'A_VENCER' END
      FROM calc k
     WHERE CASE
             WHEN k.ultima IS NULL THEN
                  (k.sem_faixa OR (k.idade_meses IS NOT NULL AND k.idade_meses >= k.idade_min_meses
                                   AND (k.idade_max_meses IS NULL OR k.idade_meses <= k.idade_max_meses)))
             WHEN k.venc IS NULL THEN FALSE            -- dose única já feita
             ELSE k.venc <= v_hoje + p_dias_aviso
           END
     ORDER BY k.obrig DESC, 9, 8 NULLS LAST;
END $function$;

-- verificar_credito_cliente(uuid,numeric)
CREATE OR REPLACE FUNCTION public.verificar_credito_cliente(p_cliente uuid, p_valor numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_limite  numeric;
    v_aberto  numeric;
    v_vencido numeric;
    v_adiant  numeric;
    v_desconta boolean;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_modulo('comercial_pedidos', 'read') OR public.fn_pode_modulo('financeiro', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o crédito do cliente.' USING ERRCODE = '42501';
    END IF;
    SELECT limite_credito INTO v_limite FROM public.parceiros WHERE id = p_cliente AND tenant_id = v_tenant;
    SELECT COALESCE(SUM(valor_total), 0),
           COALESCE(SUM(valor_total) FILTER (WHERE data_vencimento < CURRENT_DATE), 0)
      INTO v_aberto, v_vencido
      FROM public.contas_receber
     WHERE cliente_id = p_cliente AND status = 'PENDENTE' AND tenant_id = v_tenant;
    SELECT COALESCE(SUM(valor - valor_utilizado), 0) INTO v_adiant
      FROM public.adiantamentos
     WHERE parceiro_id = p_cliente AND tipo = 'CLIENTE' AND status = 'ABERTO' AND tenant_id = v_tenant;
    SELECT COALESCE((SELECT adiantamento_desconta_limite FROM public.tenant_config_fiscal WHERE tenant_id = v_tenant), true)
      INTO v_desconta;
    RETURN jsonb_build_object(
        'limite', v_limite,
        'em_aberto', v_aberto,
        'vencido', v_vencido,
        'adiantamentos', v_adiant,
        'novo', p_valor,
        'excede', v_limite IS NOT NULL
                  AND (CASE WHEN v_desconta THEN GREATEST(v_aberto - v_adiant, 0) ELSE v_aberto END) + COALESCE(p_valor, 0) > v_limite
    );
END
$function$;
