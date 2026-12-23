-- Lote 9 da análise de 22/12/2026 (F-01, F-02).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424100000_frota_custo_hora_completo.sql
-- NUNCA usar db push.

-- Leituras do medidor de todas as fontes (antes o custo-hora só enxergava o abastecimento).
CREATE OR REPLACE VIEW public.vw_frota_leituras WITH (security_invoker = true) AS
  SELECT maquina_id, data, valor_medidor, created_at FROM public.abastecimentos WHERE valor_medidor > 0
  UNION ALL
  SELECT maquina_id, data_inicio, valor_medidor, created_at FROM public.manutencao_frota WHERE valor_medidor > 0 AND status <> 'cancelled'
  UNION ALL
  SELECT maquina_id, data, leitura_medidor, created_at FROM public.frota_checklists WHERE leitura_medidor > 0
  UNION ALL
  SELECT maquina_id, data, medidor_inicial, created_at FROM public.frota_apontamentos WHERE medidor_inicial > 0
  UNION ALL
  SELECT maquina_id, data, medidor_final, created_at FROM public.frota_apontamentos WHERE medidor_final > 0;
GRANT SELECT ON public.vw_frota_leituras TO authenticated, service_role;
REVOKE ALL ON public.vw_frota_leituras FROM anon;

DO $m$
DECLARE d text := replace(pg_get_viewdef('public.vw_frota_custo_maquina'::regclass), E'\r', ''); n int; antes text;
BEGIN
  IF d LIKE '%consumo_intervalo%' THEN RETURN; END IF;
  -- as três leituras (contagem, primeira e última) passam a vir de todas as fontes
  antes := d;
  d := regexp_replace(d, 'FROM abastecimentos a(\s+WHERE \(\(a\.maquina_id = b\.maquina_id\) AND \(a\.valor_medidor IS NOT NULL\))', 'FROM vw_frota_leituras a\1', 'g');
  n := (length(d) - length(replace(d, 'vw_frota_leituras a', ''))) / length('vw_frota_leituras a');
  IF n <> 3 THEN RAISE EXCEPTION 'esperava 3 leituras, achei %', n; END IF;
  -- aluguel e juros do capital no período medido (aluguel só se não há conta da máquina no trecho)
  antes := d;
  d := regexp_replace(d, 'END AS despesas(\s+FROM ext e)', 'END AS despesas,
                CASE WHEN e.leituras >= 2 THEN COALESCE((
                  SELECT CASE WHEN EXISTS (SELECT 1 FROM contas_pagar c2 WHERE c2.maquina_id = q.id AND upper(COALESCE(c2.status, '''')) <> ''CANCELADO''
                                             AND fn_titulo_competencia(c2.data_emissao, c2.created_at) > e.t0 AND fn_titulo_competencia(c2.data_emissao, c2.created_at) <= e.t1)
                              THEN 0 ELSE COALESCE(q.aluguel_mensal, 0) * (e.t1 - e.t0) / 30.4 END
                       + COALESCE(q.valor_compra, 0) * (1 + COALESCE(e.residual_pct, 0) / 100.0) / 2 * COALESCE(q.taxa_juros_aa, 0) / 100.0 * (e.t1 - e.t0) / 365.0
                    FROM maquinas q WHERE q.id = e.maquina_id), 0) ELSE 0 END AS outros\1');
  IF d = antes THEN RAISE EXCEPTION 'calc não encontrado'; END IF;
  antes := d;
  d := replace(d, 'c.despesas,', 'c.despesas,
            c.outros,');
  d := replace(d, '+ despesas)', '+ despesas + outros)');
  IF d = antes THEN RAISE EXCEPTION 'totais não encontrados'; END IF;
  -- consumo médio do intervalo (L/h ou L/km), sem exigir tanque cheio; mesmas travas do custo
  antes := d;
  d := regexp_replace(d, '(round\(despesas, 2\) AS despesas_notas)', '\1,
    CASE WHEN motivo IS NULL AND litros > 0 THEN round(litros / uso_trecho, 2) ELSE NULL::numeric END AS consumo_intervalo,
    round(outros, 2) AS aluguel_juros');
  IF d = antes THEN RAISE EXCEPTION 'colunas finais não encontradas'; END IF;
  EXECUTE 'CREATE OR REPLACE VIEW public.vw_frota_custo_maquina WITH (security_invoker = true) AS ' || d;
END $m$;

-- D-F02: o custo do operador entra no rateio e na conciliação (fora do custo-hora, para não contar duas vezes).
DO $m$
DECLARE d text := replace(pg_get_viewdef('public.vw_frota_rateio'::regclass), E'\r', ''); antes text;
BEGIN
  IF d NOT LIKE '%custo_operador%' THEN
    antes := d;
    d := replace(d, 'COALESCE(sum(a.custo_total), (0)::numeric) AS custo,', 'COALESCE(sum(a.custo_total), (0)::numeric) + COALESCE(sum(a.custo_operador), (0)::numeric) AS custo,');
    IF d = antes THEN RAISE EXCEPTION 'rateio não encontrado'; END IF;
    EXECUTE 'CREATE OR REPLACE VIEW public.vw_frota_rateio WITH (security_invoker = true) AS ' || d;
  END IF;
  d := replace(pg_get_viewdef('public.vw_frota_conciliacao_mensal'::regclass), E'\r', '');
  IF d NOT LIKE '%custo_operador%' THEN
    antes := d;
    d := replace(d, 'COALESCE(sum(p.custo_total), (0)::numeric) AS custo_distribuido', 'COALESCE(sum(p.custo_total), (0)::numeric) + COALESCE(sum(p.custo_operador), (0)::numeric) AS custo_distribuido,
            COALESCE(sum(p.custo_operador), (0)::numeric) AS custo_operador');
    d := replace(d, 'COALESCE(ap.custo_distribuido, (0)::numeric) AS custo_distribuido', 'COALESCE(ap.custo_distribuido, (0)::numeric) AS custo_distribuido,
            COALESCE(ap.custo_operador, (0)::numeric) AS custo_operador');
    d := replace(d, '+ custo_depreciacao), 2) AS custo_real', '+ custo_depreciacao) + custo_operador, 2) AS custo_real');
    d := replace(d, '+ custo_depreciacao) - custo_distribuido), 2) AS diferenca', '+ custo_depreciacao) + custo_operador - custo_distribuido), 2) AS diferenca');
    IF d = antes OR d NOT LIKE '%+ custo_operador - custo_distribuido%' OR d NOT LIKE '%+ custo_operador, 2) AS custo_real%' THEN
      RAISE EXCEPTION 'conciliação não encontrada';
    END IF;
    EXECUTE 'CREATE OR REPLACE VIEW public.vw_frota_conciliacao_mensal WITH (security_invoker = true) AS ' || d;
  END IF;
END $m$;
