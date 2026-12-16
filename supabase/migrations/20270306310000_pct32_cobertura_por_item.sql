-- PCT-32 SAN-16: cobertura sanitária POR ITEM do calendário (elegíveis, pendentes e % em dia).
-- Função nova; reaproveita fn_sanidade_pendencias_core (mesma regra de SAN-06) sem alterá-la.
CREATE OR REPLACE FUNCTION public.sanidade_cobertura_por_item(p_fazenda_id uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_res jsonb;
BEGIN /*pct05-fazenda*/
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH pend AS (
        SELECT k.item_id, count(*) AS pendentes
          FROM public.fn_sanidade_pendencias_core(v_tenant, 0, NULL) k
         WHERE k.situacao IN ('NUNCA', 'VENCIDA')
           AND (p_fazenda_id IS NULL OR k.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(k.fazenda_id)
         GROUP BY k.item_id
    ), eleg AS (
        SELECT c.id AS item_id, c.nome, c.obrigatoria, count(a.id) AS elegiveis
          FROM calendario_sanitario c
          LEFT JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
               AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(a.fazenda_id)
               AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
               AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
               AND ((c.idade_min_meses = 0 AND c.idade_max_meses IS NULL)
                    OR (a.data_nascimento IS NOT NULL
                        AND (extract(year FROM age(v_hoje, a.data_nascimento)) * 12 + extract(month FROM age(v_hoje, a.data_nascimento))) >= c.idade_min_meses
                        AND (c.idade_max_meses IS NULL
                             OR (extract(year FROM age(v_hoje, a.data_nascimento)) * 12 + extract(month FROM age(v_hoje, a.data_nascimento))) <= c.idade_max_meses)))
         WHERE c.tenant_id = v_tenant AND c.ativo
         GROUP BY c.id, c.nome, c.obrigatoria
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'item_id', e.item_id, 'item', e.nome, 'obrigatoria', e.obrigatoria,
               'elegiveis', e.elegiveis, 'pendentes', LEAST(COALESCE(p.pendentes, 0), e.elegiveis),
               'em_dia', GREATEST(e.elegiveis - COALESCE(p.pendentes, 0), 0),
               'cobertura_pct', CASE WHEN e.elegiveis > 0
                    THEN round(100.0 * GREATEST(e.elegiveis - COALESCE(p.pendentes, 0), 0) / e.elegiveis, 1) END)
               ORDER BY e.obrigatoria DESC, e.nome), '[]'::jsonb)
      INTO v_res
      FROM eleg e LEFT JOIN pend p ON p.item_id = e.item_id;
    RETURN v_res;
END;
$function$;

REVOKE ALL ON FUNCTION public.sanidade_cobertura_por_item(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_cobertura_por_item(uuid) TO authenticated;
