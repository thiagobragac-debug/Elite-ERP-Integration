-- PCT-32 (SAN-16): painel sanitário com o que o gestor precisa decidir: atrasados e próximos 7 dias (planejado x realizado),
-- custo do período, custo por cabeça e por lote, animais tratados e doses. Função nova, só leitura.
-- Fica fora desta primeira entrega a "cobertura por item do calendário" (a regra do SAN-06 só devolve pendências, não os em dia).
CREATE OR REPLACE FUNCTION public.sanidade_painel(p_fazenda_id uuid DEFAULT NULL, p_inicio date DEFAULT NULL, p_fim date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := public.fn_hoje_tenant();
    v_ini date := COALESCE(p_inicio, date_trunc('month', public.fn_hoje_tenant())::date);
    v_fim date := COALESCE(p_fim, public.fn_hoje_tenant());
    v_atrasados int; v_prox int; v_custo numeric; v_cabecas int; v_tratados int; v_doses numeric; v_lotes jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    SELECT count(*) FILTER (WHERE s.data_manejo < v_hoje),
           count(*) FILTER (WHERE s.data_manejo BETWEEN v_hoje AND v_hoje + 7)
      INTO v_atrasados, v_prox
      FROM sanidade s
     WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND s.status = 'PENDENTE'
       AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(s.fazenda_id);

    SELECT COALESCE(sum(sa.valor_total_aplicado), 0), COALESCE(sum(sa.quantidade_dose), 0), count(DISTINCT sa.animal_id)
      INTO v_custo, v_doses, v_tratados
      FROM sanidade_animais sa JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
     WHERE sa.tenant_id = v_tenant AND sa.data_aplicacao BETWEEN v_ini AND v_fim
       AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(s.fazenda_id);

    SELECT count(*) INTO v_cabecas FROM animais a
     WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL AND a.status IN ('ATIVO', 'QUARENTENA')
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(a.fazenda_id);

    SELECT COALESCE(jsonb_agg(x ORDER BY x.custo DESC), '[]'::jsonb) INTO v_lotes FROM (
        SELECT l.id AS lote_id, l.nome AS lote,
               count(DISTINCT sa.animal_id) AS cabecas,
               round(sum(sa.valor_total_aplicado), 2) AS custo,
               round(sum(sa.valor_total_aplicado) / NULLIF(count(DISTINCT sa.animal_id), 0), 2) AS custo_por_cabeca
          FROM sanidade_animais sa
          JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
          JOIN animais a ON a.id = sa.animal_id
          JOIN lotes l ON l.id = a.lote_id
         WHERE sa.tenant_id = v_tenant AND sa.data_aplicacao BETWEEN v_ini AND v_fim
           AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(s.fazenda_id)
         GROUP BY l.id, l.nome
    ) x;

    RETURN jsonb_build_object(
        'periodo', jsonb_build_object('inicio', v_ini, 'fim', v_fim),
        'atrasados', v_atrasados, 'proximos_7d', v_prox,
        'custo_periodo', round(v_custo, 2),
        'custo_por_cabeca', CASE WHEN v_cabecas > 0 THEN round(v_custo / v_cabecas, 2) END,
        'cabecas_vivas', v_cabecas,
        'animais_tratados', v_tratados, 'doses', v_doses,
        'custo_por_lote', v_lotes);
END;
$function$;
GRANT EXECUTE ON FUNCTION public.sanidade_painel(uuid, date, date) TO authenticated;
