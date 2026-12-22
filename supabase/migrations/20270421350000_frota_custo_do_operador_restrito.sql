-- FRO-15: o custo/hora de cada funcionário só é lido por quem tem acesso ao Financeiro.
-- O custeio do apontamento continua funcionando para qualquer usuário da Frota (SECURITY DEFINER,
-- sempre filtrado pelo tenant da própria linha, que a RLS do apontamento já confere).
ALTER FUNCTION public.fn_frota_apontamento_custo_operador() SECURITY DEFINER;

REVOKE SELECT ON public.frota_operadores FROM anon, authenticated;
GRANT SELECT (id, tenant_id, nome, cnh_categoria, cnh_validade, telefone, observacao, ativo, created_at, created_by)
    ON public.frota_operadores TO authenticated;

CREATE OR REPLACE FUNCTION public.frota_operadores_custos()
RETURNS TABLE (id uuid, custo_hora numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
    SELECT o.id, o.custo_hora FROM public.frota_operadores o
     WHERE o.tenant_id = auth_helpers.get_tenant_efetivo()
       AND public.fn_pode_modulo('financeiro', 'read');
$$;
REVOKE ALL ON FUNCTION public.frota_operadores_custos() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_operadores_custos() TO authenticated;
