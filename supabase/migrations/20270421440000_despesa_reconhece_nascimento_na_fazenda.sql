-- O rateio de despesas passa a tratar a origem "Nascimento na fazenda" como bezerro nascido (só conta após a desmama).
CREATE OR REPLACE VIEW public.vw_custo_despesa_animal WITH (security_invoker=true) AS
WITH g AS (
         SELECT d.tenant_id,
            d.mes,
            d.categoria_id,
            d.lote_id,
            d.fazenda_id,
            d.valor
           FROM vw_despesas_rateadas_mes d
        ), alvo AS (
         SELECT DISTINCT g_1.tenant_id,
            g_1.mes,
            g_1.lote_id,
            g_1.fazenda_id,
            (((g_1.mes + '1 mon'::interval) - '1 day'::interval))::date AS mes_fim
           FROM g g_1
        ), par AS MATERIALIZED (
         SELECT t.tenant_id,
            (fn_pecuaria_parametro(t.tenant_id, 'diasDesmama'::text, (90)::numeric, (365)::numeric, (205)::numeric))::integer AS desmama,
            (fn_pecuaria_parametro(t.tenant_id, 'rateioDespesasUA'::text, (0)::numeric, (1)::numeric, (0)::numeric) >= (1)::numeric) AS por_ua
           FROM ( SELECT DISTINCT g_1.tenant_id
                   FROM g g_1) t
        ), bicho AS MATERIALIZED (
         SELECT a.id,
            a.tenant_id,
            a.fazenda_id,
            ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS ini,
            COALESCE(a.baixa_data,
                CASE
                    WHEN (upper(COALESCE(a.status, ''::text)) = ANY (ARRAY['VENDIDO'::text, 'ABATIDO'::text, 'MORTO'::text, 'DESCARTADO'::text, 'EXTRAVIADO'::text])) THEN ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date
                    ELSE (timezone('America/Sao_Paulo'::text, now()))::date
                END) AS fim,
                CASE
                    WHEN ((lower((COALESCE(a.origem, ''::character varying))::text) = ANY (ARRAY['nascido'::text, 'nascimento'::text, 'nascimento na fazenda'::text])) AND ((a.data_desmama IS NOT NULL) OR (a.data_nascimento IS NOT NULL))) THEN COALESCE(a.data_desmama, (a.data_nascimento + par.desmama))
                    ELSE NULL::date
                END AS desde,
                CASE
                    WHEN par.por_ua THEN (COALESCE(NULLIF(a.peso_atual, (0)::numeric), NULLIF(a.peso_inicial, (0)::numeric), (450)::numeric) / 450.0)
                    ELSE (1)::numeric
                END AS ua
           FROM (par
             JOIN animais a ON (((a.tenant_id = par.tenant_id) AND (a.deleted_at IS NULL))))
        ), pres AS (
         SELECT x.tenant_id,
            x.mes,
            x.lote_id,
            x.fazenda_id,
            x.mes_fim,
            b.id AS animal_id,
            b.desde,
            b.ua,
            es.ini,
            es.fim
           FROM ((alvo x
             JOIN vw_frota_estadias_lote es ON (((es.tenant_id = x.tenant_id) AND (es.lote_id = x.lote_id) AND (es.ini <= x.mes_fim) AND (es.fim >= x.mes))))
             JOIN bicho b ON ((b.id = es.animal_id)))
          WHERE (x.lote_id IS NOT NULL)
        UNION ALL
         SELECT x.tenant_id,
            x.mes,
            x.lote_id,
            x.fazenda_id,
            x.mes_fim,
            b.id,
            b.desde,
            b.ua,
            b.ini,
            b.fim
           FROM (alvo x
             JOIN bicho b ON (((b.tenant_id = x.tenant_id) AND ((x.fazenda_id IS NULL) OR (b.fazenda_id = x.fazenda_id)) AND (b.ini <= x.mes_fim) AND (b.fim >= x.mes))))
          WHERE (x.lote_id IS NULL)
        ), dias AS (
         SELECT p.tenant_id,
            p.mes,
            p.lote_id,
            p.fazenda_id,
            p.animal_id,
            ((sum(((LEAST(p.fim, p.mes_fim) - GREATEST(p.ini, p.mes, p.desde)) + 1)))::numeric * max(p.ua)) AS peso,
            max(LEAST(p.fim, p.mes_fim)) AS ate
           FROM pres p
          WHERE (LEAST(p.fim, p.mes_fim) >= GREATEST(p.ini, p.mes, p.desde))
          GROUP BY p.tenant_id, p.mes, p.lote_id, p.fazenda_id, p.animal_id
        ), parte AS (
         SELECT d.tenant_id,
            d.mes,
            d.lote_id,
            d.fazenda_id,
            d.animal_id,
            d.peso,
            d.ate,
            (d.peso / sum(d.peso) OVER (PARTITION BY d.tenant_id, d.mes, d.lote_id, d.fazenda_id)) AS fracao
           FROM dias d
        )
 SELECT q.tenant_id,
    q.animal_id,
    g.lote_id AS lote_destino_id,
    g.fazenda_id AS fazenda_destino_id,
    g.mes,
    g.categoria_id,
    q.ate AS data,
    (g.valor * q.fracao) AS valor
   FROM (parte q
     JOIN g ON (((g.tenant_id = q.tenant_id) AND (g.mes = q.mes) AND (NOT (g.lote_id IS DISTINCT FROM q.lote_id)) AND (NOT (g.fazenda_id IS DISTINCT FROM q.fazenda_id)))));
