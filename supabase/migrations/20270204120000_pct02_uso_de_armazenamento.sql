-- PCT-02 (encaminhado pelo PCT-12): get_tenant_storage_usage devolvia sempre 0.
-- SUM(metadata->>'size') soma texto, o que dá erro 42883, e o EXCEPTION WHEN OTHERS engolia o erro (e também o
-- "Acesso Negado") e devolvia 0. Agora o tamanho é convertido antes da soma e o erro aparece.
-- Parte da definição viva de 15/12/2026; guardas pct12-leitura e guarda-onda7 (sessão de suporte) mantidas.
CREATE OR REPLACE FUNCTION public.get_tenant_storage_usage(p_tenant_id uuid)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_total_bytes BIGINT;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('admin')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os dados da empresa.' USING ERRCODE = '42501'; END IF;
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    SELECT COALESCE(SUM((metadata->>'size')::bigint), 0)
      INTO v_total_bytes
      FROM storage.objects
     WHERE name LIKE p_tenant_id::text || '/%'
        OR metadata->>'tenant_id' = p_tenant_id::text;

    RETURN v_total_bytes;
END;
$function$;
