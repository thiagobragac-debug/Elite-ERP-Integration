-- =============================================================================
-- 1. register_new_tenant: o plano inicial é SEMPRE o trial.
--    Antes, p_plano (vindo de `?plan=` na URL de cadastro) era gravado em
--    tenants.plano sem validação: bastava abrir /cadastro?plan=Plano%20Arroba para
--    nascer em plano pago sem pagar. Agora o plano pedido só vira PREFERÊNCIA
--    (tenants.settings.plano_preferido), e só se existir em saas_plans e for público.
-- 2. Trigger que impede ligar linha de um tenant a animal de OUTRO tenant em
--    pesagens / sanidade_animais / nutricao_animais (as policies só checavam o
--    tenant da própria linha, não o do animal_id).
-- IDEMPOTENTE. NUNCA aplicar com `supabase db push`.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.register_new_tenant(
    p_user_id uuid, p_email text, p_full_name text, p_company_name text,
    p_plano text DEFAULT 'Plano Prenhez (Trial 14 Dias)'::text,
    p_document text DEFAULT NULL::text, p_telefone text DEFAULT NULL::text,
    p_cidade text DEFAULT NULL::text, p_estado text DEFAULT NULL::text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant_id uuid;
    v_unidade_id uuid;
    v_fazenda_id uuid;
    v_clean_doc text;
    v_is_cnpj boolean;
    v_email_auth text;
    v_tenant_atual uuid;
    v_trial constant text := 'Plano Prenhez (Trial 14 Dias)';
    v_preferido text;
BEGIN
    SELECT u.email INTO v_email_auth FROM auth.users u WHERE u.id = p_user_id;
    IF NOT FOUND OR lower(coalesce(v_email_auth, '')) IS DISTINCT FROM lower(coalesce(p_email, '')) THEN
        RAISE EXCEPTION 'Cadastro inválido.' USING ERRCODE = '42501';
    END IF;
    SELECT p.tenant_id INTO v_tenant_atual FROM public.profiles p WHERE p.id = p_user_id;
    IF v_tenant_atual IS NOT NULL THEN
        RAISE EXCEPTION 'Este usuário já pertence a uma empresa.' USING ERRCODE = '42501';
    END IF;

    -- Plano pedido: só como preferência, e só se for um plano público e pago existente.
    SELECT sp.name INTO v_preferido
    FROM public.saas_plans sp
    WHERE sp.name = p_plano AND coalesce(sp.is_public, false) AND coalesce(sp.price, 0) > 0
    LIMIT 1;

    INSERT INTO public.tenants (nome, status, plano, settings)
    VALUES (
        p_company_name, 'ativo', v_trial,
        CASE WHEN v_preferido IS NOT NULL
             THEN jsonb_build_object('plano_preferido', v_preferido)
             ELSE '{}'::jsonb END
    )
    RETURNING id INTO v_tenant_id;

    v_clean_doc := regexp_replace(COALESCE(p_document, ''), '\D', '', 'g');
    v_is_cnpj := length(v_clean_doc) = 14;

    INSERT INTO public.unidades (
      tenant_id, nome, tipo, razao_social, documento, cnpj, telefone, cidade, estado
    )
    VALUES (
      v_tenant_id, p_company_name, 'MATRIZ', p_company_name, p_document,
      CASE WHEN v_is_cnpj THEN p_document ELSE NULL END, p_telefone, p_cidade, p_estado
    )
    RETURNING id INTO v_unidade_id;

    INSERT INTO public.fazendas (tenant_id, unidade_id, nome, area_total, area_ha, peso_abate_kg)
    VALUES (v_tenant_id, v_unidade_id, 'Fazenda Principal', 0, 0, 450)
    RETURNING id INTO v_fazenda_id;

    INSERT INTO public.profiles (id, tenant_id, role, full_name, email, fazendas_permitidas)
    VALUES (p_user_id, v_tenant_id, 'ADMIN', p_full_name, p_email, ARRAY[v_fazenda_id])
    ON CONFLICT (id) DO UPDATE
    SET tenant_id = EXCLUDED.tenant_id,
        role = EXCLUDED.role,
        full_name = EXCLUDED.full_name,
        email = EXCLUDED.email,
        fazendas_permitidas = EXCLUDED.fazendas_permitidas;
END;
$function$;

-- ── Tenant do animal_id ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_valida_tenant_do_animal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.animal_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.animais a
        WHERE a.id = NEW.animal_id AND a.tenant_id = NEW.tenant_id
    ) THEN
        RAISE EXCEPTION 'Animal não pertence ao mesmo tenant do registro.' USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$function$;

DO $$
DECLARE t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['pesagens', 'sanidade_animais', 'nutricao_animais'] LOOP
        EXECUTE format('DROP TRIGGER IF EXISTS trg_valida_tenant_animal ON public.%I', t);
        EXECUTE format(
            'CREATE TRIGGER trg_valida_tenant_animal BEFORE INSERT OR UPDATE OF animal_id, tenant_id ON public.%I
             FOR EACH ROW EXECUTE FUNCTION public.fn_valida_tenant_do_animal()', t);
    END LOOP;
END $$;
