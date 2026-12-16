-- PCT-33 (Nutrição P2) — NUT-05, segunda parte: mudar a data de um trato de LOTE refaz o rateio pelos animais que
-- estavam no lote na NOVA data (mesma regra do lançamento: fn_trato_animais_do_lote_em). Antes, a data mudava mas
-- os animais continuavam os do dia antigo (custo por animal e da @ distorcidos). Total de kg, valor e estoque não mudam.
-- Trato de animal individual não é rerateado. Se não houver nenhum animal no lote na nova data, a mudança é recusada.
-- Guarda: a alterar_data_trato viva precisa ter o md5 esperado (ou já conter a marca desta migration).

CREATE OR REPLACE FUNCTION public.fn_trato_reratear(p_tenant_id uuid, p_trato_id uuid, p_data date, p_fase text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    t     public.tratos%ROWTYPE;
    v_ids uuid[];
    v_n   integer;
BEGIN
    SELECT * INTO t FROM public.tratos WHERE id = p_trato_id AND tenant_id = p_tenant_id;
    IF NOT FOUND OR t.lote_id IS NULL OR t.animal_id IS NOT NULL THEN
        RETURN 0;
    END IF;
    v_ids := public.fn_trato_animais_do_lote_em(p_tenant_id, t.lote_id, p_data);
    v_n := COALESCE(array_length(v_ids, 1), 0);
    IF v_n = 0 THEN
        RAISE EXCEPTION 'O lote não tem animais ativos nem em quarentena na fazenda em %: a data do trato não foi alterada.',
            to_char(p_data, 'DD/MM/YYYY');
    END IF;

    -- custo por insumo: soma o que foi aplicado e divide de novo pelos animais da nova data
    CREATE TEMP TABLE IF NOT EXISTS _rr_custo (produto_id uuid, dieta_id uuid, qtd numeric, unit numeric, valor numeric) ON COMMIT DROP;
    TRUNCATE _rr_custo;
    INSERT INTO _rr_custo
        SELECT c.produto_id, c.dieta_id, sum(c.quantidade_consumida), max(c.valor_unitario_aplicado), sum(c.valor_total_aplicado)
          FROM public.custos_animal c WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id GROUP BY c.produto_id, c.dieta_id;
    DELETE FROM public.custos_animal WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    INSERT INTO public.custos_animal (tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                                      quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado, data_consumo, fase, trato_id)
        SELECT p_tenant_id, t.fazenda_id, a, r.dieta_id, r.produto_id, t.lote_id,
               r.qtd / v_n, r.unit, r.valor / v_n, p_data, p_fase, t.id
          FROM _rr_custo r CROSS JOIN unnest(v_ids) a;

    -- registro por animal (histórico, dossiê, KPIs)
    CREATE TEMP TABLE IF NOT EXISTS _rr_nut (dieta_id uuid, deposito_id uuid, kg numeric, valor numeric) ON COMMIT DROP;
    TRUNCATE _rr_nut;
    INSERT INTO _rr_nut
        SELECT max(n.dieta_id::text)::uuid, max(n.deposito_id::text)::uuid, sum(n.quantidade_kg), sum(n.valor_total_consumido)
          FROM public.nutricao_animais n WHERE n.tenant_id = p_tenant_id AND n.trato_id = t.id;
    DELETE FROM public.nutricao_animais WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    INSERT INTO public.nutricao_animais (tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
                                         quantidade_kg, valor_unitario_kg, valor_total_consumido, data_consumo, fase, trato_id)
        SELECT p_tenant_id, t.fazenda_id, a, r.dieta_id, t.lote_id, r.deposito_id,
               r.kg / v_n, CASE WHEN r.kg > 0 THEN r.valor / r.kg ELSE 0 END, r.valor / v_n, p_data, p_fase, t.id
          FROM _rr_nut r CROSS JOIN unnest(v_ids) a;

    UPDATE public.tratos SET cabecas = v_n WHERE id = t.id;
    RETURN v_n;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_trato_reratear(uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_trato_reratear(uuid, uuid, date, text) TO service_role;

DO $g$
DECLARE v_def text;
BEGIN
    v_def := pg_get_functiondef('public.alterar_data_trato(uuid,uuid,date)'::regprocedure);
    IF position('/*pct33-rerateio*/' IN v_def) > 0 THEN RETURN; END IF;
    IF md5(v_def) <> '703f3abc42ec38f81a152ba84a283a23' THEN
        RAISE EXCEPTION 'PCT-33: alterar_data_trato no banco diverge da definição em que esta migration se baseou (md5 %).', md5(v_def);
    END IF;
    IF (length(v_def) - length(replace(v_def, E'    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;', ''))) / length(E'    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;') <> 1 THEN
        RAISE EXCEPTION 'PCT-33: trecho de alterar_data_trato não encontrado exatamente uma vez.';
    END IF;
    EXECUTE replace(v_def, E'    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;',
        E'    PERFORM public.fn_trato_reratear(p_tenant_id, t.id, p_nova_data, v_fase); /*pct33-rerateio*/\n    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;');
END $g$;
