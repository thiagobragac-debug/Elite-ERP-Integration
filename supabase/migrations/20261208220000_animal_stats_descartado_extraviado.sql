-- =============================================================================
-- get_animal_stats passa a contar as novas baixas (DESCARTADO e EXTRAVIADO),
-- criadas por rpc_baixar_animal. Sem isso o KPI "Saídas do Rebanho" ignorava
-- descartes e roubos/extravios. Mantém todas as chaves anteriores.
-- IDEMPOTENTE. NUNCA aplicar com `supabase db push`.
-- =============================================================================
CREATE OR REPLACE FUNCTION public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'active',      COUNT(*) FILTER (WHERE status = 'ATIVO'),
      'quarantine',  COUNT(*) FILTER (WHERE status = 'QUARENTENA'),
      'dead',        COUNT(*) FILTER (WHERE status = 'MORTO'),
      'sold',        COUNT(*) FILTER (WHERE status = 'VENDIDO'),
      'slaughtered', COUNT(*) FILTER (WHERE status = 'ABATIDO'),
      'discarded',   COUNT(*) FILTER (WHERE status = 'DESCARTADO'),
      'lost',        COUNT(*) FILTER (WHERE status = 'EXTRAVIADO'),
      -- rebanho vivo na propriedade (inclui o que está embarcando/em trânsito)
      'total_live',  COUNT(*) FILTER (WHERE status IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')),
      'avg_weight',  COALESCE(
                       AVG(COALESCE(peso_atual, peso_inicial))
                         FILTER (WHERE status IN ('ATIVO','QUARENTENA')
                                   AND COALESCE(peso_atual, peso_inicial, 0) > 0),
                       0)
    ) INTO v_result
    FROM public.animais
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND deleted_at IS NULL;

    RETURN v_result;
END;
$function$;
