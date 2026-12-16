-- PCT-32 SAN-12 / REP-21: cadastro de responsáveis técnicos (médico-veterinário) do cliente e revisão técnica de modelos
-- de protocolo por cliente. O conteúdo clínico dos modelos NÃO é alterado: o modelo "em revisão técnica" (J-Synch) só
-- deixa de exibir o selo, para ESTE cliente, quando um responsável técnico cadastrado registra a revisão.
-- Tabelas novas só por RPC (SELECT por tenant; escrita só pelas funções abaixo). Aplicar com db query --linked (nunca db push).
CREATE TABLE IF NOT EXISTS public.responsaveis_tecnicos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    nome text NOT NULL CHECK (length(btrim(nome)) > 0),
    registro_profissional text,          -- CRMV-UF nº
    ativo boolean NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz
);
CREATE INDEX IF NOT EXISTS idx_responsaveis_tecnicos_tenant ON public.responsaveis_tecnicos (tenant_id) WHERE deleted_at IS NULL;

CREATE TABLE IF NOT EXISTS public.protocolo_template_revisoes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    template_id uuid NOT NULL REFERENCES public.protocolo_templates(id),
    responsavel_id uuid NOT NULL REFERENCES public.responsaveis_tecnicos(id),
    revisado_em date NOT NULL DEFAULT current_date,
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (tenant_id, template_id)
);

DO $rls$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['responsaveis_tecnicos', 'protocolo_template_revisoes'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
    EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select', t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin())', t || '_select', t);
    EXECUTE format('DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.%I', t);
    EXECUTE format('CREATE POLICY suporte_restringe_super_admin ON public.%I AS RESTRICTIVE FOR ALL TO authenticated
        USING (NOT (SELECT auth_helpers.is_saas_admin())
               OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
               OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
        WITH CHECK (NOT (SELECT auth_helpers.is_saas_admin())
               OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
               OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))', t);
  END LOOP;
END $rls$;

CREATE OR REPLACE FUNCTION public.responsavel_tecnico_salvar(p_id uuid, p_nome text, p_registro text, p_ativo boolean DEFAULT true)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_id uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cadastrar responsáveis técnicos.' USING ERRCODE = '42501';
    END IF;
    IF btrim(COALESCE(p_nome, '')) = '' THEN
        RAISE EXCEPTION 'Informe o nome do responsável técnico.' USING ERRCODE = '22023';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO public.responsaveis_tecnicos (tenant_id, nome, registro_profissional, ativo)
        VALUES (v_tenant, btrim(p_nome), NULLIF(btrim(COALESCE(p_registro, '')), ''), COALESCE(p_ativo, true))
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.responsaveis_tecnicos
           SET nome = btrim(p_nome), registro_profissional = NULLIF(btrim(COALESCE(p_registro, '')), ''), ativo = COALESCE(p_ativo, true)
         WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
        RETURNING id INTO v_id;
        IF v_id IS NULL THEN
            RAISE EXCEPTION 'Responsável técnico não encontrado.' USING ERRCODE = '23503';
        END IF;
    END IF;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.protocolo_template_revisar(p_template_id uuid, p_responsavel_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar revisão técnica de modelos.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.protocolo_templates WHERE id = p_template_id AND revisao_tecnica) THEN
        RAISE EXCEPTION 'Este modelo não está em revisão técnica.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.responsaveis_tecnicos WHERE id = p_responsavel_id AND tenant_id = v_tenant AND ativo AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Cadastre um responsável técnico ativo antes de registrar a revisão.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.protocolo_template_revisoes (tenant_id, template_id, responsavel_id)
    VALUES (v_tenant, p_template_id, p_responsavel_id)
    ON CONFLICT (tenant_id, template_id) DO UPDATE SET responsavel_id = EXCLUDED.responsavel_id, revisado_em = current_date;
END;
$function$;

REVOKE ALL ON FUNCTION public.responsavel_tecnico_salvar(uuid, text, text, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.protocolo_template_revisar(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.responsavel_tecnico_salvar(uuid, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.protocolo_template_revisar(uuid, uuid) TO authenticated;
