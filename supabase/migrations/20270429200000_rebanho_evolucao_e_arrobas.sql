-- LOTE 7 / REB-01 e REB-02: arrobas produzidas e evolução do rebanho por idade.
-- REB-02: o saldo inicial era contado na faixa de idade do FIM do mês; quem fazia aniversário aparecia em faixas
--   diferentes no fim de um mês e no começo do outro. Agora entra na faixa da abertura (ou da entrada), sai na faixa do
--   fim (ou da saída) e a passagem de faixa aparece em mudanca_entrada / mudanca_saida. Fechamentos já gravados não mudam.
-- REB-01: morte, roubo e doação somavam peso como se fossem produção. Só venda, abate e transferência somam; o que se
--   perdeu aparece à parte.
-- V-12: gado comprado que ainda não chegou fica fora das duas contas.
SET LOCAL lock_timeout = '8s';

-- Faixa de idade do rebanho na data (mesmas faixas da GTA/inventário).
CREATE OR REPLACE FUNCTION public.fn_era_rebanho(p_nascimento date, p_em date)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE
    WHEN p_nascimento IS NULL OR p_em IS NULL THEN 'N/I'
    WHEN m <= 12 THEN '0-12'
    WHEN m <= 24 THEN '13-24'
    WHEN m <= 36 THEN '25-36'
    ELSE '+36' END
  FROM (SELECT extract(year FROM age(p_em, p_nascimento)) * 12 + extract(month FROM age(p_em, p_nascimento)) AS m) x
$function$;
REVOKE ALL ON FUNCTION public.fn_era_rebanho(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_era_rebanho(date, date) TO authenticated, service_role;

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_rebanho_evolucao_calc(uuid,uuid,date,date)'::regprocedure)) <> 'bdb8f24e2a184f091d4b810072bae8ee' then
    raise exception 'fn_rebanho_evolucao_calc mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.rebanho_indicadores(uuid,date,date)'::regprocedure)) <> 'b09bf07e5d5cbd1aa5218c72e0ee5567' then
    raise exception 'rebanho_indicadores mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_rebanho_evolucao_calc(p_tenant uuid, p_fazenda_id uuid, p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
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
           AND upper(coalesce(a.status, '')) NOT IN ('EXCLUIDO', 'A_CHEGAR')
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
               -- faixa na abertura do período (ou na entrada, para quem entrou depois) e no fim (ou na saída)
               public.fn_era_rebanho(g.data_nascimento, GREATEST(p_ini - 1, LEAST(g.ini, COALESCE(g.fim, g.ini)))) AS era_ini,
               public.fn_era_rebanho(g.data_nascimento, LEAST(p_fim, COALESCE(g.fim, p_fim))) AS era_fim
          FROM seg g
         WHERE (p_fazenda_id IS NULL OR g.faz = p_fazenda_id)
    ),
    -- só quem esteve no rebanho em algum dia do período
    p AS (
        SELECT * FROM s WHERE s.ini_c <= p_fim AND (s.fim IS NULL OR s.fim >= p_ini)
    ),
    abre AS (
        SELECT s.sexo, s.era_ini AS era,
               count(*) FILTER (WHERE s.ini_c <= p_ini - 1) AS saldo_inicial,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia
                                 AND upper(coalesce(s.origem, '')) LIKE 'NASC%') AS nascimentos,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NOT NULL) AS compras,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND s.veio_por_transferencia) AS transferencias_entrada,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NULL) AS outras_entradas,
               count(*) FILTER (WHERE s.era_ini <> s.era_fim) AS mudanca_saida
          FROM p s
         GROUP BY s.sexo, s.era_ini
    ),
    fecha AS (
        SELECT s.sexo, s.era_fim AS era,
               count(*) FILTER (WHERE s.era_ini <> s.era_fim) AS mudanca_entrada,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'MORTE') AS mortes,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'VENDA') AS vendas,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo IN ('ABATE', 'ABATE_INTERNO')) AS abates,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia AND s.baixa_tipo = 'ROUBO_EXTRAVIO') AS extravios,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND (s.sai_por_transferencia OR s.baixa_tipo = 'TRANSFERENCIA')) AS transferencias_saida,
               count(*) FILTER (WHERE s.fim BETWEEN p_ini AND p_fim AND NOT s.sai_por_transferencia
                                 AND coalesce(s.baixa_tipo, '') NOT IN ('MORTE', 'VENDA', 'ABATE', 'ABATE_INTERNO', 'ROUBO_EXTRAVIO', 'TRANSFERENCIA')) AS outras_saidas,
               count(*) FILTER (WHERE s.fim IS NULL OR s.fim > p_fim) AS saldo_final
          FROM p s
         GROUP BY s.sexo, s.era_fim
    ),
    c AS (
        SELECT k.sexo, k.era,
               coalesce(a.saldo_inicial, 0) AS saldo_inicial, coalesce(a.nascimentos, 0) AS nascimentos,
               coalesce(a.compras, 0) AS compras, coalesce(a.transferencias_entrada, 0) AS transferencias_entrada,
               coalesce(a.outras_entradas, 0) AS outras_entradas, coalesce(a.mudanca_saida, 0) AS mudanca_saida,
               coalesce(z.mudanca_entrada, 0) AS mudanca_entrada, coalesce(z.mortes, 0) AS mortes,
               coalesce(z.vendas, 0) AS vendas, coalesce(z.abates, 0) AS abates, coalesce(z.extravios, 0) AS extravios,
               coalesce(z.transferencias_saida, 0) AS transferencias_saida, coalesce(z.outras_saidas, 0) AS outras_saidas,
               coalesce(z.saldo_final, 0) AS saldo_final
          FROM (SELECT sexo, era FROM abre UNION SELECT sexo, era FROM fecha) k
          LEFT JOIN abre a ON a.sexo IS NOT DISTINCT FROM k.sexo AND a.era = k.era
          LEFT JOIN fecha z ON z.sexo IS NOT DISTINCT FROM k.sexo AND z.era = k.era
    )
    SELECT coalesce(jsonb_agg(
             jsonb_build_object(
               'sexo', coalesce(c.sexo, '?'), 'era', c.era,
               'saldo_inicial', c.saldo_inicial, 'nascimentos', c.nascimentos, 'compras', c.compras,
               'transferencias_entrada', c.transferencias_entrada, 'outras_entradas', c.outras_entradas,
               'mudanca_entrada', c.mudanca_entrada, 'mudanca_saida', c.mudanca_saida,
               'mortes', c.mortes, 'vendas', c.vendas, 'abates', c.abates, 'extravios', c.extravios,
               'transferencias_saida', c.transferencias_saida, 'outras_saidas', c.outras_saidas,
               'saldo_final', c.saldo_final,
               'diferenca', c.saldo_inicial + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas
                            + c.mudanca_entrada - c.mudanca_saida
                            - c.mortes - c.vendas - c.abates - c.extravios - c.transferencias_saida - c.outras_saidas
                            - c.saldo_final)
             ORDER BY c.sexo, c.era), '[]'::jsonb)
      INTO v_linhas
      FROM c
     WHERE c.saldo_inicial + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas + c.mudanca_entrada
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
                     'mudanca_entrada', coalesce(sum((l->>'mudanca_entrada')::int), 0),
                     'mudanca_saida', coalesce(sum((l->>'mudanca_saida')::int), 0),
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
$function$;

CREATE OR REPLACE FUNCTION public.rebanho_indicadores(p_fazenda_id uuid, p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_tenant_efetivo();
    v_evo      jsonb;
    v_tot      jsonb;
    v_rend     numeric;
    v_area     numeric;
    v_dias     int;
    v_saldo_i  numeric;
    v_saldo_f  numeric;
    v_entradas numeric;
    v_mortes   numeric;
    v_vendas   numeric;
    v_abates   numeric;
    v_medio    numeric;
    v_mort_cat jsonb;
    v_anim     jsonb;
    v_ua_media numeric;
    v_ua_conf  numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;

    -- contagens por sexo x era (valida o período: data final não pode ser anterior à inicial)
    v_evo := public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim);
    v_tot := v_evo->'totais';
    v_dias := (p_fim - p_ini) + 1;

    -- BOV-A-02: cada animal entra com o rendimento da fazenda dele; na visão consolidada o percentual
    -- informado é a média ponderada pelo peso.
    v_rend := public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    SELECT coalesce(sum(p.area), 0) INTO v_area
      FROM public.pastos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    v_saldo_i  := (v_tot->>'saldo_inicial')::numeric;
    v_saldo_f  := (v_tot->>'saldo_final')::numeric;
    v_entradas := (v_tot->>'nascimentos')::numeric + (v_tot->>'compras')::numeric
                  + (v_tot->>'transferencias_entrada')::numeric + (v_tot->>'outras_entradas')::numeric;
    v_mortes   := (v_tot->>'mortes')::numeric;
    v_vendas   := (v_tot->>'vendas')::numeric;
    v_abates   := (v_tot->>'abates')::numeric;
    v_medio    := (v_saldo_i + v_saldo_f) / 2;

    -- mortalidade por sexo x era
    SELECT coalesce(jsonb_agg(jsonb_build_object(
               'sexo', l->>'sexo', 'era', l->>'era',
               'mortes', (l->>'mortes')::int,
               'base', b.base,
               'taxa_pct', CASE WHEN b.base > 0 THEN round((l->>'mortes')::numeric / b.base * 100, 2) END)
             ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
      INTO v_mort_cat
      FROM jsonb_array_elements(v_evo->'linhas') l
      CROSS JOIN LATERAL (SELECT ((l->>'saldo_inicial')::int + (l->>'nascimentos')::int + (l->>'compras')::int
                                  + (l->>'transferencias_entrada')::int + (l->>'outras_entradas')::int
                                  + (l->>'mudanca_entrada')::int) AS base) b
     WHERE (l->>'mortes')::int > 0 OR b.base > 0;

    -- por animal: pesos, lotação, causas, idade e peso de quem saiu por venda/abate
    WITH an0 AS (
        SELECT a.id, a.data_nascimento, a.baixa_tipo, a.baixa_causa, upper(coalesce(a.status, '')) AS st,
               a.peso_atual, a.peso_inicial, a.baixa_peso_kg, a.lote_id, a.fazenda_id, false AS veio_transf,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) NOT IN ('EXCLUIDO', 'A_CHEGAR')
    ),
    -- Por fazenda, cada permanência é um trecho (igual à evolução): o ganho fica na fazenda em que aconteceu
    tr AS (
        SELECT h.animal_id, (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d,
               h.fazenda_origem_id AS fo, h.fazenda_id AS fd,
               row_number() OVER (PARTITION BY h.animal_id ORDER BY h.data_movimentacao, h.created_at) AS n
          FROM public.historico_movimentacao_animal h
         WHERE h.tenant_id = v_tenant AND p_fazenda_id IS NOT NULL
           AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
    ),
    seg AS (
        SELECT b.id, b.data_nascimento,
               CASE WHEN t1.d IS NOT NULL THEN 'TRANSFERENCIA' ELSE b.baixa_tipo END AS baixa_tipo,
               CASE WHEN t1.d IS NULL THEN b.baixa_causa END AS baixa_causa,
               CASE WHEN t1.d IS NOT NULL THEN 'TRANSFERIDO' ELSE b.st END AS st,
               b.peso_atual, b.peso_inicial, CASE WHEN t1.d IS NULL THEN b.baixa_peso_kg END AS baixa_peso_kg, b.lote_id,
               COALESCE(t1.fo, b.fazenda_id) AS fazenda_id, false AS veio_transf, COALESCE(t1.d, b.saida) AS saida, b.entrada
          FROM an0 b LEFT JOIN tr t1 ON t1.animal_id = b.id AND t1.n = 1
        UNION ALL
        SELECT b.id, b.data_nascimento,
               CASE WHEN t2.d IS NOT NULL THEN 'TRANSFERENCIA' ELSE b.baixa_tipo END,
               CASE WHEN t2.d IS NULL THEN b.baixa_causa END,
               CASE WHEN t2.d IS NOT NULL THEN 'TRANSFERIDO' ELSE b.st END,
               b.peso_atual, b.peso_inicial, CASE WHEN t2.d IS NULL THEN b.baixa_peso_kg END, b.lote_id,
               t.fd, true, COALESCE(t2.d, b.saida), t.d
          FROM an0 b JOIN tr t ON t.animal_id = b.id LEFT JOIN tr t2 ON t2.animal_id = b.id AND t2.n = t.n + 1
    ),
    an AS (
        SELECT g.*, public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, g.fazenda_id) AS rc
          FROM seg g
         WHERE p_fazenda_id IS NULL OR g.fazenda_id = p_fazenda_id
    ),
    -- mesma proteção da evolução: entrada nunca depois da saída
    an2 AS (
        SELECT an.*, LEAST(an.entrada, COALESCE(an.saida, an.entrada)) AS ini_c FROM an
    ),
    fin AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_fim
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_fim AND (x.saida IS NULL OR x.saida > p_fim)
    ),
    ini AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_ini - 1
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_inicial, 0), nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_ini - 1 AND (x.saida IS NULL OR x.saida > p_ini - 1)
    ),
    ent AS (
        SELECT x.id, x.rc,
               COALESCE(CASE WHEN x.veio_transf THEN (SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.ini_c
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1) END,
                        nullif(x.peso_inicial, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0
                                 ORDER BY p.data_pesagem ASC, p.created_at ASC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c BETWEEN p_ini AND p_fim
    ),
    sai AS (
        SELECT x.id, x.rc, x.baixa_tipo, x.baixa_causa, x.data_nascimento, x.saida,
               -- REB-01: só é produção o que saiu vendido, abatido ou transferido; morte, roubo e doação são perda
               CASE WHEN nullif(x.baixa_tipo, '') IS NULL THEN x.st IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO')
                    ELSE x.baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO', 'TRANSFERENCIA') END AS produz,
               COALESCE(nullif(x.baixa_peso_kg, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.saida
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.saida BETWEEN p_ini AND p_fim
    ),
    meses AS (
        SELECT LEAST((date_trunc('month', m) + interval '1 month - 1 day')::date, p_fim) AS d
          FROM generate_series(date_trunc('month', p_ini)::date, p_fim, interval '1 month') m
    ),
    -- quem está em confinamento não ocupa pasto: fica fora da lotação por hectare
    ua AS (
        SELECT ms.d,
               coalesce(sum(coalesce(nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0))
                        FILTER (WHERE NOT x.confinado), 0) / 450.0 AS ua,
               coalesce(sum(coalesce(nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0))
                        FILTER (WHERE x.confinado), 0) / 450.0 AS ua_conf
          FROM meses ms
          LEFT JOIN LATERAL (
              SELECT a2.*, EXISTS (
                         SELECT 1 FROM public.confinamento c
                          WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL AND c.lote_id = a2.lote_id
                            AND c.data_inicio <= ms.d AND (c.data_fim IS NULL OR c.data_fim >= ms.d)) AS confinado
                FROM an2 a2
               WHERE a2.ini_c <= ms.d AND (a2.saida IS NULL OR a2.saida > ms.d)
          ) x ON true
         GROUP BY ms.d
    ),
    com AS (
        SELECT * FROM sai WHERE baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO')
    )
    SELECT jsonb_build_object(
        'peso_final_kg',   (SELECT coalesce(sum(w), 0) FROM fin),
        'peso_inicial_kg', (SELECT coalesce(sum(w), 0) FROM ini),
        'peso_entradas_kg',(SELECT coalesce(sum(w), 0) FROM ent),
        'peso_saidas_kg',  (SELECT coalesce(sum(w), 0) FROM sai WHERE produz),
        'perda_morte_carcaca_kg', (SELECT coalesce(sum(w * rc), 0) / 100.0 FROM sai WHERE baixa_tipo = 'MORTE'),
        'perda_outras_carcaca_kg', (SELECT coalesce(sum(w * rc), 0) / 100.0 FROM sai WHERE NOT produz AND coalesce(baixa_tipo, '') <> 'MORTE'),
        'carcaca_kg',      (SELECT coalesce(sum(w * rc), 0) FROM fin) / 100.0 + (SELECT coalesce(sum(w * rc), 0) FROM sai WHERE produz) / 100.0
                           - (SELECT coalesce(sum(w * rc), 0) FROM ini) / 100.0 - (SELECT coalesce(sum(w * rc), 0) FROM ent) / 100.0,
        'rend_medio',      (SELECT round(sum(w * rc) / NULLIF(sum(w), 0), 1)
                              FROM (SELECT w, rc FROM fin UNION ALL SELECT w, rc FROM sai) r),
        'ua_media',        (SELECT avg(ua) FROM ua),
        'ua_conf_media',   (SELECT avg(ua_conf) FROM ua),
        'ua_meses',        (SELECT coalesce(jsonb_agg(jsonb_build_object('data', d, 'ua', round(ua, 3)) ORDER BY d), '[]'::jsonb) FROM ua),
        'causas',          (SELECT coalesce(jsonb_agg(jsonb_build_object('causa', c.causa, 'cabecas', c.n) ORDER BY c.n DESC, c.causa), '[]'::jsonb)
                              FROM (SELECT coalesce(nullif(btrim(s.baixa_causa), ''), 'Não informada') AS causa, count(*) AS n
                                      FROM sai s WHERE s.baixa_tipo = 'MORTE' GROUP BY 1) c),
        'com_cabecas',     (SELECT count(*) FROM com),
        'com_com_idade',   (SELECT count(*) FROM com WHERE data_nascimento IS NOT NULL),
        'com_idade_meses', (SELECT round(avg((saida - data_nascimento) / 30.4375), 1) FROM com WHERE data_nascimento IS NOT NULL),
        'com_peso_kg',     (SELECT round(avg(w), 1) FROM com WHERE w > 0)
    ) INTO v_anim;

    v_ua_media := (v_anim->>'ua_media')::numeric;
    v_ua_conf := (v_anim->>'ua_conf_media')::numeric;
    v_rend := COALESCE((v_anim->>'rend_medio')::numeric, v_rend);

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim, 'dias', v_dias,
        'rendimento_carcaca_pct', v_rend,
        'area_pastos_ha', v_area,
        'sem_data_saida', (v_evo->>'sem_data_saida')::int,
        'estoque', jsonb_build_object(
            'linhas', (SELECT coalesce(jsonb_agg(jsonb_build_object('sexo', l->>'sexo', 'era', l->>'era',
                                                                    'cabecas', (l->>'saldo_final')::int)
                                                 ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
                         FROM jsonb_array_elements(v_evo->'linhas') l
                        WHERE (l->>'saldo_final')::int > 0),
            'total', v_saldo_f),
        'mortalidade', jsonb_build_object(
            'mortes', v_mortes,
            'base', v_saldo_i + v_entradas,
            'taxa_pct', CASE WHEN v_saldo_i + v_entradas > 0 THEN round(v_mortes / (v_saldo_i + v_entradas) * 100, 2) END,
            'por_categoria', v_mort_cat,
            'por_causa', v_anim->'causas'),
        'desfrute', jsonb_build_object(
            'vendas', v_vendas, 'abates', v_abates,
            'saldo_inicial', v_saldo_i, 'saldo_final', v_saldo_f,
            'rebanho_medio', v_medio,
            'taxa_pct', CASE WHEN v_medio > 0 THEN round((v_vendas + v_abates) / v_medio * 100, 2) END),
        'lotacao', jsonb_build_object(
            'ua_media', round(v_ua_media, 3),
            'ua_confinada_media', round(v_ua_conf, 3),
            'area_ha', v_area,
            'ua_por_ha', CASE WHEN v_area > 0 THEN round(v_ua_media / v_area, 4) END,
            'meses', v_anim->'ua_meses'),
        'arrobas', jsonb_build_object(
            'peso_final_kg', round((v_anim->>'peso_final_kg')::numeric, 1),
            'peso_saidas_kg', round((v_anim->>'peso_saidas_kg')::numeric, 1),
            'peso_inicial_kg', round((v_anim->>'peso_inicial_kg')::numeric, 1),
            'peso_entradas_kg', round((v_anim->>'peso_entradas_kg')::numeric, 1),
            'ganho_kg', round((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                              - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric, 1),
            'total', round((v_anim->>'carcaca_kg')::numeric / 15, 2),
            'perdidas_morte', round((v_anim->>'perda_morte_carcaca_kg')::numeric / 15, 2),
            'perdidas_outras', round((v_anim->>'perda_outras_carcaca_kg')::numeric / 15, 2),
            'por_ha', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area, 3) END,
            'por_ha_ano', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area * 365.0 / v_dias, 3) END),
        'saidas_comerciais', jsonb_build_object(
            'cabecas', (v_anim->>'com_cabecas')::int,
            'cabecas_com_idade', (v_anim->>'com_com_idade')::int,
            'idade_media_meses', v_anim->'com_idade_meses',
            'peso_medio_kg', v_anim->'com_peso_kg')
    );
END
$function$;
