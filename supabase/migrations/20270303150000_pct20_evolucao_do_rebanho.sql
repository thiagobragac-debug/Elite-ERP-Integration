-- PCT-20 / REB-15 — evolução de rebanho (saldo inicial + entradas − saídas = saldo final) e fechamento que confere.
--
-- Antes: rebanho_fechar_periodo guardava quantos animais estavam ATIVO no momento do clique e a contagem de
-- eventos; não havia saldo inicial, nascimentos, compras, mortes, vendas nem mudança de era, e o mês fechado
-- não travava entrada retroativa, movimentação de lote nem de pasto.
--
-- Agora:
--   * fn_rebanho_evolucao_calc (interna) e rebanho_evolucao (RPC de leitura, por fazenda ou da empresa toda):
--     por sexo e era (0-12, 13-24, 25-36, +36 meses, na data final; sem nascimento = N/I) devolve saldo_inicial,
--     nascimentos, compras, transferências recebidas, outras entradas, mortes, vendas, abates, extravios,
--     transferências enviadas, outras saídas, saldo_final e a diferença (tem de ser 0). Presença no fim do dia:
--     entrada <= dia e (sem saída ou saída > dia). Transferência entre fazendas lê historico_movimentacao_animal
--     (fazenda_origem_id <> fazenda_id): o animal está na origem até o dia da chegada e no destino depois.
--   * rebanho_fechar_periodo grava a evolução do mês em resumo.evolucao e recusa o fechamento se a diferença não
--     for zero ou se houver animal fora do rebanho sem data de saída (não dá para saber em que mês saiu);
--   * trava de mês fechado também em: animais.data_entrada, historico_movimentacao_animal.data_movimentacao e
--     pasto_movimentacoes.data_entrada (reaproveita fn_rebanho_periodo_aberto, que só vale para usuário logado).

CREATE OR REPLACE FUNCTION public.fn_rebanho_evolucao_calc(
    p_tenant     uuid,
    p_fazenda_id uuid,
    p_ini        date,
    p_fim        date
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
    v_linhas jsonb;
    v_sem_data int;
BEGIN
    IF p_ini IS NULL OR p_fim IS NULL OR p_fim < p_ini THEN
        RAISE EXCEPTION 'Período inválido: a data final não pode ser anterior à inicial.' USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_sem_data
      FROM public.animais a
     WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
       AND a.baixa_data IS NULL
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    WITH base AS (
        SELECT a.id, a.sexo, a.data_nascimento, a.fazenda_id, a.origem, a.lote_compra_id,
               a.baixa_tipo, upper(coalesce(a.status, '')) AS status,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) <> 'EXCLUIDO'
    ),
    tr AS (
        SELECT h.animal_id,
               (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d,
               h.fazenda_origem_id AS fo, h.fazenda_id AS fd,
               row_number() OVER (PARTITION BY h.animal_id ORDER BY h.data_movimentacao, h.created_at) AS n
          FROM public.historico_movimentacao_animal h
         WHERE h.tenant_id = p_tenant
           AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL
           AND h.fazenda_origem_id <> h.fazenda_id
           AND p_fazenda_id IS NOT NULL
    ),
    -- Trechos de permanência: sem filtro de fazenda o animal é um trecho só (transferência interna se anula)
    seg AS (
        -- primeiro trecho
        SELECT b.id, b.sexo, b.data_nascimento, b.origem, b.lote_compra_id, b.baixa_tipo,
               COALESCE((SELECT t.fo FROM tr t WHERE t.animal_id = b.id AND t.n = 1), b.fazenda_id) AS faz,
               b.entrada AS ini,
               COALESCE((SELECT t.d FROM tr t WHERE t.animal_id = b.id AND t.n = 1), b.saida) AS fim,
               EXISTS (SELECT 1 FROM tr t WHERE t.animal_id = b.id) AS sai_por_transferencia,
               false AS veio_por_transferencia
          FROM base b
        UNION ALL
        -- trechos seguintes (um por transferência)
        SELECT b.id, b.sexo, b.data_nascimento, b.origem, b.lote_compra_id, b.baixa_tipo,
               t.fd,
               t.d,
               COALESCE((SELECT t2.d FROM tr t2 WHERE t2.animal_id = b.id AND t2.n = t.n + 1), b.saida),
               EXISTS (SELECT 1 FROM tr t2 WHERE t2.animal_id = b.id AND t2.n = t.n + 1),
               true
          FROM base b
          JOIN tr t ON t.animal_id = b.id
    ),
    s AS (
        SELECT g.*,
               LEAST(g.ini, COALESCE(g.fim, g.ini)) AS ini_c,
               CASE
                 WHEN g.data_nascimento IS NULL THEN 'N/I'
                 ELSE (CASE
                         WHEN (extract(year FROM age(LEAST(p_fim, COALESCE(g.fim, p_fim)), g.data_nascimento)) * 12
                               + extract(month FROM age(LEAST(p_fim, COALESCE(g.fim, p_fim)), g.data_nascimento))) <= 12 THEN '0-12'
                         WHEN (extract(year FROM age(LEAST(p_fim, COALESCE(g.fim, p_fim)), g.data_nascimento)) * 12
                               + extract(month FROM age(LEAST(p_fim, COALESCE(g.fim, p_fim)), g.data_nascimento))) <= 24 THEN '13-24'
                         WHEN (extract(year FROM age(LEAST(p_fim, COALESCE(g.fim, p_fim)), g.data_nascimento)) * 12
                               + extract(month FROM age(LEAST(p_fim, COALESCE(g.fim, p_fim)), g.data_nascimento))) <= 36 THEN '25-36'
                         ELSE '+36' END)
               END AS era
          FROM seg g
         WHERE (p_fazenda_id IS NULL OR g.faz = p_fazenda_id)
    ),
    c AS (
        SELECT s.sexo, s.era,
               count(*) FILTER (WHERE s.ini_c <= p_ini - 1 AND (s.fim IS NULL OR s.fim > p_ini - 1)) AS saldo_inicial,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia
                                 AND upper(coalesce(s.origem, '')) LIKE 'NASC%') AS nascimentos,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NOT NULL) AS compras,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND s.veio_por_transferencia) AS transferencias_entrada,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NULL) AS outras_entradas,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'MORTE') AS mortes,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'VENDA') AS vendas,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo IN ('ABATE', 'ABATE_INTERNO')) AS abates,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'ROUBO_EXTRAVIO') AS extravios,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND (s.sai_por_transferencia OR s.baixa_tipo = 'TRANSFERENCIA')) AS transferencias_saida,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia
                                 AND coalesce(s.baixa_tipo, '') NOT IN ('MORTE', 'VENDA', 'ABATE', 'ABATE_INTERNO', 'ROUBO_EXTRAVIO', 'TRANSFERENCIA')) AS outras_saidas,
               count(*) FILTER (WHERE s.ini_c <= p_fim AND (s.fim IS NULL OR s.fim > p_fim)) AS saldo_final
          FROM s
         GROUP BY s.sexo, s.era
    )
    SELECT coalesce(jsonb_agg(
             jsonb_build_object(
               'sexo', coalesce(c.sexo, '?'), 'era', c.era,
               'saldo_inicial', c.saldo_inicial, 'nascimentos', c.nascimentos, 'compras', c.compras,
               'transferencias_entrada', c.transferencias_entrada, 'outras_entradas', c.outras_entradas,
               'mortes', c.mortes, 'vendas', c.vendas, 'abates', c.abates, 'extravios', c.extravios,
               'transferencias_saida', c.transferencias_saida, 'outras_saidas', c.outras_saidas,
               'saldo_final', c.saldo_final,
               'diferenca', c.saldo_inicial + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas
                            - c.mortes - c.vendas - c.abates - c.extravios - c.transferencias_saida - c.outras_saidas
                            - c.saldo_final)
             ORDER BY c.sexo, c.era), '[]'::jsonb)
      INTO v_linhas
      FROM c
     WHERE c.saldo_inicial + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas
           + c.mortes + c.vendas + c.abates + c.extravios + c.transferencias_saida + c.outras_saidas + c.saldo_final > 0;

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim,
        'linhas', v_linhas,
        'totais', (SELECT jsonb_build_object(
                     'saldo_inicial', coalesce(sum((l->>'saldo_inicial')::int), 0),
                     'nascimentos', coalesce(sum((l->>'nascimentos')::int), 0),
                     'compras', coalesce(sum((l->>'compras')::int), 0),
                     'transferencias_entrada', coalesce(sum((l->>'transferencias_entrada')::int), 0),
                     'outras_entradas', coalesce(sum((l->>'outras_entradas')::int), 0),
                     'mortes', coalesce(sum((l->>'mortes')::int), 0),
                     'vendas', coalesce(sum((l->>'vendas')::int), 0),
                     'abates', coalesce(sum((l->>'abates')::int), 0),
                     'extravios', coalesce(sum((l->>'extravios')::int), 0),
                     'transferencias_saida', coalesce(sum((l->>'transferencias_saida')::int), 0),
                     'outras_saidas', coalesce(sum((l->>'outras_saidas')::int), 0),
                     'saldo_final', coalesce(sum((l->>'saldo_final')::int), 0),
                     'diferenca', coalesce(sum((l->>'diferenca')::int), 0))
                    FROM jsonb_array_elements(v_linhas) l),
        'sem_data_saida', v_sem_data
    );
END
$fn$;

REVOKE ALL ON FUNCTION public.fn_rebanho_evolucao_calc(uuid, uuid, date, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.rebanho_evolucao(
    p_fazenda_id uuid,
    p_ini        date,
    p_fim        date
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a evolução do rebanho.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;
    RETURN public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim);
END
$fn$;

REVOKE ALL ON FUNCTION public.rebanho_evolucao(uuid, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rebanho_evolucao(uuid, date, date) TO authenticated, service_role;

-- ── rebanho_fechar_periodo: grava a evolução e recusa se não fechar ─────────
CREATE OR REPLACE FUNCTION public.rebanho_fechar_periodo(p_fazenda_id uuid, p_ano integer, p_mes integer)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_ini date; v_fim date; v_id uuid; v_resumo jsonb; v_evo jsonb;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

  IF auth.uid() IS NULL OR v_tenant IS NULL THEN RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501'; END IF;
  IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para fechar o rebanho.' USING ERRCODE = '42501';
  END IF;
  IF p_mes NOT BETWEEN 1 AND 12 OR p_ano NOT BETWEEN 2000 AND 2100 THEN
    RAISE EXCEPTION 'Mês ou ano inválido.';
  END IF;
  IF p_fazenda_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
  END IF;

  v_ini := make_date(p_ano, p_mes, 1);
  v_fim := (v_ini + interval '1 month')::date;
  IF v_fim > (now() AT TIME ZONE 'America/Sao_Paulo')::date THEN
    RAISE EXCEPTION 'O mês ainda não terminou; feche o rebanho depois do último dia.';
  END IF;

  -- PCT-20/REB-15: evolução do mês (saldo inicial + entradas − saídas = saldo final), que tem de fechar
  v_evo := public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, v_ini, v_fim - 1);
  IF coalesce((v_evo->>'sem_data_saida')::int, 0) > 0 THEN
    RAISE EXCEPTION 'REBANHO_EVOLUCAO: % animal(is) fora do rebanho estão sem data de saída; corrija antes de fechar o mês.', v_evo->>'sem_data_saida'
      USING ERRCODE = 'P0001';
  END IF;
  IF coalesce((v_evo->'totais'->>'diferenca')::int, 0) <> 0 THEN
    RAISE EXCEPTION 'REBANHO_EVOLUCAO: a evolução do rebanho não fecha (diferença de % cabeça(s)); confira entradas e saídas do mês.', v_evo->'totais'->>'diferenca'
      USING ERRCODE = 'P0001';
  END IF;

  v_resumo := jsonb_build_object(
    'cabecas_ativas', (SELECT count(*) FROM public.animais a WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
                         AND upper(coalesce(a.status, '')) = 'ATIVO' AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)),
    'pesagens_mes',   (SELECT count(*) FROM public.pesagens x WHERE x.tenant_id = v_tenant AND x.deleted_at IS NULL
                         AND x.data_pesagem >= v_ini AND x.data_pesagem < v_fim AND (p_fazenda_id IS NULL OR x.fazenda_id = p_fazenda_id)),
    'manejos_mes',    (SELECT count(*) FROM public.sanidade s WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL
                         AND s.data_manejo >= v_ini AND s.data_manejo < v_fim AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)),
    'eventos_reprodutivos_mes', (SELECT count(*) FROM public.eventos_reprodutivos e WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL
                         AND e.data_evento >= v_ini AND e.data_evento < v_fim AND (p_fazenda_id IS NULL OR e.fazenda_id = p_fazenda_id)),
    'evolucao', v_evo
  );

  INSERT INTO public.periodos_rebanho (tenant_id, fazenda_id, ano, mes, status, fechado_em, fechado_por, resumo)
  VALUES (v_tenant, p_fazenda_id, p_ano, p_mes, 'FECHADO', now(), auth.uid(), v_resumo)
  ON CONFLICT (tenant_id, COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid), ano, mes)
  DO UPDATE SET status = 'FECHADO', fechado_em = now(), fechado_por = auth.uid(), resumo = EXCLUDED.resumo,
                reaberto_em = NULL, reaberto_por = NULL, motivo_reabertura = NULL, updated_at = now()
  RETURNING id INTO v_id;
  RETURN v_id;
END $function$;

-- ── Trava de mês fechado em mais três tabelas ───────────────────────────────
DROP TRIGGER IF EXISTS trg_rebanho_periodo_animal_entrada ON public.animais;
CREATE TRIGGER trg_rebanho_periodo_animal_entrada
  BEFORE INSERT OR UPDATE OF data_entrada ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_entrada');

DROP TRIGGER IF EXISTS trg_rebanho_periodo_historico_mov ON public.historico_movimentacao_animal;
CREATE TRIGGER trg_rebanho_periodo_historico_mov
  BEFORE INSERT OR UPDATE OF data_movimentacao ON public.historico_movimentacao_animal
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_movimentacao');

DROP TRIGGER IF EXISTS trg_rebanho_periodo_pasto_mov ON public.pasto_movimentacoes;
CREATE TRIGGER trg_rebanho_periodo_pasto_mov
  BEFORE INSERT OR UPDATE OF data_entrada ON public.pasto_movimentacoes
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_aberto('data_entrada');
