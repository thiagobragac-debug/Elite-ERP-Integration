-- PCT-33 (Nutrição P2) — NUT-05 (parte "data") e NUT-08.
--
-- NUT-05: trato com data passada passa a ser rateado pelos animais que ESTAVAM no lote naquela data
--   (histórico de movimentação + entrada + baixa), não pelos que estão lá hoje. Hoje quem entrou depois recebe
--   custo de trato que não comeu e quem saiu/morreu/foi vendido fica sem a parte dele. Total do trato e estoque
--   não mudam. Regra do dia: o animal que entra no lote no dia D come o trato de D; o que sai (movimentação,
--   baixa, venda) no dia D não come o trato de D.
--   * fn_trato_animais_do_lote_em(tenant, lote, data): data de hoje/futura/nula = lote como está (função atual);
--     data passada = reconstrução pelo histórico.
--   * apply_nutrition_feed (definição VIVA, só duas trocas de texto): usa a função nova com a data do trato.
-- NUT-08: get_tratos_resumo ganha período, lote, deslocamento e total_count (para paginar e exportar).
--   Assinatura nova: a antiga (5 parâmetros) é removida; o único chamador é a tela de Nutrição.
--
-- Guarda: cada reescrita confere o texto da função viva; se o banco divergir do esperado, a migration para.

-- ── 1. Animais do lote numa data ────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_trato_animais_do_lote_em(p_tenant_id uuid, p_lote_id uuid, p_data date)
 RETURNS uuid[]
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN p_data IS NULL OR p_data >= (timezone('America/Sao_Paulo', now()))::date
            THEN public.fn_trato_animais_do_lote(p_tenant_id, p_lote_id)
        ELSE (
            SELECT COALESCE(array_agg(a.id), ARRAY[]::uuid[])
              FROM public.animais a
             WHERE a.tenant_id = p_tenant_id
               AND a.deleted_at IS NULL
               -- só quem já passou por este lote (atual, de saída ou citado no histórico)
               AND (a.lote_id = p_lote_id OR a.lote_saida_id = p_lote_id
                    OR EXISTS (SELECT 1 FROM public.historico_movimentacao_animal h
                                WHERE h.animal_id = a.id AND (h.lote_origem_id = p_lote_id OR h.lote_destino_id = p_lote_id)))
               -- já tinha entrado na fazenda (se a data de entrada é conhecida) e ainda não tinha saído
               AND (a.data_entrada IS NULL OR a.data_entrada <= p_data     -- entrada declarada depois da data: não comeu;
                    OR a.data_entrada >= (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)   -- entrada = dia do cadastro: provável padrão, não dá para saber
               AND (a.baixa_data IS NULL OR a.baixa_data > p_data)
               AND NOT EXISTS (SELECT 1 FROM public.lotes_compra c
                                WHERE c.id = a.lote_compra_id AND UPPER(c.status) IN ('PENDENTE', 'EM_TRANSITO'))
               -- estava neste lote na data: último movimento até a data; sem movimento até a data, o lote de
               -- origem do 1º movimento; sem histórico nenhum, o lote em que está/saiu
               AND CASE
                     WHEN EXISTS (SELECT 1 FROM public.historico_movimentacao_animal h
                                   WHERE h.animal_id = a.id
                                     AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= p_data)
                         THEN (SELECT h.lote_destino_id FROM public.historico_movimentacao_animal h
                                WHERE h.animal_id = a.id
                                  AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= p_data
                                ORDER BY h.data_movimentacao DESC, h.created_at DESC LIMIT 1) = p_lote_id
                     WHEN EXISTS (SELECT 1 FROM public.historico_movimentacao_animal h WHERE h.animal_id = a.id)
                         THEN (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                WHERE h.animal_id = a.id
                                ORDER BY h.data_movimentacao ASC, h.created_at ASC LIMIT 1) = p_lote_id
                     ELSE (a.lote_id = p_lote_id OR a.lote_saida_id = p_lote_id)
                   END
        )
    END
$function$;

COMMENT ON FUNCTION public.fn_trato_animais_do_lote_em(uuid, uuid, date) IS
    'PCT-33 NUT-05: animais que comem o trato do lote na data. Hoje/futuro/nulo = lote como está; data passada = histórico de movimentação, entrada e baixa (entra no dia D come; sai no dia D não come).';
REVOKE ALL ON FUNCTION public.fn_trato_animais_do_lote_em(uuid, uuid, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_trato_animais_do_lote_em(uuid, uuid, date) TO service_role;

-- ── 2. apply_nutrition_feed: usa a função por data ───────────────────────────────────────────────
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

SELECT pg_temp.pct33_troca(
  'public.apply_nutrition_feed(json, uuid, uuid, text)'::regprocedure,
  'v_animal_ids   := public.fn_trato_animais_do_lote(v_auth_tenant, v_lote_id);',
  'v_animal_ids   := public.fn_trato_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data); /*pct33-data*/',
  1, '/*pct33-data*/');

SELECT pg_temp.pct33_troca(
  'public.apply_nutrition_feed(json, uuid, uuid, text)'::regprocedure,
  $a$não tem animais ativos nem em quarentena na fazenda: trato não lançado e estoque não alterado.',
                COALESCE(v_lote_nome, v_lote_id::TEXT);$a$,
  $b$não tem animais ativos nem em quarentena na fazenda em %: trato não lançado e estoque não alterado.',
                COALESCE(v_lote_nome, v_lote_id::TEXT), to_char(v_data, 'DD/MM/YYYY'); /*pct33-msg*/$b$,
  1, '/*pct33-msg*/');

-- ── 3. get_tratos_resumo: período, lote, deslocamento e total ───────────────────────────────────
DO $g$
DECLARE v_def text;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_def FROM pg_proc p
   WHERE p.pronamespace = 'public'::regnamespace AND p.proname = 'get_tratos_resumo';
  IF position('total_count' IN v_def) > 0 THEN RETURN; END IF;     -- já aplicada
  IF md5(v_def) <> '091c395c6451adee5d1c85e8283b4fb2' THEN
    RAISE EXCEPTION 'PCT-33: get_tratos_resumo no banco diverge da definição em que esta migration se baseou (md5 %). Releia a função viva antes de seguir.', md5(v_def);
  END IF;
END $g$;

DROP FUNCTION IF EXISTS public.get_tratos_resumo(uuid, uuid, uuid, integer, text);

CREATE OR REPLACE FUNCTION public.get_tratos_resumo(
    p_tenant_id uuid,
    p_fazenda_id uuid DEFAULT NULL::uuid,
    p_dieta_id uuid DEFAULT NULL::uuid,
    p_limit integer DEFAULT 200,
    p_busca text DEFAULT NULL::text,
    p_data_ini date DEFAULT NULL::date,
    p_data_fim date DEFAULT NULL::date,
    p_lote_id uuid DEFAULT NULL::uuid,
    p_offset integer DEFAULT 0)
 RETURNS TABLE(trato_id uuid, created_at timestamp with time zone, data_consumo date, dieta_id uuid, dieta_nome text, lote_id uuid, lote_nome text, animal_id uuid, brinco text, raca text, deposito_id uuid, deposito_nome text, animais bigint, quantidade_kg numeric, valor_total numeric, numero_trato smallint, tratos_no_dia smallint, horario time without time zone, previsto_kg numeric, sobra_kg numeric, total_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_busca TEXT;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;
    v_busca := NULLIF(btrim(COALESCE(p_busca, '')), '');

    RETURN QUERY
    SELECT
        n.trato_id,
        n.created_at,
        n.data_consumo,
        n.dieta_id,
        d.nome,
        n.lote_id,
        l.nome,
        CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
        CASE WHEN n.lote_id IS NULL THEN a.brinco END,
        CASE WHEN n.lote_id IS NULL THEN a.raca END,
        n.deposito_id,
        dp.nome,
        COUNT(*)::BIGINT,
        COALESCE(SUM(n.quantidade_kg), 0),
        COALESCE(SUM(n.valor_total_consumido), 0),
        t.numero_trato,
        t.tratos_no_dia,
        t.horario,
        t.previsto_kg,
        t.sobra_kg,
        COUNT(*) OVER ()                       -- total de tratos do filtro (a janela roda depois do agrupamento)
    FROM nutricao_animais n
    LEFT JOIN tratos t     ON t.id = n.trato_id
    LEFT JOIN dietas d     ON d.id = n.dieta_id
    LEFT JOIN lotes l      ON l.id = n.lote_id
    LEFT JOIN animais a    ON a.id = n.animal_id
    LEFT JOIN depositos dp ON dp.id = n.deposito_id
    WHERE n.tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
      AND (p_dieta_id IS NULL OR n.dieta_id = p_dieta_id)
      AND (p_lote_id IS NULL OR n.lote_id = p_lote_id)
      AND (p_data_ini IS NULL OR n.data_consumo >= p_data_ini)
      AND (p_data_fim IS NULL OR n.data_consumo <= p_data_fim)
      AND (v_busca IS NULL
           OR d.nome   ILIKE '%' || v_busca || '%'
           OR l.nome   ILIKE '%' || v_busca || '%'
           OR a.brinco ILIKE '%' || v_busca || '%')
    GROUP BY n.trato_id, n.created_at, n.data_consumo, n.dieta_id, d.nome, n.lote_id, l.nome,
             CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
             CASE WHEN n.lote_id IS NULL THEN a.brinco END,
             CASE WHEN n.lote_id IS NULL THEN a.raca END,
             n.deposito_id, dp.nome, t.id
    ORDER BY n.data_consumo DESC, n.created_at DESC, n.trato_id
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
END;
$function$;

REVOKE ALL ON FUNCTION public.get_tratos_resumo(uuid, uuid, uuid, integer, text, date, date, uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_tratos_resumo(uuid, uuid, uuid, integer, text, date, date, uuid, integer) TO authenticated, service_role;
