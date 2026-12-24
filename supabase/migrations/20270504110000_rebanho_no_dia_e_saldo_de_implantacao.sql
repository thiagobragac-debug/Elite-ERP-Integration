-- Lote 14 (REB-06 e REB-10): lotação de mês passado com o peso e o lote daquele dia; rebanho que a fazenda já tinha
-- aparece na evolução como saldo de implantação, não como nascimento ou outra entrada.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_rebanho_evolucao_calc(uuid,uuid,date,date)', '66347cfca56b7f12538b9d3f94c4682c'),
    ('public.rebanho_indicadores(uuid,date,date)', 'bbf89b0279498f636d2a9056894f5404'),
    ('public.rpc_importar_animais(uuid,uuid,jsonb)', '798fa9d0bfdc56009f8cf9c8075f5e73')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS implantacao boolean NOT NULL DEFAULT false;
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS implantacao_em date;
COMMENT ON COLUMN public.animais.implantacao IS 'Animal que a fazenda já tinha quando começou a usar o sistema (saldo de implantação)';
CREATE INDEX IF NOT EXISTS ix_historico_mov_animal_data ON public.historico_movimentacao_animal (tenant_id, animal_id, data_movimentacao);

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
               a.baixa_tipo, upper(coalesce(a.status, '')) AS status, a.implantacao,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               -- REB-10: rebanho que a fazenda já tinha entra no dia em que foi cadastrado, não no dia em que nasceu
               COALESCE(CASE WHEN a.implantacao THEN COALESCE(a.implantacao_em, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) END,
                        a.data_entrada, lc.data_chegada, lc.data_compra,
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
               false AS veio_por_transferencia, b.implantacao
          FROM base b
        UNION ALL
        -- trechos seguintes (um por transferência)
        SELECT b.id, b.sexo, b.data_nascimento, b.origem, b.lote_compra_id, b.baixa_tipo,
               t.fd,
               t.d,
               COALESCE((SELECT t2.d FROM tr t2 WHERE t2.animal_id = b.id AND t2.n = t.n + 1), b.saida),
               EXISTS (SELECT 1 FROM tr t2 WHERE t2.animal_id = b.id AND t2.n = t.n + 1),
               true, false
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
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND s.implantacao) AS implantacao,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND NOT s.implantacao
                                 AND upper(coalesce(s.origem, '')) LIKE 'NASC%') AS nascimentos,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND NOT s.implantacao
                                 AND upper(coalesce(s.origem, '')) NOT LIKE 'NASC%' AND s.lote_compra_id IS NOT NULL) AS compras,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND s.veio_por_transferencia) AS transferencias_entrada,
               count(*) FILTER (WHERE s.ini_c BETWEEN p_ini AND p_fim AND NOT s.veio_por_transferencia AND NOT s.implantacao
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
               coalesce(a.saldo_inicial, 0) AS saldo_inicial, coalesce(a.implantacao, 0) AS implantacao, coalesce(a.nascimentos, 0) AS nascimentos,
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
               'saldo_inicial', c.saldo_inicial, 'implantacao', c.implantacao, 'nascimentos', c.nascimentos, 'compras', c.compras,
               'transferencias_entrada', c.transferencias_entrada, 'outras_entradas', c.outras_entradas,
               'mudanca_entrada', c.mudanca_entrada, 'mudanca_saida', c.mudanca_saida,
               'mortes', c.mortes, 'vendas', c.vendas, 'abates', c.abates, 'extravios', c.extravios,
               'transferencias_saida', c.transferencias_saida, 'outras_saidas', c.outras_saidas,
               'saldo_final', c.saldo_final,
               'diferenca', c.saldo_inicial + c.implantacao + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas
                            + c.mudanca_entrada - c.mudanca_saida
                            - c.mortes - c.vendas - c.abates - c.extravios - c.transferencias_saida - c.outras_saidas
                            - c.saldo_final)
             ORDER BY c.sexo, c.era), '[]'::jsonb)
      INTO v_linhas
      FROM c
     WHERE c.saldo_inicial + c.implantacao + c.nascimentos + c.compras + c.transferencias_entrada + c.outras_entradas + c.mudanca_entrada
           + c.mortes + c.vendas + c.abates + c.extravios + c.transferencias_saida + c.outras_saidas + c.saldo_final > 0;

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim,
        'linhas', v_linhas,
        'totais', (SELECT jsonb_build_object(
                     'saldo_inicial', coalesce(sum((l->>'saldo_inicial')::int), 0),
                     'implantacao', coalesce(sum((l->>'implantacao')::int), 0),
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
    v_tem_conf boolean;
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
    v_tem_conf := EXISTS (SELECT 1 FROM public.confinamento c WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL
                             AND c.data_inicio <= p_fim AND (c.data_fim IS NULL OR c.data_fim >= p_ini));

    -- BOV-A-02: cada animal entra com o rendimento da fazenda dele; na visão consolidada o percentual
    -- informado é a média ponderada pelo peso.
    v_rend := public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    SELECT coalesce(sum(p.area), 0) INTO v_area
      FROM public.pastos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    v_saldo_i  := (v_tot->>'saldo_inicial')::numeric;
    v_saldo_f  := (v_tot->>'saldo_final')::numeric;
    v_entradas := (v_tot->>'implantacao')::numeric + (v_tot->>'nascimentos')::numeric + (v_tot->>'compras')::numeric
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
      CROSS JOIN LATERAL (SELECT ((l->>'saldo_inicial')::int + (l->>'implantacao')::int + (l->>'nascimentos')::int + (l->>'compras')::int
                                  + (l->>'transferencias_entrada')::int + (l->>'outras_entradas')::int
                                  + (l->>'mudanca_entrada')::int) AS base) b
     WHERE (l->>'mortes')::int > 0 OR b.base > 0;

    -- por animal: pesos, lotação, causas, idade e peso de quem saiu por venda/abate
    WITH an0 AS (
        SELECT a.id, a.data_nascimento, a.baixa_tipo, a.baixa_causa, upper(coalesce(a.status, '')) AS st,
               a.peso_atual, a.peso_inicial, a.baixa_peso_kg, COALESCE(a.lote_id, a.lote_saida_id) AS lote_id, a.fazenda_id, false AS veio_transf,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(CASE WHEN a.implantacao THEN COALESCE(a.implantacao_em, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) END,
                        a.data_entrada, lc.data_chegada, lc.data_compra,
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
    -- REB-06: em mês passado vale o peso e o lote que o animal tinha naquele dia, não os de hoje.
    -- Quem está em confinamento não ocupa pasto: fica fora da lotação por hectare
    ua AS (
        SELECT ms.d,
               coalesce(sum(x.peso_no_dia) FILTER (WHERE NOT x.confinado), 0) / 450.0 AS ua,
               coalesce(sum(x.peso_no_dia) FILTER (WHERE x.confinado), 0) / 450.0 AS ua_conf
          FROM meses ms
          LEFT JOIN LATERAL (
              SELECT COALESCE((SELECT p.peso FROM public.pesagens p
                                WHERE p.tenant_id = v_tenant AND p.animal_id = a2.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= ms.d
                                ORDER BY p.data_pesagem DESC LIMIT 1),
                              nullif(a2.peso_inicial, 0), nullif(a2.peso_atual, 0), 0) AS peso_no_dia,
                     v_tem_conf AND EXISTS (
                         SELECT 1 FROM public.confinamento c
                          WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL AND c.lote_id = COALESCE(
                                (SELECT h.lote_destino_id FROM public.historico_movimentacao_animal h
                                  WHERE h.tenant_id = v_tenant AND h.animal_id = a2.id
                                    AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= ms.d
                                  ORDER BY h.data_movimentacao DESC, h.created_at DESC LIMIT 1),
                                (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                  WHERE h.tenant_id = v_tenant AND h.animal_id = a2.id
                                    AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > ms.d
                                  ORDER BY h.data_movimentacao, h.created_at LIMIT 1),
                                a2.lote_id)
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

CREATE OR REPLACE FUNCTION public.rpc_importar_animais(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n       int;
    v_erros   jsonb;
    v_vagas   jsonb;
    v_imp     int := 0;
    v_id      uuid;
    v_faz     uuid;
    v_cat     text;
    v_recalc  int := 0;
    v_created timestamptz;
    r         record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para importar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para importar os animais.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para este usuário.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 500 THEN
        RAISE EXCEPTION 'Envie no máximo 500 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- ── Passo 1: valida tudo sem gravar ────────────────────────────────────────
    WITH l AS (
        SELECT x.*, count(*) OVER (PARTITION BY upper(btrim(x.brinco))) AS repetido
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text)
    ), e AS (
        SELECT l.linha, l.brinco, 'Brinco obrigatório.' AS erro
          FROM l WHERE nullif(btrim(l.brinco), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco muito longo (máximo 40 caracteres).'
          FROM l WHERE length(btrim(l.brinco)) > 40
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL AND l.repetido > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal vivo com este brinco nesta fazenda.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          /*pct13-brinco*/ AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda_id
                          AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR')
                          AND upper(btrim(a.brinco)) = upper(btrim(l.brinco)))
        UNION ALL
        SELECT l.linha, l.brinco, 'Sexo inválido (use M ou F).'
          FROM l WHERE l.sexo IS NULL OR upper(btrim(l.sexo)) NOT IN ('M', 'F')
        UNION ALL
        SELECT l.linha, l.brinco, 'Raça obrigatória.'
          FROM l WHERE nullif(btrim(l.raca), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de nascimento no futuro.'
          FROM l WHERE l.data_nascimento > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Peso fora da faixa aceita (5 a 1500 kg).'
          FROM l WHERE l.peso_atual IS NOT NULL AND (l.peso_atual < 5 OR l.peso_atual > 1500)
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem no futuro.'
          FROM l WHERE l.data_pesagem > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada no futuro.'
          FROM l WHERE l.data_entrada > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada anterior ao nascimento.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_entrada < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior à data de entrada.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_pesagem IS NOT NULL
           AND l.data_pesagem < l.data_entrada
        UNION ALL
        SELECT l.linha, l.brinco, 'Fêmea não pode ser marcada como castrada.'
          FROM l WHERE upper(btrim(coalesce(l.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE')
           AND upper(btrim(coalesce(l.sexo, ''))) = 'F'
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'
          FROM l WHERE l.data_pesagem IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_pesagem < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Valor de compra negativo.'
          FROM l WHERE l.valor_compra < 0
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) deve ter 15 dígitos.'
          FROM l WHERE nullif(btrim(l.brinco_eletronico), '') IS NOT NULL
           AND length(regexp_replace(l.brinco_eletronico, '\D', '', 'g')) <> 15
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) repetido neste lote de linhas.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND (SELECT count(*) FROM l l2
                 WHERE regexp_replace(coalesce(l2.brinco_eletronico, ''), '\D', '', 'g')
                     = regexp_replace(l.brinco_eletronico, '\D', '', 'g')) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco eletrônico (RFID) no rebanho.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g')
                            = regexp_replace(l.brinco_eletronico, '\D', '', 'g'))
        UNION ALL
        SELECT l.linha, l.brinco, 'Lote não encontrado, encerrado ou de outra fazenda.'
          FROM l WHERE l.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.lotes lt
                            WHERE lt.id = l.lote_id AND lt.tenant_id = p_tenant_id AND lt.deleted_at IS NULL
                              AND upper(coalesce(lt.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                              AND (lt.fazenda_id IS NULL OR lt.fazenda_id = p_fazenda_id))
        UNION ALL
        SELECT l.linha, l.brinco, 'Status inválido (use ATIVO ou QUARENTENA).'
          FROM l WHERE nullif(btrim(l.status), '') IS NOT NULL AND upper(btrim(l.status)) NOT IN ('ATIVO', 'QUARENTENA')
        UNION ALL
        SELECT l.linha, l.brinco, 'Número oficial repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND (SELECT count(*) FROM l l2 WHERE btrim(l2.id_oficial) = btrim(l.id_oficial)) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este número oficial no rebanho.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND btrim(a.id_oficial) = btrim(l.id_oficial))
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote aceita apenas ' || CASE WHEN upper(lt.sexo_permitido) = 'MACHO' THEN 'machos' ELSE 'fêmeas' END || '.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE upper(coalesce(lt.sexo_permitido, 'MISTO')) IN ('MACHO', 'FEMEA')
           AND upper(left(lt.sexo_permitido, 1)) <> upper(left(btrim(coalesce(l.sexo, '')), 1))
           AND NOT (nullif(btrim(l.mae_brinco), '') IS NOT NULL AND l.data_nascimento IS NOT NULL /*lote2-ao-pe*/
                    AND l.data_nascimento > (now() AT TIME ZONE 'America/Sao_Paulo')::date - interval '8 months')
        UNION ALL
        SELECT l.linha, l.brinco, 'Capacidade do lote excedida (' || lt.capacidade || ' cabeças).'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.capacidade, 0) > 0
           AND (SELECT count(*) FROM public.animais a
                 WHERE a.tenant_id = p_tenant_id AND a.lote_id = lt.id AND a.deleted_at IS NULL
                   AND a.status NOT IN ('ABATIDO', 'MORTO', 'VENDIDO'))
             + (SELECT count(*) FROM l l2 WHERE l2.lote_id = lt.id) > lt.capacidade
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote exige número oficial ou brinco eletrônico.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.exige_rastreabilidade, false)
           AND nullif(btrim(l.brinco_eletronico), '') IS NULL AND nullif(btrim(l.id_oficial), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Pasto não encontrado ou de outra fazenda.'
          FROM l WHERE l.pasto_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.pastos ps
                            WHERE ps.id = l.pasto_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                              AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id))
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', e.linha, 'brinco', e.brinco, 'erro', e.erro)
                              ORDER BY e.linha), '[]'::jsonb)
      INTO v_erros
      FROM e;

    IF jsonb_array_length(v_erros) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'importados', 0, 'erros', v_erros);
    END IF;

    -- ── Limite do plano ────────────────────────────────────────────────────────
    v_vagas := public.fn_animais_vagas(p_tenant_id);
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_n THEN
        RETURN jsonb_build_object(
            'ok', false,
            'importados', 0,
            'codigo', 'LIMITE_PLANO',
            'limite', (v_vagas->>'limite')::int,
            'usados', (v_vagas->>'usados')::int,
            'vagas', (v_vagas->>'vagas')::int,
            'erros', '[]'::jsonb
        );
    END IF;

    -- ── Passo 2: grava ─────────────────────────────────────────────────────────
    FOR r IN
        SELECT x.*
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text, categoria_fixa boolean, implantacao boolean)
         ORDER BY x.linha
    LOOP
        BEGIN
            v_created := now(); /*pct20-entrada: created_at não é mais falsificado*/

            INSERT INTO public.animais
                (tenant_id, fazenda_id, lote_id, pasto_id, brinco, brinco_eletronico, sexo, raca,
                 data_nascimento, peso_inicial, peso_atual, categoria, categoria_manual,
                 mae_brinco, pai_brinco, origem, valor_compra, observacao, status,
                 especie_id, aptidao_id, created_at, data_entrada, castrado,
                 nome, finalidade, pelagem, id_oficial, implantacao, implantacao_em)
            VALUES
                (p_tenant_id, p_fazenda_id, r.lote_id, r.pasto_id, btrim(r.brinco),
                 nullif(btrim(r.brinco_eletronico), ''), upper(btrim(r.sexo)), btrim(r.raca),
                 r.data_nascimento, r.peso_atual, r.peso_atual,
                 nullif(btrim(r.categoria), ''),
                 nullif(btrim(r.categoria), '') IS NOT NULL
                 AND (coalesce(r.categoria_fixa, false)
                      OR NOT public.fn_categoria_calculavel(r.categoria)
                      OR (btrim(r.categoria) IN ('Touro', 'Vaca')
                          AND (r.data_nascimento IS NULL OR r.data_nascimento < (v_hoje - interval '12 months')::date))
                      OR (btrim(r.categoria) = 'Novilha'
                          AND r.data_nascimento < (v_hoje - make_interval(months => public.fn_pecuaria_parametro(p_tenant_id, 'idadeVaca', 6, 120, 36, p_fazenda_id)::int))::date)),
                 nullif(btrim(r.mae_brinco), ''), nullif(btrim(r.pai_brinco), ''),
                 CASE
                   WHEN upper(coalesce(r.origem, '')) ~ '^(COMPRA|COMPRADO)' THEN 'Comprado'
                   WHEN upper(coalesce(r.origem, '')) ~ '^(NASC|CRIA)' THEN 'Nascido'
                   WHEN upper(coalesce(r.origem, '')) ~ '^DOA' THEN 'Doação'
                   ELSE 'Outro'
                 END, r.valor_compra,
                 nullif(btrim(r.observacao), ''), coalesce(nullif(upper(btrim(r.status)), ''), 'ATIVO'), 'bovino', 'corte', v_created,
                 coalesce(r.data_entrada,
                          CASE WHEN upper(coalesce(r.origem, '')) LIKE 'NASC%' THEN r.data_nascimento END,
                          r.data_pesagem, v_hoje),
                 upper(btrim(coalesce(r.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE'),
                 nullif(btrim(r.nome), ''), nullif(btrim(r.finalidade), ''), nullif(btrim(r.pelagem), ''),
                 nullif(btrim(r.id_oficial), ''), coalesce(r.implantacao, false), CASE WHEN r.implantacao THEN v_hoje END)
            RETURNING id, fazenda_id, categoria INTO v_id, v_faz, v_cat;
            IF nullif(btrim(r.categoria), '') IS NOT NULL AND v_cat IS DISTINCT FROM btrim(r.categoria) THEN
                v_recalc := v_recalc + 1;
            END IF;

            -- Histórico de movimentação e ocupação do pasto (antes a importação não deixava rastro)
            IF r.lote_id IS NOT NULL THEN
                INSERT INTO public.historico_movimentacao_animal
                    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
                     motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, r.lote_id, now(), 'Importação de rebanho',
                        false, false, auth.uid(), NULL);
            END IF;
            IF r.pasto_id IS NOT NULL THEN
                INSERT INTO public.pasto_movimentacoes
                    (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, r.pasto_id, v_hoje, 'Importação de rebanho', auth.uid());
            END IF;

            IF r.peso_atual IS NOT NULL THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, tipo, observacao)
                VALUES (p_tenant_id, v_faz, v_id, r.peso_atual, coalesce(r.data_pesagem, v_hoje), 'ENTRADA',
                        'Pesagem inicial — importação de rebanho');
            END IF;

            v_imp := v_imp + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Linha % (brinco %): %', r.linha, r.brinco, SQLERRM USING ERRCODE = 'P0001';
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'categorias_ajustadas', v_recalc, 'erros', '[]'::jsonb);
END;
$function$;

-- Para o rebanho importado antes desta opção existir: marca (ou desmarca) como saldo de implantação os animais da
-- importação de um dia, na fazenda escolhida. Não altera data de nascimento, origem nem histórico.
CREATE OR REPLACE FUNCTION public.rebanho_marcar_implantacao(p_fazenda_id uuid, p_ate date, p_marcar boolean DEFAULT true)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_n int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode definir o saldo de implantação.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NULL OR p_ate IS NULL OR p_ate > public.fn_hoje() THEN
        RAISE EXCEPTION 'Escolha a fazenda e uma data até hoje.' USING ERRCODE = 'P0001';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM public.periodos_rebanho rp WHERE rp.tenant_id = v_tenant AND rp.status = 'FECHADO'
                  AND (rp.fazenda_id IS NULL OR rp.fazenda_id = p_fazenda_id)) THEN
        RAISE EXCEPTION 'Há mês do rebanho fechado nesta fazenda: reabra os meses antes de mudar o saldo de implantação.' USING ERRCODE = 'P0001';
    END IF;
    -- só quem foi cadastrado à parte de compra e de parto registrados no sistema
    UPDATE public.animais a
       SET implantacao = coalesce(p_marcar, true),
           implantacao_em = CASE WHEN coalesce(p_marcar, true) THEN (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date END
     WHERE a.tenant_id = v_tenant AND a.fazenda_id = p_fazenda_id AND a.deleted_at IS NULL
       AND a.lote_compra_id IS NULL AND a.implantacao IS DISTINCT FROM coalesce(p_marcar, true)
       AND NOT (coalesce(a.origem, '') = 'Nascimento na fazenda')
       AND (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date <= p_ate;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, entity_id, description, new_data)
    VALUES (v_tenant, auth.uid(), 'SALDO_IMPLANTACAO', 'Fazenda', p_fazenda_id,
            v_n || CASE WHEN p_marcar THEN ' animais marcados' ELSE ' animais desmarcados' END || ' como saldo de implantação',
            jsonb_build_object('ate', p_ate, 'marcar', p_marcar, 'animais', v_n));
    RETURN v_n;
END;
$function$;
REVOKE ALL ON FUNCTION public.rebanho_marcar_implantacao(uuid, date, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rebanho_marcar_implantacao(uuid, date, boolean) TO authenticated, service_role;
