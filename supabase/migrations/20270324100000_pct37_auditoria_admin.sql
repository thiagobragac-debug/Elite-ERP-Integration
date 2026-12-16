-- PCT-37 / ADM-08: a auditoria passa a cobrir os atos administrativos e deixa de aceitar linha forjada.
--  1. gatilho tr_audit_elite nas 12 tabelas de administração (certificados sem pfx/senha; perfis sem settings)
--  2. insert direto em audit_logs só para o dono do SaaS; o app grava pela RPC registrar_auditoria (carimba usuário, e-mail e tenant)
--  3. ninguém apaga linha de auditoria (nem o dono do SaaS): limpeza só por tarefa de retenção (postgres)
-- Parte da definição VIVA de process_audit_log (SAAS-12: marca "[suporte]"); a nova função não lê NEW.id direto
-- (tenant_security_settings não tem id).

CREATE OR REPLACE FUNCTION public.process_audit_log_admin()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_old   jsonb := CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) END;
    v_new   jsonb := CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) END;
    v_src   jsonb;
    v_id    uuid;
    v_tenant uuid;
    v_ident text;
    v_desc  text;
BEGIN
    -- segredos e dados pessoais fora do rastro
    IF TG_TABLE_NAME = 'certificados_digitais' THEN
        v_old := v_old - 'pfx_base64' - 'senha' - 'senha_cifrada';
        v_new := v_new - 'pfx_base64' - 'senha' - 'senha_cifrada';
    ELSIF TG_TABLE_NAME = 'profiles' THEN
        v_old := v_old - 'settings';
        v_new := v_new - 'settings';
    END IF;

    -- atualização que não mexeu em nada que vale registrar
    IF TG_OP = 'UPDATE' AND v_old = v_new THEN
        RETURN NULL;
    END IF;

    v_src := COALESCE(v_new, v_old);
    v_tenant := NULLIF(v_src ->> 'tenant_id', '')::uuid;
    v_id := COALESCE(NULLIF(v_src ->> 'id', '')::uuid, v_tenant);
    v_ident := COALESCE(v_src ->> 'nome', v_src ->> 'full_name', v_src ->> 'titular',
                        v_src ->> 'condition_label', v_src ->> 'descricao', v_src ->> 'id', v_src ->> 'tenant_id');
    v_desc := CASE TG_OP
        WHEN 'INSERT' THEN 'Novo registro: '
        WHEN 'UPDATE' THEN 'Atualização: '
        ELSE 'Exclusão: ' END || TG_TABLE_NAME || ' ' || COALESCE(v_ident, '');

    IF COALESCE(auth_helpers.is_saas_admin(), false) THEN
        v_desc := '[suporte] ' || v_desc;
    END IF;

    INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id,
                                   table_name, record_id, description, old_data, new_data, created_at)
    VALUES (v_tenant, auth.uid(), auth.jwt() ->> 'email', TG_OP, TG_TABLE_NAME, v_id,
            TG_TABLE_NAME, v_id, v_desc, v_old, v_new, now());
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.process_audit_log_admin() FROM PUBLIC, anon, authenticated;

DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['perfis_usuario', 'fazendas', 'unidades', 'approval_rules', 'approval_queue',
                             'periodos_contabeis', 'tenant_security_settings', 'certificados_digitais',
                             'contas_bancarias', 'cargos', 'categorias_sistema']
    LOOP
        IF to_regclass('public.' || t) IS NOT NULL THEN
            EXECUTE format('DROP TRIGGER IF EXISTS tr_audit_elite ON public.%I', t);
            EXECUTE format('CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.%I
                            FOR EACH ROW EXECUTE FUNCTION public.process_audit_log_admin()', t);
        END IF;
    END LOOP;
    -- perfis de usuário: só o que muda o acesso (login e foto não geram linha)
    DROP TRIGGER IF EXISTS tr_audit_elite ON public.profiles;
    CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE OF role, perfil_id, cargo_id, fazendas_permitidas, tenant_id
        ON public.profiles FOR EACH ROW EXECUTE FUNCTION public.process_audit_log_admin();
END $$;

-- Gravação pelo app: o servidor carimba quem fez e em qual organização.
CREATE OR REPLACE FUNCTION public.registrar_auditoria(
    p_action text, p_entity text, p_entity_id uuid DEFAULT NULL, p_description text DEFAULT NULL,
    p_old jsonb DEFAULT NULL, p_new jsonb DEFAULT NULL)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF COALESCE(btrim(p_action), '') = '' OR COALESCE(btrim(p_entity), '') = '' THEN
        RAISE EXCEPTION 'Informe a ação e a entidade.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.audit_logs (tenant_id, user_id, user_email, action, entity, entity_id,
                                   table_name, record_id, description, old_data, new_data, created_at)
    VALUES (v_tenant, auth.uid(), auth.jwt() ->> 'email', left(upper(btrim(p_action)), 40),
            left(btrim(p_entity), 80), p_entity_id, left(btrim(p_entity), 80), p_entity_id,
            CASE WHEN COALESCE(auth_helpers.is_saas_admin(), false)
                 THEN '[suporte] ' || left(COALESCE(p_description, ''), 480)
                 ELSE left(COALESCE(p_description, ''), 500) END,
            p_old, p_new, now());
END;
$function$;
REVOKE ALL ON FUNCTION public.registrar_auditoria(text, text, uuid, text, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_auditoria(text, text, uuid, text, jsonb, jsonb) TO authenticated;

-- Insert direto: só o dono do SaaS; ninguém apaga.
DROP POLICY IF EXISTS audit_logs_insert ON public.audit_logs;
CREATE POLICY audit_logs_insert ON public.audit_logs FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS audit_logs_delete ON public.audit_logs;
REVOKE DELETE, TRUNCATE ON public.audit_logs FROM authenticated, anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.audit_logs FROM anon;
