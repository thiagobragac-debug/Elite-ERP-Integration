-- PCT-02 · SAAS-14 — O cadastro passa a gravar os dados de cobrança e deixa de deixar pontas soltas.
--
-- Antes: a RPC aceitava documento/telefone/cidade/estado mas não gravava tenants.document nem tenants.email; as funções de cobrança
-- leem tenants.document e o Asaas recusa cobrança sem CPF/CNPJ válido (o Pix não saía). Agora:
--   1) fn_documento_valido: CPF e CNPJ com dígito verificador (mesma regra do navegador, agora também no servidor).
--   2) register_new_tenant: grava tenants.email e, quando o documento informado for válido, tenants.document; recusa WhatsApp e UF
--      malformados (o navegador já valida, o servidor também).
--   3) tenant_atualizar_dados_cobranca: o cliente (admin_billing/write) informa CPF/CNPJ, razão social, e-mail financeiro e endereço
--      em /admin/assinatura; validado no banco. É a forma de cumprir "exigir antes do primeiro checkout".
-- Idempotente: pode rodar de novo. Ordem: depois da 20261222140000.

-- 1) CPF e CNPJ com dígito verificador ──────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_documento_valido(p_doc text)
RETURNS boolean
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'public'
AS $function$
DECLARE
  d      text := regexp_replace(COALESCE(p_doc, ''), '\D', '', 'g');
  i      int;
  soma   int;
  dv     int;
  pesos1 int[] := ARRAY[5,4,3,2,9,8,7,6,5,4,3,2];
  pesos2 int[] := ARRAY[6,5,4,3,2,9,8,7,6,5,4,3,2];
BEGIN
  IF length(d) = 11 THEN
    IF d ~ '^(\d)\1{10}$' THEN RETURN false; END IF;
    FOR k IN 1..2 LOOP
      soma := 0;
      FOR i IN 1..(8 + k) LOOP
        soma := soma + substr(d, i, 1)::int * (10 + k - i);
      END LOOP;
      dv := (soma * 10) % 11;
      IF dv = 10 THEN dv := 0; END IF;
      IF dv <> substr(d, 9 + k, 1)::int THEN RETURN false; END IF;
    END LOOP;
    RETURN true;
  ELSIF length(d) = 14 THEN
    IF d ~ '^(\d)\1{13}$' THEN RETURN false; END IF;
    soma := 0;
    FOR i IN 1..12 LOOP soma := soma + substr(d, i, 1)::int * pesos1[i]; END LOOP;
    dv := soma % 11; dv := CASE WHEN dv < 2 THEN 0 ELSE 11 - dv END;
    IF dv <> substr(d, 13, 1)::int THEN RETURN false; END IF;
    soma := 0;
    FOR i IN 1..13 LOOP soma := soma + substr(d, i, 1)::int * pesos2[i]; END LOOP;
    dv := soma % 11; dv := CASE WHEN dv < 2 THEN 0 ELSE 11 - dv END;
    RETURN dv = substr(d, 14, 1)::int;
  END IF;
  RETURN false;
END;
$function$;

-- 3) Dados de cobrança do cliente ───────────────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.tenant_atualizar_dados_cobranca(
  p_document     text,
  p_razao_social text DEFAULT NULL,
  p_email        text DEFAULT NULL,
  p_endereco     jsonb DEFAULT NULL,
  p_tenant       uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_doc    text := regexp_replace(COALESCE(p_document, ''), '\D', '', 'g');
  v_email  text := NULLIF(lower(btrim(COALESCE(p_email, ''))), '');
  v_razao  text := NULLIF(btrim(COALESCE(p_razao_social, '')), '');
  v_end    jsonb := NULL;
  v_cep    text;
  v_uf     text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  -- Quem é SAAS_ADMIN pode informar o tenant; os demais só alteram o próprio.
  IF p_tenant IS NOT NULL AND p_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_auth_tenant());
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Organização não encontrada.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para alterar os dados de cobrança.' USING ERRCODE = '42501';
  END IF;

  IF NOT public.fn_documento_valido(v_doc) THEN
    RAISE EXCEPTION 'Informe um CPF ou CNPJ válido.';
  END IF;
  IF v_email IS NOT NULL AND v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN
    RAISE EXCEPTION 'Informe um e-mail financeiro válido.';
  END IF;
  IF v_razao IS NOT NULL AND length(v_razao) > 120 THEN
    RAISE EXCEPTION 'A razão social passa de 120 caracteres.';
  END IF;

  IF p_endereco IS NOT NULL AND p_endereco <> '{}'::jsonb THEN
    v_cep := regexp_replace(COALESCE(p_endereco ->> 'cep', ''), '\D', '', 'g');
    v_uf  := upper(btrim(COALESCE(p_endereco ->> 'uf', '')));
    IF length(v_cep) <> 8 OR v_uf !~ '^[A-Z]{2}$'
       OR NULLIF(btrim(COALESCE(p_endereco ->> 'rua', '')), '') IS NULL
       OR NULLIF(btrim(COALESCE(p_endereco ->> 'numero', '')), '') IS NULL
       OR NULLIF(btrim(COALESCE(p_endereco ->> 'bairro', '')), '') IS NULL
       OR NULLIF(btrim(COALESCE(p_endereco ->> 'cidade', '')), '') IS NULL THEN
      RAISE EXCEPTION 'Endereço incompleto: informe CEP, rua, número, bairro, cidade e UF.';
    END IF;
    v_end := jsonb_build_object(
      'cep', v_cep, 'rua', left(btrim(p_endereco ->> 'rua'), 80), 'numero', left(btrim(p_endereco ->> 'numero'), 10),
      'bairro', left(btrim(p_endereco ->> 'bairro'), 60), 'cidade', left(btrim(p_endereco ->> 'cidade'), 60), 'uf', v_uf);
  END IF;

  UPDATE public.tenants
     SET document = v_doc,
         email = COALESCE(v_email, email),
         settings = jsonb_set(COALESCE(settings, '{}'::jsonb), '{cobranca}',
                              jsonb_strip_nulls(jsonb_build_object('razao_social', v_razao, 'endereco', v_end)), true),
         updated_at = now()
   WHERE id = v_tenant;

  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('DADOS_COBRANCA_ATUALIZADOS', v_tenant,
          jsonb_build_object('documento_final', right(v_doc, 2), 'tipo', CASE WHEN length(v_doc) = 14 THEN 'CNPJ' ELSE 'CPF' END,
                             'com_endereco', v_end IS NOT NULL, 'com_email', v_email IS NOT NULL));

  RETURN jsonb_build_object('document', v_doc, 'email', COALESCE(v_email, (SELECT email FROM public.tenants WHERE id = v_tenant)),
                            'razao_social', v_razao, 'endereco', v_end);
END;
$function$;
REVOKE ALL ON FUNCTION public.tenant_atualizar_dados_cobranca(text, text, text, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.tenant_atualizar_dados_cobranca(text, text, text, jsonb, uuid) TO authenticated, service_role;

-- 2) Cadastro grava e-mail e documento e valida WhatsApp/UF (definição viva + o trecho do SAAS-14) ─────────────────────
-- ATENÇÃO: migrations que recriam register_new_tenant e rodarem depois desta desfazem o tratamento; reaplicar esta.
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
    v_trial constant text := 'Plano Prenhez (Trial 14 Dias)';
    v_preferido text;
    v_doc_ok text;      -- PCT-02 (SAAS-14)
BEGIN
    SELECT u.email INTO v_email_auth FROM auth.users u WHERE u.id = p_user_id;
    IF NOT FOUND OR lower(coalesce(v_email_auth, '')) IS DISTINCT FROM lower(coalesce(p_email, '')) THEN
        RAISE EXCEPTION 'Cadastro inválido.' USING ERRCODE = '42501';
    END IF;
    SELECT p.tenant_id INTO v_tenant_atual FROM public.profiles p WHERE p.id = p_user_id;
    IF v_tenant_atual IS NOT NULL THEN
        RAISE EXCEPTION 'Este usuário já pertence a uma empresa.' USING ERRCODE = '42501';
    END IF;

    -- PCT-02 (SAAS-14): o navegador valida, o servidor também (WhatsApp com DDD e UF de 2 letras).
    IF p_telefone IS NOT NULL AND btrim(p_telefone) <> '' AND length(regexp_replace(p_telefone, '\D', '', 'g')) NOT IN (10, 11) THEN
        RAISE EXCEPTION 'Informe o WhatsApp com DDD.' USING ERRCODE = '22023';
    END IF;
    IF p_estado IS NOT NULL AND btrim(p_estado) <> '' AND upper(btrim(p_estado)) !~ '^[A-Z]{2}$' THEN
        RAISE EXCEPTION 'Informe a UF com 2 letras.' USING ERRCODE = '22023';
    END IF;
    v_doc_ok := CASE WHEN public.fn_documento_valido(p_document) THEN regexp_replace(p_document, '\D', '', 'g') ELSE NULL END;

    -- Plano pedido: só como preferência, e só se for um plano público e pago existente.
    SELECT sp.name INTO v_preferido
    FROM public.saas_plans sp
    WHERE sp.name = p_plano AND coalesce(sp.is_public, false) AND coalesce(sp.price, 0) > 0
    LIMIT 1;

    INSERT INTO public.tenants (nome, status, plano, email, document, settings)
    VALUES (
        p_company_name, 'ativo', v_trial, lower(btrim(p_email)), v_doc_ok,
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
      CASE WHEN v_is_cnpj THEN p_document ELSE NULL END, p_telefone, p_cidade, upper(btrim(p_estado))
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
