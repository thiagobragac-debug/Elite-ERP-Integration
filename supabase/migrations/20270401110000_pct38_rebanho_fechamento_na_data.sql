-- PCT-38 / INT-21 (cont.) e INT-24: contagem de cabecas do Custo por Lote com a definicao unica de rebanho e
-- fechamento do rebanho com a foto da DATA-LIMITE (nao do dia do clique).
--  * financeiro_custo_por_lote: cabecas = animais no rebanho (fn_no_rebanho), nao so ATIVO.
--  * rebanho_fechar_periodo: cabecas_ativas = saldo final do mes (fn_rebanho_evolucao_calc), com a mesma regra de rebanho.
--    Fechar novembro em 10/12 passa a gravar o rebanho de 30/11 (antes incluia os 60 bois comprados em 5/12). Fechar o mesmo mes
--    duas vezes em dias diferentes grava o mesmo resumo.
-- Depende de 20270401100000 (fn_no_rebanho). Recriadas por inteiro a partir da definicao viva; guarda md5.
BEGIN;

-- financeiro_custo_por_lote(uuid)
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.financeiro_custo_por_lote(uuid)'::regprocedure)) <> 'c052db87c2f3c690fbbc78fca9fc5c4e' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de financeiro_custo_por_lote(uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.financeiro_custo_por_lote(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, status text, cabecas bigint, despesas numeric, receitas numeric, custo_por_cabeca numeric, resultado numeric, despesas_em_aberto numeric, cabecas_entraram bigint, perdas_qtd bigint, custo_aquisicao numeric, custo_nutricao numeric, custo_sanidade numeric, custo_outros numeric, custo_perdas numeric, custo_animais numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH desp AS (
        SELECT x.l, sum(CASE WHEN x.st = 'PAGO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) pago,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_pagar c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_pagar c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'PAGAR'
          ) x GROUP BY x.l
    ), rec AS (
        SELECT x.l, sum(CASE WHEN x.st = 'RECEBIDO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) recebido,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_receber c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_receber c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'RECEBER'
          ) x GROUP BY x.l
    ), cab AS (
        -- Motor único: os animais que passaram pelo lote (vivos, vendidos, abatidos e baixados).
        SELECT r.lote_id AS l,
               count(*) AS entraram,
               count(*) FILTER (WHERE r.e_perda) AS perdas_qtd,
               sum(r.aquisicao) AS aquis,
               sum(r.nutricao) AS nut,
               sum(r.sanidade) AS san,
               sum(r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas) AS outros,
               sum(r.total) FILTER (WHERE r.e_perda) AS perdas,
               sum(r.total) AS total
          FROM public.custo_animais_resumo(v_tenant) r
         WHERE r.lote_id IS NOT NULL
         GROUP BY r.lote_id
    )
    SELECT l.id, l.nome, l.status,
           (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status)),
           round(COALESCE(d.pago, 0) + COALESCE(d.aberto, 0), 2),
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0), 2),
           CASE WHEN COALESCE(c.entraram, 0) > 0 THEN round(c.total / c.entraram, 2) END,
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0) - COALESCE(d.pago, 0) - COALESCE(d.aberto, 0), 2),
           round(COALESCE(d.aberto, 0), 2),
           COALESCE(c.entraram, 0),
           COALESCE(c.perdas_qtd, 0),
           round(COALESCE(c.aquis, 0), 2),
           round(COALESCE(c.nut, 0), 2),
           round(COALESCE(c.san, 0), 2),
           round(COALESCE(c.outros, 0), 2),
           round(COALESCE(c.perdas, 0), 2),
           round(COALESCE(c.total, 0), 2)
      FROM public.lotes l
      LEFT JOIN desp d ON d.l = l.id
      LEFT JOIN rec r ON r.l = l.id
      LEFT JOIN cab c ON c.l = l.id
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND (d.l IS NOT NULL OR r.l IS NOT NULL OR c.l IS NOT NULL)
     ORDER BY COALESCE(c.total, 0) + COALESCE(d.pago, 0) + COALESCE(d.aberto, 0) DESC;
END $function$;

-- rebanho_fechar_periodo(uuid,integer,integer)
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.rebanho_fechar_periodo(uuid,integer,integer)'::regprocedure)) <> '4f851606977c601eb76e0608b190bfd0' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de rebanho_fechar_periodo(uuid,integer,integer) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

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
    'cabecas_ativas', coalesce((v_evo->'totais'->>'saldo_final')::int, 0), /* PCT-38/INT-24: saldo na data-limite, nao a contagem do dia do clique */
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

COMMIT;
