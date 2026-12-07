-- =============================================================================
-- register_new_tenant: só para usuário recém-cadastrado, sem tenant  (2026-12-07)
--
-- Achado: a RPC é SECURITY DEFINER, executável por anon/authenticated/PUBLIC e
-- confia em p_user_id sem checar nada. O `ON CONFLICT (id) DO UPDATE` fazia
-- qualquer chamador (até sem login) mover o profile de QUALQUER usuário para um
-- tenant novo como ADMIN, apagando seu acesso ao tenant verdadeiro (sequestro/
-- bloqueio de conta) e ainda criava tenants à vontade.
--
-- Correção: só prossegue quando p_user_id existe em auth.users, o e-mail
-- informado é o do cadastro, e o profile ainda NÃO tem tenant (estado em que o
-- gatilho handle_new_user deixa o usuário recém-criado). Corpo e assinatura
-- iguais ao da função em produção.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE OR REPLACE FUNCTION public.register_new_tenant(p_user_id uuid, p_email text, p_full_name text, p_company_name text, p_plano text DEFAULT 'Plano Prenhez (Trial 14 Dias)'::text, p_document text DEFAULT NULL::text, p_telefone text DEFAULT NULL::text, p_cidade text DEFAULT NULL::text, p_estado text DEFAULT NULL::text)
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
BEGIN
    -- 0. Só usuário recém-cadastrado, com o e-mail do cadastro e sem tenant.
    SELECT u.email INTO v_email_auth FROM auth.users u WHERE u.id = p_user_id;
    IF NOT FOUND OR lower(coalesce(v_email_auth, '')) IS DISTINCT FROM lower(coalesce(p_email, '')) THEN
        RAISE EXCEPTION 'Cadastro inválido.' USING ERRCODE = '42501';
    END IF;
    SELECT p.tenant_id INTO v_tenant_atual FROM public.profiles p WHERE p.id = p_user_id;
    IF v_tenant_atual IS NOT NULL THEN
        RAISE EXCEPTION 'Este usuário já pertence a uma empresa.' USING ERRCODE = '42501';
    END IF;

    -- 1. Criar Tenant
    INSERT INTO public.tenants (nome, status, plano)
    VALUES (p_company_name, 'ativo', p_plano)
    RETURNING id INTO v_tenant_id;

    -- Clean document (only numbers)
    v_clean_doc := regexp_replace(COALESCE(p_document, ''), '\D', '', 'g');
    v_is_cnpj := length(v_clean_doc) = 14;

    -- 2. Criar Unidade (Empresa Matriz)
    INSERT INTO public.unidades (
      tenant_id, nome, tipo, razao_social, documento, cnpj, telefone, cidade, estado
    )
    VALUES (
      v_tenant_id, p_company_name, 'MATRIZ', p_company_name, p_document,
      CASE WHEN v_is_cnpj THEN p_document ELSE NULL END, p_telefone, p_cidade, p_estado
    )
    RETURNING id INTO v_unidade_id;

    -- 3. Criar Fazenda Principal
    INSERT INTO public.fazendas (tenant_id, unidade_id, nome, area_total, area_ha, peso_abate_kg)
    VALUES (v_tenant_id, v_unidade_id, 'Fazenda Principal', 0, 0, 450)
    RETURNING id INTO v_fazenda_id;

    -- 4. Upsert no Profile (vinculando tenant_id e fazenda permitida)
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
