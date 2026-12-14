-- PCT-28: a conciliação mensal inclui as saídas de estoque da máquina no custo real (coluna nova custo_insumos, no fim).

-- Conciliação mensal por máquina (últimos 12 meses).
-- uso_medido = maior − menor leitura do mês (abastecimentos, OS, checklists e apontamentos).
CREATE OR REPLACE VIEW public.vw_frota_conciliacao_mensal WITH (security_invoker = true) AS
 WITH lim AS (
         SELECT date_trunc('month', (timezone('America/Sao_Paulo'::text, now())::date - interval '11 months'))::date AS ini
        ), leituras AS (
         SELECT a.maquina_id, date_trunc('month', a.data)::date AS mes, a.valor_medidor AS v
           FROM abastecimentos a, lim WHERE a.valor_medidor > 0 AND a.data >= lim.ini
         UNION ALL
         SELECT o.maquina_id, date_trunc('month', o.data_inicio)::date, o.valor_medidor
           FROM manutencao_frota o, lim WHERE o.valor_medidor > 0 AND o.status <> 'cancelled' AND o.data_inicio >= lim.ini
         UNION ALL
         SELECT c.maquina_id, date_trunc('month', c.data)::date, c.leitura_medidor
           FROM frota_checklists c, lim WHERE c.leitura_medidor > 0 AND c.data >= lim.ini
         UNION ALL
         SELECT p.maquina_id, date_trunc('month', p.data)::date, p.medidor_inicial
           FROM frota_apontamentos p, lim WHERE p.medidor_inicial > 0 AND p.data >= lim.ini
         UNION ALL
         SELECT p.maquina_id, date_trunc('month', p.data)::date, p.medidor_final
           FROM frota_apontamentos p, lim WHERE p.medidor_final > 0 AND p.data >= lim.ini
        ), medido AS (
         SELECT maquina_id, mes, max(v) - min(v) AS uso_medido FROM leituras GROUP BY maquina_id, mes
        ), apontado AS (
         SELECT p.maquina_id, date_trunc('month', p.data)::date AS mes,
                sum(p.uso) AS uso_apontado, COALESCE(sum(p.custo_total), 0) AS custo_distribuido
           FROM frota_apontamentos p, lim WHERE p.data >= lim.ini GROUP BY 1, 2
        ), comb AS (
         SELECT a.maquina_id, date_trunc('month', a.data)::date AS mes, sum(a.valor_total) AS custo
           FROM abastecimentos a, lim WHERE a.data >= lim.ini GROUP BY 1, 2
        ), os AS (
         SELECT o.maquina_id, date_trunc('month', o.data_inicio)::date AS mes, sum(o.custo) AS custo
           FROM manutencao_frota o, lim WHERE o.status <> 'cancelled' AND o.data_inicio >= lim.ini GROUP BY 1, 2
        ), ins AS (
         -- saídas de estoque lançadas para a máquina (fora estornadas, peças de OS e combustível)
         SELECT s.maquina_id, date_trunc('month', s.data_movimentacao)::date AS mes, sum(s.quantidade * COALESCE(s.custo_unitario, 0)) AS custo
           FROM movimentacoes_estoque s, lim
          WHERE s.maquina_id IS NOT NULL AND s.tipo = 'SAIDA' AND s.deleted_at IS NULL AND s.data_movimentacao >= lim.ini
            AND COALESCE(s.observacao, '') NOT LIKE 'manutencao_item:%'
            AND COALESCE(s.observacao, '') NOT LIKE 'abastecimento_id:%'
            AND COALESCE(s.observacao, '') NOT LIKE 'estorno_de:%'
            AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x WHERE x.tenant_id = s.tenant_id AND x.observacao = ('estorno_de:' || s.id::text))
          GROUP BY 1, 2
        ), chaves AS (
         SELECT maquina_id, mes FROM medido
         UNION SELECT maquina_id, mes FROM apontado
         UNION SELECT maquina_id, mes FROM comb
         UNION SELECT maquina_id, mes FROM os
         UNION SELECT maquina_id, mes FROM ins
        ), calc AS (
         SELECT m.tenant_id, m.fazenda_id, m.id AS maquina_id, m.nome AS maquina_nome,
                public.fn_maquina_usa_km(m.tipo_medidor) AS usa_km, k.mes,
                COALESCE(md.uso_medido, 0) AS uso_medido,
                COALESCE(ap.uso_apontado, 0) AS uso_apontado,
                COALESCE(cb.custo, 0) AS custo_combustivel,
                COALESCE(os.custo, 0) AS custo_manutencao,
                COALESCE(ins.custo, 0) AS custo_insumos,
                COALESCE(md.uso_medido, 0) * public.fn_frota_depreciacao_unidade(m.id) AS custo_depreciacao,
                COALESCE(ap.custo_distribuido, 0) AS custo_distribuido
           FROM chaves k
             JOIN maquinas m ON m.id = k.maquina_id
             LEFT JOIN medido md ON md.maquina_id = k.maquina_id AND md.mes = k.mes
             LEFT JOIN apontado ap ON ap.maquina_id = k.maquina_id AND ap.mes = k.mes
             LEFT JOIN comb cb ON cb.maquina_id = k.maquina_id AND cb.mes = k.mes
             LEFT JOIN os ON os.maquina_id = k.maquina_id AND os.mes = k.mes
             LEFT JOIN ins ON ins.maquina_id = k.maquina_id AND ins.mes = k.mes
        )
 SELECT tenant_id, fazenda_id, maquina_id, maquina_nome, usa_km, mes,
    round(uso_medido, 1) AS uso_medido,
    round(uso_apontado, 1) AS uso_apontado,
    round(uso_medido - uso_apontado, 1) AS nao_apontado,
        CASE WHEN uso_medido > 0 THEN round(100 * (uso_medido - uso_apontado) / uso_medido, 1) END AS nao_apontado_pct,
    round(custo_combustivel, 2) AS custo_combustivel,
    round(custo_manutencao, 2) AS custo_manutencao,
    round(custo_depreciacao, 2) AS custo_depreciacao,
    round(custo_combustivel + custo_manutencao + custo_insumos + custo_depreciacao, 2) AS custo_real,
    round(custo_distribuido, 2) AS custo_distribuido,
    round(custo_combustivel + custo_manutencao + custo_insumos + custo_depreciacao - custo_distribuido, 2) AS diferenca,
    (uso_medido > 0 AND (uso_medido - uso_apontado) > 0.10 * uso_medido) AS sem_dono,
    round(custo_insumos, 2) AS custo_insumos
   FROM calc;
