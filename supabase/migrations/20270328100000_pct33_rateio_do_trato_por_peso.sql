-- PCT-33 (Nutrição P2) — NUT-05, terceira parte: rateio do trato pelo peso e gravação em massa.
--  * O consumo acompanha o peso: animal de 600 kg come mais que o de 300 kg. O rateio passa a ser proporcional ao
--    peso metabólico (peso^0,75) quando TODOS os animais do trato têm peso_atual > 0; senão, igual por cabeça
--    (como era). Parâmetro `rateioTratoPorPeso` em fazendas.configuracoes.pecuaria (ausente = ligado; false = igual).
--    Usa o peso_atual de hoje (não há peso por data para reconstruir o do dia do trato).
--  * apply_nutrition_feed (definição VIVA): os dois laços linha a linha viram INSERT ... SELECT (trato de lote grande
--    deixa de estourar o tempo). O detalhe por insumo em custos_animal é MANTIDO (estorno e mudança de data dependem dele).
--  * fn_trato_reratear (mudança de data) usa a mesma divisão.
-- Guarda: a apply_nutrition_feed viva precisa ter o md5 esperado (ou já conter a marca).

CREATE OR REPLACE FUNCTION public.fn_trato_fracoes(p_tenant_id uuid, p_fazenda_id uuid, p_animal_ids uuid[])
 RETURNS TABLE(animal_id uuid, fracao numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    WITH cfg AS (
        SELECT COALESCE((SELECT (f.configuracoes->'pecuaria'->>'rateioTratoPorPeso')::boolean
                           FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id), TRUE) AS por_peso
    ), base AS (
        SELECT a.id, a.peso_atual FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.id = ANY (p_animal_ids)
    ), modo AS (
        SELECT (SELECT por_peso FROM cfg)
               AND NOT EXISTS (SELECT 1 FROM base WHERE COALESCE(peso_atual, 0) <= 0)
               AND EXISTS (SELECT 1 FROM base) AS usa_peso
    ), pesos AS (
        SELECT b.id, CASE WHEN (SELECT usa_peso FROM modo) THEN power(b.peso_atual, 0.75) ELSE 1 END AS w FROM base b
    )
    SELECT p.id, p.w / sum(p.w) OVER () FROM pesos p
$function$;
COMMENT ON FUNCTION public.fn_trato_fracoes(uuid, uuid, uuid[]) IS
    'PCT-33 NUT-05: fração do trato de cada animal. Peso metabólico (peso^0,75) se todos têm peso e rateioTratoPorPeso não for false; senão igual.';
REVOKE ALL ON FUNCTION public.fn_trato_fracoes(uuid, uuid, uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_trato_fracoes(uuid, uuid, uuid[]) TO service_role;

-- apply_nutrition_feed: INSERT ... SELECT com as frações
CREATE OR REPLACE FUNCTION pg_temp.pct33_troca(p_fn regprocedure, p_de text, p_para text, p_vezes int, p_marca text)
RETURNS void LANGUAGE plpgsql AS $h$
DECLARE v_def text := pg_get_functiondef(p_fn); v_n int;
BEGIN
  IF position(p_marca IN v_def) > 0 THEN RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, p_de, ''))) / length(p_de);
  IF v_n <> p_vezes THEN
    RAISE EXCEPTION 'PCT-33: trecho encontrado % vez(es) em % (esperado %): %', v_n, p_fn, p_vezes, p_de;
  END IF;
  EXECUTE replace(v_def, p_de, p_para);
END $h$;

DO $g$
DECLARE v_def text := pg_get_functiondef('public.apply_nutrition_feed(json,uuid,uuid,text)'::regprocedure);
BEGIN
  IF position('/*pct33-frac*/' IN v_def) = 0 AND md5(v_def) <> 'd11bfe2e6dec39fbda5c5b9a0d3fb208' THEN
    RAISE EXCEPTION 'PCT-33: apply_nutrition_feed no banco diverge da definição em que esta migration se baseou (md5 %).', md5(v_def);
  END IF;
END $g$;

SELECT pg_temp.pct33_troca(
  'public.apply_nutrition_feed(json, uuid, uuid, text)'::regprocedure,
  $a$            FOREACH v_aid IN ARRAY v_animal_ids
            LOOP
                INSERT INTO custos_animal (
                    tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                    quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado,
                    data_consumo, fase, trato_id
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_produto_id, v_lote_id,
                    v_qty_kg / v_num_animais,                 -- kg por animal
                    v_custo_un / v_fator,                     -- R$/kg aplicado
                    v_valor / v_num_animais,
                    v_data, v_fase, v_trato_id
                );
            END LOOP;$a$,
  $b$            /*pct33-frac*/
            INSERT INTO custos_animal (
                tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado,
                data_consumo, fase, trato_id
            )
            SELECT v_auth_tenant, p_fazenda_id, f.animal_id, v_dieta.id, v_produto_id, v_lote_id,
                   v_qty_kg * f.fracao,                      -- kg do animal (peso metabólico ou igual)
                   v_custo_un / v_fator,                     -- R$/kg aplicado
                   v_valor * f.fracao,
                   v_data, v_fase, v_trato_id
              FROM public.fn_trato_fracoes(v_auth_tenant, p_fazenda_id, v_animal_ids) f;$b$,
  1, '/*pct33-frac*/');

SELECT pg_temp.pct33_troca(
  'public.apply_nutrition_feed(json, uuid, uuid, text)'::regprocedure,
  $a$        FOREACH v_aid IN ARRAY v_animal_ids
        LOOP
            INSERT INTO nutricao_animais (
                tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
                quantidade_kg, valor_unitario_kg, valor_total_consumido,
                data_consumo, fase, trato_id
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_lote_id, v_deposito_id,
                v_total_kg / v_num_animais,
                CASE WHEN v_total_kg > 0 THEN v_total_valor / v_total_kg ELSE 0 END,
                v_total_valor / v_num_animais,
                v_data, v_fase, v_trato_id
            );
        END LOOP;$a$,
  $b$        /*pct33-frac2*/
        INSERT INTO nutricao_animais (
            tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
            quantidade_kg, valor_unitario_kg, valor_total_consumido,
            data_consumo, fase, trato_id
        )
        SELECT v_auth_tenant, p_fazenda_id, f.animal_id, v_dieta.id, v_lote_id, v_deposito_id,
               v_total_kg * f.fracao,
               CASE WHEN v_total_kg > 0 THEN v_total_valor / v_total_kg ELSE 0 END,
               v_total_valor * f.fracao,
               v_data, v_fase, v_trato_id
          FROM public.fn_trato_fracoes(v_auth_tenant, p_fazenda_id, v_animal_ids) f;$b$,
  1, '/*pct33-frac2*/');


-- fn_trato_reratear: mesma divisão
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

    CREATE TEMP TABLE IF NOT EXISTS _rr_custo (produto_id uuid, dieta_id uuid, qtd numeric, unit numeric, valor numeric) ON COMMIT DROP;
    TRUNCATE _rr_custo;
    INSERT INTO _rr_custo
        SELECT c.produto_id, c.dieta_id, sum(c.quantidade_consumida), max(c.valor_unitario_aplicado), sum(c.valor_total_aplicado)
          FROM public.custos_animal c WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id GROUP BY c.produto_id, c.dieta_id;
    DELETE FROM public.custos_animal WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    INSERT INTO public.custos_animal (tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                                      quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado, data_consumo, fase, trato_id)
        SELECT p_tenant_id, t.fazenda_id, f.animal_id, r.dieta_id, r.produto_id, t.lote_id,
               r.qtd * f.fracao, r.unit, r.valor * f.fracao, p_data, p_fase, t.id
          FROM _rr_custo r CROSS JOIN public.fn_trato_fracoes(p_tenant_id, t.fazenda_id, v_ids) f;

    CREATE TEMP TABLE IF NOT EXISTS _rr_nut (dieta_id uuid, deposito_id uuid, kg numeric, valor numeric) ON COMMIT DROP;
    TRUNCATE _rr_nut;
    INSERT INTO _rr_nut
        SELECT max(n.dieta_id::text)::uuid, max(n.deposito_id::text)::uuid, sum(n.quantidade_kg), sum(n.valor_total_consumido)
          FROM public.nutricao_animais n WHERE n.tenant_id = p_tenant_id AND n.trato_id = t.id;
    DELETE FROM public.nutricao_animais WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    INSERT INTO public.nutricao_animais (tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
                                         quantidade_kg, valor_unitario_kg, valor_total_consumido, data_consumo, fase, trato_id)
        SELECT p_tenant_id, t.fazenda_id, f.animal_id, r.dieta_id, t.lote_id, r.deposito_id,
               r.kg * f.fracao, CASE WHEN r.kg > 0 THEN r.valor / r.kg ELSE 0 END, r.valor * f.fracao, p_data, p_fase, t.id
          FROM _rr_nut r CROSS JOIN public.fn_trato_fracoes(p_tenant_id, t.fazenda_id, v_ids) f;

    UPDATE public.tratos SET cabecas = v_n WHERE id = t.id;
    RETURN v_n;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_trato_reratear(uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_trato_reratear(uuid, uuid, date, text) TO service_role;
