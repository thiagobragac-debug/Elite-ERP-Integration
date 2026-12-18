-- PCT-02 · achado menor: o ZIP da exportação de dados (bucket 'exports') contava na cota de armazenamento do cliente.
-- O arquivo é gerado pelo sistema, vale 24 h e é apagado em 2 dias (tenant-export); o cliente não deve "gastar" cota por pedir
-- os próprios dados (LGPD). Só muda o WHERE: tira o bucket 'exports' da soma. O resto da função fica igual à definição viva.

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.get_tenant_storage_usage(uuid)'::regprocedure)) IS DISTINCT FROM 'cba4e0556b6a434498e7a0e77e7eb88b' THEN
    RAISE EXCEPTION 'get_tenant_storage_usage mudou desde a leitura da definição viva (18/12/2026); refaça esta migration a partir da definição atual.';
  END IF;
END $g$;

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
     WHERE (name LIKE p_tenant_id::text || '/%'
        OR metadata->>'tenant_id' = p_tenant_id::text)
       AND bucket_id <> 'exports'; -- exportação gerada pelo sistema não entra na cota

    RETURN v_total_bytes;
END;
$function$;

-- CREATE OR REPLACE mantém as permissões; reafirma por segurança (nunca anon).
REVOKE ALL ON FUNCTION public.get_tenant_storage_usage(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_tenant_storage_usage(uuid) TO authenticated;
