-- E-05: cobertura sanitária = parte do calendário cumprida (animal × item que já se aplica).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424500000_sanidade_cobertura_calendario.sql
-- NUNCA usar db push.
CREATE OR REPLACE FUNCTION public.sanidade_cobertura_calendario(p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_fazenda uuid := auth_helpers.fazenda_efetiva(p_fazenda_id);
    v_aplicaveis int; v_pendentes int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;

    WITH pend AS MATERIALIZED (
        SELECT k.item_id, k.animal_id FROM public.fn_sanidade_pendencias_core(v_tenant, 0, NULL) k
         WHERE k.situacao IN ('NUNCA', 'VENCIDA', 'FORA_DO_PRAZO')
    ), aplicaveis AS (
        SELECT c.id AS item_id, a.id AS animal_id
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
                        AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (v_fazenda IS NULL OR a.fazenda_id = v_fazenda)
           AND auth_helpers.pode_fazenda(a.fazenda_id)
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
           AND ((c.idade_min_meses = 0 AND c.idade_max_meses IS NULL)
                OR (a.data_nascimento IS NOT NULL
                    AND extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                        + extract(month FROM age(v_hoje, a.data_nascimento)) >= c.idade_min_meses))
    )
    SELECT count(*),
           count(*) FILTER (WHERE EXISTS (SELECT 1 FROM pend k WHERE k.item_id = x.item_id AND k.animal_id = x.animal_id))
      INTO v_aplicaveis, v_pendentes
      FROM aplicaveis x;

    RETURN jsonb_build_object('aplicaveis', v_aplicaveis, 'pendentes', v_pendentes);
END $fn$;
REVOKE EXECUTE ON FUNCTION public.sanidade_cobertura_calendario(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_cobertura_calendario(uuid) TO authenticated, service_role;
