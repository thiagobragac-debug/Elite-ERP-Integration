-- PCT-06b — o que o PCT-06 deixou de fora de propósito:
--   (1) auditoria de quem cria, altera ou apaga regra de alçada (e do limite de nota sem pedido);
--   (2) o limite de nota sem pedido vale também para quem insere direto em notas_entrada e para a compra de
--       animais (que grava nota por conta própria); nota contra pedido que aguarda aprovação também é recusada;
--   (3) pendências de aprovação para o aprovador (aviso na Central de Notificações) e escalonamento pelo SLA
--       da etapa para a administração.
-- Não toca em fn_pode_modulo, nas funções de custo (PCT-14) nem na alçada do contas a pagar (PCT-04).
-- Aplicar: npx supabase db query --linked -f supabase/migrations/20261221710000_pct06b_auditoria_nota_sla.sql

----------------------------------------------------------------------------------------------------------------
-- 1. Auditoria das regras de alçada
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_alcada_audita(p_tenant uuid, p_entidade text, p_id uuid, p_acao text,
                                                    p_descricao text, p_antes jsonb, p_depois jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF COALESCE(auth_helpers.is_saas_admin(), false) THEN
        p_descricao := '[suporte] ' || p_descricao;
    END IF;
    INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id, table_name, record_id,
                                   description, old_data, new_data, created_at)
    VALUES (p_tenant, auth.uid(), auth.jwt() ->> 'email', p_acao, p_entidade, p_id, p_entidade, p_id,
            p_descricao, p_antes, p_depois, now());
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_alcada_audita(uuid, text, uuid, text, text, jsonb, jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_alcada_resumo_regra(r public.approval_rules)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT format('%s, %s, %s etapa(s)%s%s',
                  coalesce(r.module, '?'),
                  CASE WHEN r.max_amount IS NULL THEN format('a partir de R$ %s', coalesce(r.min_amount, 0))
                       ELSE format('de R$ %s a R$ %s', coalesce(r.min_amount, 0), r.max_amount) END,
                  coalesce(r.stages, 1),
                  CASE WHEN coalesce(r.permite_autoaprovacao, false) THEN ', quem lança também aprova' ELSE '' END,
                  CASE WHEN coalesce(r.active, false) THEN '' ELSE ' (desativada)' END)
$function$;

CREATE OR REPLACE FUNCTION public.fn_approval_rules_audita()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        PERFORM public.fn_alcada_audita(NEW.tenant_id, 'approval_rules', NEW.id, 'INSERT',
            'Regra de alçada criada: ' || public.fn_alcada_resumo_regra(NEW), NULL, to_jsonb(NEW));
    ELSIF TG_OP = 'UPDATE' THEN
        -- só o que importa para a alçada; carimbo de atualização sozinho não vira registro
        IF to_jsonb(NEW) - 'updated_at' IS DISTINCT FROM to_jsonb(OLD) - 'updated_at' THEN
            PERFORM public.fn_alcada_audita(NEW.tenant_id, 'approval_rules', NEW.id, 'UPDATE',
                'Regra de alçada alterada: de [' || public.fn_alcada_resumo_regra(OLD) || '] para ['
                || public.fn_alcada_resumo_regra(NEW) || ']'
                || CASE WHEN NEW.approvers IS DISTINCT FROM OLD.approvers THEN '; aprovadores alterados' ELSE '' END,
                to_jsonb(OLD), to_jsonb(NEW));
        END IF;
    ELSE
        PERFORM public.fn_alcada_audita(OLD.tenant_id, 'approval_rules', OLD.id, 'DELETE',
            'Regra de alçada apagada: ' || public.fn_alcada_resumo_regra(OLD), to_jsonb(OLD), NULL);
    END IF;
    RETURN NULL;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_approval_rules_audita() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_approval_rules_audita ON public.approval_rules;
CREATE TRIGGER trg_approval_rules_audita
    AFTER INSERT OR UPDATE OR DELETE ON public.approval_rules
    FOR EACH ROW EXECUTE FUNCTION public.fn_approval_rules_audita();

-- o limite de nota sem pedido (tenants.settings) também deixa rastro
CREATE OR REPLACE FUNCTION public.salvar_compras_nota_sem_pedido_ate(p_tenant_id uuid, p_valor numeric)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_antes numeric;
BEGIN
    IF NOT (
        auth_helpers.suporte_sessao_vigente(p_tenant_id)
        OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write'))
    ) THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar as regras de compra.' USING ERRCODE = '42501';
    END IF;
    IF p_valor IS NOT NULL AND p_valor < 0 THEN
        RAISE EXCEPTION 'O valor limite não pode ser negativo.';
    END IF;
    SELECT nullif(btrim(coalesce(t.settings ->> 'compras_nota_sem_pedido_ate', '')), '')::numeric
      INTO v_antes FROM public.tenants t WHERE t.id = p_tenant_id;
    UPDATE public.tenants
       SET settings = CASE WHEN p_valor IS NULL
                           THEN coalesce(settings, '{}'::jsonb) - 'compras_nota_sem_pedido_ate'
                           ELSE jsonb_set(coalesce(settings, '{}'::jsonb), '{compras_nota_sem_pedido_ate}', to_jsonb(p_valor), true) END
     WHERE id = p_tenant_id;
    IF v_antes IS DISTINCT FROM p_valor THEN
        PERFORM public.fn_alcada_audita(p_tenant_id, 'compras_nota_sem_pedido_ate', p_tenant_id, 'UPDATE',
            format('Limite de nota sem pedido alterado: de %s para %s',
                   coalesce('R$ ' || v_antes::text, 'sem limite'), coalesce('R$ ' || p_valor::text, 'sem limite')),
            jsonb_build_object('limite', v_antes), jsonb_build_object('limite', p_valor));
    END IF;
    RETURN p_valor;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.salvar_compras_nota_sem_pedido_ate(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_compras_nota_sem_pedido_ate(uuid, numeric) TO authenticated, service_role;

----------------------------------------------------------------------------------------------------------------
-- 2. Nota de entrada: o limite vale em qualquer caminho de gravação
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_notas_entrada_alcada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_limite numeric;
    v_status text;
BEGIN
    -- gatilho de integração/serviço (sem usuário) não passa por aqui
    IF auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    -- nota contra pedido: o pedido precisa estar liberado
    IF NEW.pedido_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.pedido_id IS DISTINCT FROM OLD.pedido_id) THEN
        SELECT p.status INTO v_status FROM public.pedidos_compra p
         WHERE p.id = NEW.pedido_id AND p.tenant_id = NEW.tenant_id;
        IF v_status = 'pending_approval' THEN
            RAISE EXCEPTION 'NOTA_SEM_PEDIDO: o pedido ainda aguarda aprovação; a nota só entra depois da aprovação.';
        END IF;
        RETURN NEW;
    END IF;

    -- nota avulsa (sem pedido): acima do limite do cliente só quem tem a ação aprovar em compras
    -- (ou em compras de animais, que grava a própria nota)
    IF NEW.pedido_id IS NULL
       AND (TG_OP = 'INSERT' OR NEW.valor_total IS DISTINCT FROM OLD.valor_total OR OLD.pedido_id IS NOT NULL) THEN
        v_limite := nullif(btrim(coalesce((SELECT t.settings ->> 'compras_nota_sem_pedido_ate'
                                             FROM public.tenants t WHERE t.id = NEW.tenant_id), '')), '')::numeric;
        IF v_limite IS NOT NULL AND coalesce(NEW.valor_total, 0) > v_limite
           AND NOT public.fn_pode_modulo('compras', 'approve')
           AND NOT public.fn_pode_modulo('bovinocultura_compras', 'approve') THEN
            RAISE EXCEPTION 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.',
                replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',');
        END IF;
    END IF;
    RETURN NEW;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_notas_entrada_alcada() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notas_entrada_alcada ON public.notas_entrada;
CREATE TRIGGER trg_notas_entrada_alcada
    BEFORE INSERT OR UPDATE OF valor_total, pedido_id ON public.notas_entrada
    FOR EACH ROW EXECUTE FUNCTION public.fn_notas_entrada_alcada();

----------------------------------------------------------------------------------------------------------------
-- 3. Pendências de aprovação para quem aprova + escalonamento pelo SLA
----------------------------------------------------------------------------------------------------------------
-- Devolve o que o usuário pode decidir agora (papel 'aprovador') e, para quem administra a empresa, o que
-- passou do SLA da etapa sem decisão (papel 'escalonada'). Não decide nada: só lê, com as mesmas regras da
-- aprovacao_decidir (ação aprovar do módulo, aprovador da etapa, quem lançou não aprova, quem já aprovou não repete).
CREATE OR REPLACE FUNCTION public.aprovacao_pendencias()
 RETURNS TABLE (queue_id uuid, tipo text, valor numeric, descricao text, etapa integer, total_etapas integer,
                desde timestamptz, sla_horas integer, prazo_ate timestamptz, vencida boolean, papel text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_uid    uuid := auth.uid();
    v_tenant uuid;
    v_email  text := lower(coalesce(auth.jwt() ->> 'email', ''));
    v_unico  boolean;
    v_admin  boolean;
    q        public.approval_queue%ROWTYPE;
    r        public.approval_rules;
    v_perm   text;
    v_ap     jsonb;
    v_prof   text;
    v_pode   boolean;
    v_desde  timestamptz;
    v_sla    integer;
    v_prazo  timestamptz;
BEGIN
    IF v_uid IS NULL THEN
        RETURN;
    END IF;
    SELECT p.tenant_id INTO v_tenant FROM public.profiles p WHERE p.id = v_uid;
    IF v_tenant IS NULL THEN
        RETURN;
    END IF;
    SELECT count(*) <= 1 INTO v_unico FROM public.profiles WHERE tenant_id = v_tenant;
    v_admin := public.fn_pode_modulo('admin_config', 'write');

    FOR q IN SELECT * FROM public.approval_queue a
              WHERE a.tenant_id = v_tenant AND lower(coalesce(a.status, '')) = 'pending'
              ORDER BY a.created_at LOOP
        r := NULL;
        IF q.rule_id IS NOT NULL THEN
            SELECT a.* INTO r FROM public.approval_rules a WHERE a.id = q.rule_id AND a.tenant_id = q.tenant_id;
        END IF;
        IF r.id IS NULL THEN
            r := public.fn_alcada_regra(q.tenant_id, q.type, q.amount);
        END IF;

        -- aprovador e SLA da etapa atual
        v_ap := NULL; v_prof := NULL; v_sla := NULL;
        IF r.id IS NOT NULL AND jsonb_typeof(r.approvers) = 'array' THEN
            SELECT e INTO v_ap FROM jsonb_array_elements(r.approvers) e
             WHERE nullif(e ->> 'level', '')::int = coalesce(q.current_stage, 1) LIMIT 1;
            v_prof := nullif(btrim(coalesce(v_ap ->> 'profile', '')), '');
            v_sla  := CASE WHEN coalesce(v_ap ->> 'slaHours', '') ~ '^[0-9]+$' THEN (v_ap ->> 'slaHours')::int END;
            IF v_sla = 0 THEN v_sla := NULL; END IF;
        END IF;

        -- início da etapa: última decisão desta rodada; sem decisão, a entrada (ou a volta) na fila
        SELECT max(d.decided_at) INTO v_desde FROM public.approval_decisions d
         WHERE d.queue_id = q.id AND d.ciclo = q.ciclo;
        v_desde := coalesce(v_desde, CASE WHEN coalesce(q.ciclo, 1) > 1 THEN q.updated_at ELSE q.created_at END,
                            q.created_at);
        v_prazo := CASE WHEN v_sla IS NOT NULL THEN v_desde + make_interval(hours => v_sla) END;

        -- posso decidir agora?
        v_perm := public.fn_aprovacao_modulo_perm(q.type);
        v_pode := public.fn_pode_modulo(v_perm, CASE WHEN v_perm = 'admin_config' THEN 'write' ELSE 'approve' END);
        IF v_pode AND NOT (coalesce(r.permite_autoaprovacao, false) OR v_unico) THEN
            IF (q.solicitante_id IS NOT NULL AND q.solicitante_id = v_uid)
               OR (q.solicitante_id IS NULL AND v_email <> '' AND lower(coalesce(q.requester, '')) = v_email) THEN
                v_pode := false;
            END IF;
        END IF;
        IF v_pode AND NOT v_unico AND EXISTS (SELECT 1 FROM public.approval_decisions d
                                               WHERE d.queue_id = q.id AND d.ciclo = q.ciclo
                                                 AND d.decision = 'approved' AND d.decided_by = v_uid) THEN
            v_pode := false;
        END IF;
        IF v_pode AND v_prof LIKE 'user\_%' THEN
            v_pode := substr(v_prof, 6) = v_uid::text;
        ELSIF v_pode AND v_prof LIKE 'cargo\_%' THEN
            v_pode := EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.cargo_id::text = substr(v_prof, 7));
        END IF;

        queue_id := q.id; tipo := q.type; valor := q.amount; descricao := q.description;
        etapa := coalesce(q.current_stage, 1); total_etapas := coalesce(q.total_stages, 1);
        desde := v_desde; sla_horas := v_sla; prazo_ate := v_prazo;
        vencida := v_prazo IS NOT NULL AND v_prazo < now();
        IF v_pode THEN
            papel := 'aprovador';
            RETURN NEXT;
        ELSIF v_admin AND vencida THEN
            papel := 'escalonada';
            RETURN NEXT;
        END IF;
    END LOOP;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.aprovacao_pendencias() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.aprovacao_pendencias() TO authenticated, service_role;
