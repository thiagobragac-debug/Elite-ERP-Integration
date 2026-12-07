-- =============================================================================
-- Limites comerciais passam a valer NO SERVIDOR (antes só o navegador cuidava).
--
-- 1. Animais: enforce_tenant_animal_limit passa a somar os add-ons ativos
--    (saas_tenant_addons -> saas_addons.metadata.animals). Antes quem comprava um
--    add-on de animais continuava barrado pelo limite base do plano.
-- 2. Fazendas (farms_limit) e usuários (users_limit + add-ons metadata.users):
--    triggers novos em fazendas e profiles. 0 = ilimitado. Plano sem linha em
--    saas_plans (ex.: "enterprise") e o plano interno "Porteira Aberta" não têm
--    limite. Só barram INSERT novo: tenants que já estouraram não são afetados.
-- 3. Trial expirado: fn_pode_modulo passa a negar write/delete/approve (leitura
--    continua) para tenant em "Trial" com 14 dias ou mais, exceto SAAS_ADMIN e os
--    módulos admin_* (gestão de usuários/config seguem acessíveis). Mesma regra de
--    14 dias do TenantContext. O plano interno "Porteira Aberta" nunca expira.
--
-- IDEMPOTENTE. NUNCA aplicar com `supabase db push`.
-- =============================================================================

-- ── helper: add-ons ativos de um tenant somados por chave de metadata ──────────
CREATE OR REPLACE FUNCTION public.fn_addon_total(p_tenant uuid, p_chave text)
RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
    SELECT coalesce(sum(
             CASE WHEN (a.metadata ->> p_chave) ~ '^[0-9]+$' THEN (a.metadata ->> p_chave)::int ELSE 0 END
           ), 0)::int
    FROM saas_tenant_addons ta
    JOIN saas_addons a ON a.id = ta.addon_id
    WHERE ta.tenant_id = p_tenant AND ta.status = 'active';
$$;

-- ── 1. limite de animais com add-ons ─────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.enforce_tenant_animal_limit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_limit INT;
    v_count INT;
    v_plano_nome TEXT;
BEGIN
    SELECT plano INTO v_plano_nome FROM public.tenants WHERE id = NEW.tenant_id;
    IF v_plano_nome IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT animals_limit INTO v_limit FROM public.saas_plans WHERE name = v_plano_nome LIMIT 1;
    v_limit := COALESCE(v_limit, 0);

    -- 0 = ilimitado (trial/demo/plano admin/sem plano cadastrado).
    IF v_limit > 0 THEN
        v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'animals');
        SELECT count(id) INTO v_count FROM public.animais
        WHERE tenant_id = NEW.tenant_id AND deleted_at IS NULL;
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Limite de % animais atingido para o plano %. Contrate um add-on ou mude de plano.', v_limit, v_plano_nome;
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

-- ── 2. limite de fazendas e de usuários ──────────────────────────────────────
CREATE OR REPLACE FUNCTION public.enforce_tenant_farm_limit()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT farms_limit INTO v_limit FROM saas_plans WHERE name = v_plano LIMIT 1;
    IF coalesce(v_limit, 0) > 0 THEN
        SELECT count(*) INTO v_count FROM fazendas WHERE tenant_id = NEW.tenant_id;
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Limite de % fazenda(s) atingido para o plano %.', v_limit, v_plano;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.enforce_tenant_user_limit()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_plano text; v_limit int; v_count int;
BEGIN
    IF NEW.tenant_id IS NULL OR upper(coalesce(NEW.role::text, '')) = 'SAAS_ADMIN' THEN RETURN NEW; END IF;
    IF TG_OP = 'UPDATE' AND OLD.tenant_id IS NOT DISTINCT FROM NEW.tenant_id THEN RETURN NEW; END IF;
    SELECT plano INTO v_plano FROM tenants WHERE id = NEW.tenant_id;
    IF v_plano IS NULL OR v_plano ILIKE '%porteira%' THEN RETURN NEW; END IF;
    SELECT users_limit INTO v_limit FROM saas_plans WHERE name = v_plano LIMIT 1;
    IF coalesce(v_limit, 0) > 0 THEN
        v_limit := v_limit + public.fn_addon_total(NEW.tenant_id, 'users');
        SELECT count(*) INTO v_count FROM profiles
        WHERE tenant_id = NEW.tenant_id AND upper(coalesce(role::text, '')) <> 'SAAS_ADMIN' AND id <> NEW.id;
        IF v_count >= v_limit THEN
            RAISE EXCEPTION 'Limite de % usuário(s) atingido para o plano %. Contrate um add-on ou mude de plano.', v_limit, v_plano;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_enforce_farm_limit ON public.fazendas;
CREATE TRIGGER trg_enforce_farm_limit BEFORE INSERT ON public.fazendas
    FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_farm_limit();

DROP TRIGGER IF EXISTS trg_enforce_user_limit ON public.profiles;
CREATE TRIGGER trg_enforce_user_limit BEFORE INSERT OR UPDATE OF tenant_id ON public.profiles
    FOR EACH ROW EXECUTE FUNCTION public.enforce_tenant_user_limit();

-- ── 3. trial expirado: só leitura ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_pode_modulo(p_modulo text, p_acao text)
RETURNS boolean
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_role      TEXT;
    v_perfil    UUID;
    v_tenant    UUID;
    v_perm      JSONB;
    v_mod       TEXT := lower(p_modulo);
    v_pai       TEXT := split_part(lower(p_modulo), '_', 1);
    v_acao      TEXT := lower(p_acao);
    v_acoes     JSONB;
    v_plano     TEXT;
    v_criado    TIMESTAMPTZ;
BEGIN
    SELECT p.role::TEXT, p.perfil_id, p.tenant_id INTO v_role, v_perfil, v_tenant
      FROM profiles p WHERE p.id = auth.uid();
    IF NOT FOUND THEN RETURN FALSE; END IF;

    IF upper(v_role) = 'SAAS_ADMIN' THEN RETURN TRUE; END IF;

    -- Trial vencido (14 dias, igual ao navegador): só leitura. admin_* segue liberado.
    IF v_acao <> 'read' AND v_mod NOT LIKE 'admin\_%' AND v_tenant IS NOT NULL THEN
        SELECT t.plano, t.created_at INTO v_plano, v_criado FROM tenants t WHERE t.id = v_tenant;
        IF v_plano ILIKE '%trial%' AND v_plano NOT ILIKE '%porteira%'
           AND v_criado IS NOT NULL AND now() - v_criado >= interval '14 days' THEN
            RETURN FALSE;
        END IF;
    END IF;

    IF upper(v_role) IN ('ADMIN', 'ADMINISTRADOR') THEN RETURN TRUE; END IF;

    IF v_perfil IS NULL THEN RETURN FALSE; END IF;
    SELECT u.permissoes INTO v_perm FROM perfis_usuario u WHERE u.id = v_perfil AND u.tenant_id = v_tenant;
    IF v_perm IS NULL THEN RETURN FALSE; END IF;

    IF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
             WHERE lower(e.s) = v_mod OR lower(e.s) = 'all' OR lower(e.s) = v_pai
                OR lower(e.s) = v_mod || '_' || v_acao
        );
    END IF;

    IF jsonb_typeof(v_perm) = 'object' THEN
        SELECT kv.value INTO v_acoes
          FROM jsonb_each(v_perm) kv
         WHERE lower(kv.key) = v_mod
            OR lower(kv.key) = v_pai
            OR (v_pai = 'bovinocultura' AND lower(kv.key) = 'pecuaria')
         ORDER BY (lower(kv.key) = v_mod) DESC
         LIMIT 1;
        IF v_acoes IS NULL OR jsonb_typeof(v_acoes) <> 'array' THEN RETURN FALSE; END IF;
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_acoes) e(s) WHERE lower(e.s) = v_acao);
    END IF;

    RETURN FALSE;
END;
$function$;
