-- PCT-36b: a conciliacao mensal so compara leituras da escala atual do medidor (apos uma troca, as antigas ficam de fora).
-- Recriada a partir da definicao viva de vw_frota_conciliacao_mensal.
CREATE OR REPLACE VIEW public.vw_frota_conciliacao_mensal WITH (security_invoker = true) AS
WITH lim AS (
         SELECT date_trunc('month'::text, timezone('America/Sao_Paulo'::text, now())::date - '11 mons'::interval)::date AS ini
        ), leituras AS (
         SELECT a.maquina_id,
            date_trunc('month'::text, a.data::timestamp with time zone)::date AS mes,
            a.valor_medidor AS v
           FROM abastecimentos a,
            lim
          WHERE a.valor_medidor > 0::numeric AND a.data >= lim.ini AND fn_frota_leitura_na_escala_atual(a.maquina_id, a.data, a.created_at)
        UNION ALL
         SELECT o.maquina_id,
            date_trunc('month'::text, o.data_inicio::timestamp with time zone)::date AS date_trunc,
            o.valor_medidor
           FROM manutencao_frota o,
            lim
          WHERE o.valor_medidor > 0::numeric AND o.status <> 'cancelled'::text AND o.data_inicio >= lim.ini AND fn_frota_leitura_na_escala_atual(o.maquina_id, o.data_inicio, o.created_at)
        UNION ALL
         SELECT c.maquina_id,
            date_trunc('month'::text, c.data::timestamp with time zone)::date AS date_trunc,
            c.leitura_medidor
           FROM frota_checklists c,
            lim
          WHERE c.leitura_medidor > 0::numeric AND c.data >= lim.ini AND fn_frota_leitura_na_escala_atual(c.maquina_id, c.data, c.created_at)
        UNION ALL
         SELECT p.maquina_id,
            date_trunc('month'::text, p.data::timestamp with time zone)::date AS date_trunc,
            p.medidor_inicial
           FROM frota_apontamentos p,
            lim
          WHERE p.medidor_inicial > 0::numeric AND p.data >= lim.ini AND fn_frota_leitura_na_escala_atual(p.maquina_id, p.data, p.created_at)
        UNION ALL
         SELECT p.maquina_id,
            date_trunc('month'::text, p.data::timestamp with time zone)::date AS date_trunc,
            p.medidor_final
           FROM frota_apontamentos p,
            lim
          WHERE p.medidor_final > 0::numeric AND p.data >= lim.ini AND fn_frota_leitura_na_escala_atual(p.maquina_id, p.data, p.created_at)
        ), medido AS (
         SELECT leituras.maquina_id,
            leituras.mes,
            max(leituras.v) - min(leituras.v) AS uso_medido
           FROM leituras
          GROUP BY leituras.maquina_id, leituras.mes
        ), apontado AS (
         SELECT p.maquina_id,
            date_trunc('month'::text, p.data::timestamp with time zone)::date AS mes,
            sum(p.uso) AS uso_apontado,
            COALESCE(sum(p.custo_total), 0::numeric) AS custo_distribuido
           FROM frota_apontamentos p,
            lim
          WHERE p.data >= lim.ini
          GROUP BY p.maquina_id, (date_trunc('month'::text, p.data::timestamp with time zone)::date)
        ), comb AS (
         SELECT a.maquina_id,
            date_trunc('month'::text, a.data::timestamp with time zone)::date AS mes,
            sum(a.valor_total) AS custo
           FROM abastecimentos a,
            lim
          WHERE a.data >= lim.ini
          GROUP BY a.maquina_id, (date_trunc('month'::text, a.data::timestamp with time zone)::date)
        ), os AS (
         SELECT o.maquina_id,
            date_trunc('month'::text, o.data_inicio::timestamp with time zone)::date AS mes,
            sum(o.custo) AS custo
           FROM manutencao_frota o,
            lim
          WHERE o.status <> 'cancelled'::text AND o.data_inicio >= lim.ini
          GROUP BY o.maquina_id, (date_trunc('month'::text, o.data_inicio::timestamp with time zone)::date)
        ), ins AS (
         SELECT s.maquina_id,
            date_trunc('month'::text, s.data_movimentacao::timestamp with time zone)::date AS mes,
            sum(s.quantidade * COALESCE(s.custo_unitario, 0::numeric)) AS custo
           FROM movimentacoes_estoque s,
            lim
          WHERE s.maquina_id IS NOT NULL AND s.tipo = 'SAIDA'::text AND s.deleted_at IS NULL AND s.data_movimentacao >= lim.ini AND COALESCE(s.observacao, ''::text) !~~ 'manutencao_item:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'abastecimento_id:%'::text AND COALESCE(s.observacao, ''::text) !~~ 'estorno_de:%'::text AND NOT (EXISTS ( SELECT 1
                   FROM movimentacoes_estoque x
                  WHERE x.tenant_id = s.tenant_id AND x.observacao = ('estorno_de:'::text || s.id::text)))
          GROUP BY s.maquina_id, (date_trunc('month'::text, s.data_movimentacao::timestamp with time zone)::date)
        ), chaves AS (
         SELECT medido.maquina_id,
            medido.mes
           FROM medido
        UNION
         SELECT apontado.maquina_id,
            apontado.mes
           FROM apontado
        UNION
         SELECT comb.maquina_id,
            comb.mes
           FROM comb
        UNION
         SELECT os.maquina_id,
            os.mes
           FROM os
        UNION
         SELECT ins.maquina_id,
            ins.mes
           FROM ins
        ), calc AS (
         SELECT m.tenant_id,
            m.fazenda_id,
            m.id AS maquina_id,
            m.nome AS maquina_nome,
            fn_maquina_usa_km(m.tipo_medidor) AS usa_km,
            k.mes,
            COALESCE(md.uso_medido, 0::numeric) AS uso_medido,
            COALESCE(ap.uso_apontado, 0::numeric) AS uso_apontado,
            COALESCE(cb.custo, 0::numeric) AS custo_combustivel,
            COALESCE(os.custo, 0::numeric) AS custo_manutencao,
            COALESCE(ins.custo, 0::numeric) AS custo_insumos,
            COALESCE(md.uso_medido, 0::numeric) * fn_frota_depreciacao_unidade(m.id) AS custo_depreciacao,
            COALESCE(ap.custo_distribuido, 0::numeric) AS custo_distribuido
           FROM chaves k
             JOIN maquinas m ON m.id = k.maquina_id
             LEFT JOIN medido md ON md.maquina_id = k.maquina_id AND md.mes = k.mes
             LEFT JOIN apontado ap ON ap.maquina_id = k.maquina_id AND ap.mes = k.mes
             LEFT JOIN comb cb ON cb.maquina_id = k.maquina_id AND cb.mes = k.mes
             LEFT JOIN os ON os.maquina_id = k.maquina_id AND os.mes = k.mes
             LEFT JOIN ins ON ins.maquina_id = k.maquina_id AND ins.mes = k.mes
        )
 SELECT tenant_id,
    fazenda_id,
    maquina_id,
    maquina_nome,
    usa_km,
    mes,
    round(uso_medido, 1) AS uso_medido,
    round(uso_apontado, 1) AS uso_apontado,
    round(uso_medido - uso_apontado, 1) AS nao_apontado,
        CASE
            WHEN uso_medido > 0::numeric THEN round(100::numeric * (uso_medido - uso_apontado) / uso_medido, 1)
            ELSE NULL::numeric
        END AS nao_apontado_pct,
    round(custo_combustivel, 2) AS custo_combustivel,
    round(custo_manutencao, 2) AS custo_manutencao,
    round(custo_depreciacao, 2) AS custo_depreciacao,
    round(custo_combustivel + custo_manutencao + custo_insumos + custo_depreciacao, 2) AS custo_real,
    round(custo_distribuido, 2) AS custo_distribuido,
    round(custo_combustivel + custo_manutencao + custo_insumos + custo_depreciacao - custo_distribuido, 2) AS diferenca,
    uso_medido > 0::numeric AND (uso_medido - uso_apontado) > (0.10 * uso_medido) AS sem_dono,
    round(custo_insumos, 2) AS custo_insumos
   FROM calc;
