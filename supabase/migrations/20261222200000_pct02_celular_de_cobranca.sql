-- PCT-02 · celular de cobrança. O Asaas recusa estorno quando o cliente não tem celular válido; o cadastro passa a
-- guardar o celular (opcional) em settings.cobranca.celular. Vem dentro de p_endereco (chave "celular") para não mudar
-- a assinatura da função: com a função antiga o celular é só ignorado. Definição viva, só estas mudanças.

CREATE OR REPLACE FUNCTION public.tenant_atualizar_dados_cobranca(p_document text, p_razao_social text DEFAULT NULL::text, p_email text DEFAULT NULL::text, p_endereco jsonb DEFAULT NULL::jsonb, p_tenant uuid DEFAULT NULL::uuid)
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
  v_cel    text := regexp_replace(COALESCE(p_endereco ->> 'celular', ''), '\D', '', 'g');
  v_ender  jsonb := p_endereco - 'celular';
  v_cep    text;
  v_uf     text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  -- Quem é SAAS_ADMIN pode informar o tenant; os demais só alteram o próprio.
  IF p_tenant IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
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

  IF v_cel LIKE '55%' AND length(v_cel) > 11 THEN
    v_cel := substr(v_cel, 3);
  END IF;
  IF v_cel <> '' AND v_cel !~ '^[1-9][0-9]9[0-9]{8}$' THEN
    RAISE EXCEPTION 'Informe o celular com DDD (11 dígitos).';
  END IF;

  IF v_ender IS NOT NULL AND v_ender <> '{}'::jsonb THEN
    v_cep := regexp_replace(COALESCE(v_ender ->> 'cep', ''), '\D', '', 'g');
    v_uf  := upper(btrim(COALESCE(v_ender ->> 'uf', '')));
    IF length(v_cep) <> 8 OR v_uf !~ '^[A-Z]{2}$'
       OR NULLIF(btrim(COALESCE(v_ender ->> 'rua', '')), '') IS NULL
       OR NULLIF(btrim(COALESCE(v_ender ->> 'numero', '')), '') IS NULL
       OR NULLIF(btrim(COALESCE(v_ender ->> 'bairro', '')), '') IS NULL
       OR NULLIF(btrim(COALESCE(v_ender ->> 'cidade', '')), '') IS NULL THEN
      RAISE EXCEPTION 'Endereço incompleto: informe CEP, rua, número, bairro, cidade e UF.';
    END IF;
    v_end := jsonb_build_object(
      'cep', v_cep, 'rua', left(btrim(v_ender ->> 'rua'), 80), 'numero', left(btrim(v_ender ->> 'numero'), 10),
      'bairro', left(btrim(v_ender ->> 'bairro'), 60), 'cidade', left(btrim(v_ender ->> 'cidade'), 60), 'uf', v_uf);
  END IF;

  UPDATE public.tenants
     SET document = v_doc,
         email = COALESCE(v_email, email),
         settings = jsonb_set(COALESCE(settings, '{}'::jsonb), '{cobranca}',
                              jsonb_strip_nulls(jsonb_build_object('razao_social', v_razao, 'endereco', v_end, 'celular', NULLIF(v_cel, ''))), true),
         updated_at = now()
   WHERE id = v_tenant;

  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('DADOS_COBRANCA_ATUALIZADOS', v_tenant,
          jsonb_build_object('documento_final', right(v_doc, 2), 'tipo', CASE WHEN length(v_doc) = 14 THEN 'CNPJ' ELSE 'CPF' END,
                             'com_endereco', v_end IS NOT NULL, 'com_celular', v_cel <> '', 'com_email', v_email IS NOT NULL));

  RETURN jsonb_build_object('document', v_doc, 'email', COALESCE(v_email, (SELECT email FROM public.tenants WHERE id = v_tenant)),
                            'razao_social', v_razao, 'endereco', v_end, 'celular', NULLIF(v_cel, ''));
END;
$function$;

CREATE OR REPLACE FUNCTION public.tenant_agendar_exclusao(p_nome text, p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  t        public.tenants%ROWTYPE;
  v_quando timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
  IF v_tenant IS NULL THEN
    RAISE EXCEPTION 'Organização não encontrada.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para encerrar a conta.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO t FROM public.tenants WHERE id = v_tenant FOR UPDATE;
  IF COALESCE(t.is_demo, false) OR COALESCE(t.is_template, false) THEN
    RAISE EXCEPTION 'Esta organização não pode ser encerrada por aqui.' USING ERRCODE = '42501';
  END IF;
  IF t.status <> 'cancelado' THEN
    RAISE EXCEPTION 'Cancele a assinatura e espere o fim do período pago antes de encerrar a conta.' USING ERRCODE = '22023';
  END IF;
  IF lower(btrim(COALESCE(p_nome, ''))) <> lower(btrim(COALESCE(t.nome, ''))) OR btrim(COALESCE(p_nome, '')) = '' THEN
    RAISE EXCEPTION 'O nome digitado não confere com o nome da empresa.' USING ERRCODE = '22023';
  END IF;

  IF t.exclusao_agendada_para IS NOT NULL THEN
    RETURN jsonb_build_object('exclusao_agendada_para', t.exclusao_agendada_para, 'ja_agendada', true);
  END IF;
  v_quando := now() + interval '30 days';
  UPDATE public.tenants SET exclusao_agendada_para = v_quando WHERE id = v_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUSAO_AGENDADA', v_tenant,
          jsonb_build_object('usuario', auth.uid(), 'exclusao_agendada_para', v_quando));
  RETURN jsonb_build_object('exclusao_agendada_para', v_quando, 'ja_agendada', false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.tenant_cancelar_exclusao(p_tenant uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid;
  v_antes  timestamptz;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Faça login para continuar.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant) THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  v_tenant := COALESCE(p_tenant, auth_helpers.get_tenant_efetivo());
  IF v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_billing', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para esta organização.' USING ERRCODE = '42501';
  END IF;
  SELECT exclusao_agendada_para INTO v_antes FROM public.tenants WHERE id = v_tenant FOR UPDATE;
  IF v_antes IS NULL THEN
    RETURN jsonb_build_object('cancelada', false);
  END IF;
  UPDATE public.tenants SET exclusao_agendada_para = NULL WHERE id = v_tenant;
  INSERT INTO public.saas_audit_logs (action_type, target_tenant_id, details)
  VALUES ('TENANT_EXCLUSAO_CANCELADA', v_tenant, jsonb_build_object('usuario', auth.uid(), 'estava_para', v_antes));
  RETURN jsonb_build_object('cancelada', true);
END;
$function$;

