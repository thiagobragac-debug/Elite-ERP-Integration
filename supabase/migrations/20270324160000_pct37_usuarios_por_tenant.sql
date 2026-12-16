-- PCT-37 (correção): o painel contava só tenant_membros; quem tem perfil na organização mas ainda não tem
-- vínculo (ex.: Elite Agro: 1 perfil, 0 vínculos) aparecia com 0 assentos. Passa a contar pessoas distintas
-- por perfil OU vínculo ativo.
CREATE OR REPLACE FUNCTION public.saas_tenants_uso()
 RETURNS TABLE (tenant_id uuid, usuarios integer, animais integer)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.saas_exige_admin();
    RETURN QUERY
    SELECT t.id,
           (SELECT count(DISTINCT x.uid)::int FROM (
                SELECT p.id AS uid FROM profiles p WHERE p.tenant_id = t.id
                UNION
                SELECT m.user_id FROM tenant_membros m WHERE m.tenant_id = t.id AND m.ativo
            ) x),
           COALESCE(public.fn_animais_no_rebanho(t.id), 0)::int
      FROM tenants t;
END;
$function$;

REVOKE ALL ON FUNCTION public.saas_tenants_uso() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.saas_tenants_uso() TO authenticated;
