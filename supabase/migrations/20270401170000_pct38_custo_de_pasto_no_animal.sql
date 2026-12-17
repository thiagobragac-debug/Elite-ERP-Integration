-- PCT-38 / INT-27: custo de pasto chega ao animal.
-- Roçada, adubação e reforma apontadas ao PASTO (frota_apontamentos com pasto_id e sem lote) ficavam so num relatorio da Frota:
-- quem pastejou nao recebia o custo. Agora:
--  * vw_pasto_estadias: onde cada animal esteve (pasto_movimentacoes, evento a evento; sem evento, animais.pasto_id desde a entrada).
--  * vw_pasto_maquinario_animal: custo do apontamento ÷ cabeça-dia dos animais presentes no pasto na janela [data, data + N dias).
--    N = parametro da pecuaria 'diasDiferimentoPasto' (padrao 365; decisao de negocio do dono pode mudar o numero, sem migration).
--    Sem nenhum animal na janela, o custo fica fora (nao ha a quem ratear) — aparece em Frota > rateio como PASTO.
--  * vw_custo_animal_lancamentos ganha um braço (componente MAQUINARIO, origem frota_apontamentos). custo_animais_resumo e demais
--    leitores NAO mudam. Item do dossie aparece como "Maquinario do lote" (rotulo de custo_animal_itens, de outro pacote).
-- Dependencia: vw_custo_animal_lancamentos vem do PCT-14/33 (fase do custo); recriada da definicao VIVA com guarda md5.
BEGIN;

CREATE OR REPLACE VIEW public.vw_pasto_estadias WITH (security_invoker = true) AS
WITH ev AS (
    SELECT m.tenant_id, m.animal_id, m.pasto_destino_id AS pasto_id, m.data_entrada AS ini,
           lead(m.data_entrada) OVER (PARTITION BY m.animal_id ORDER BY m.data_entrada, m.created_at) AS prox
      FROM public.pasto_movimentacoes m
     WHERE m.animal_id IS NOT NULL
), com_evento AS (
    SELECT e.tenant_id, e.animal_id, e.pasto_id, e.ini,
           COALESCE(e.prox, a.baixa_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date) AS fim
      FROM ev e JOIN public.animais a ON a.id = e.animal_id AND a.deleted_at IS NULL
     WHERE e.pasto_id IS NOT NULL
), sem_evento AS (
    SELECT a.tenant_id, a.id AS animal_id, a.pasto_id,
           COALESCE(a.data_entrada, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS ini,
           COALESCE(a.baixa_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date) AS fim
      FROM public.animais a
     WHERE a.deleted_at IS NULL AND a.pasto_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.pasto_movimentacoes m WHERE m.animal_id = a.id)
)
SELECT tenant_id, animal_id, pasto_id, ini, fim FROM com_evento WHERE fim >= ini
UNION ALL
SELECT tenant_id, animal_id, pasto_id, ini, fim FROM sem_evento WHERE fim >= ini;

CREATE OR REPLACE VIEW public.vw_pasto_maquinario_animal WITH (security_invoker = true) AS
WITH ap AS (
    SELECT a.id, a.tenant_id, a.pasto_id, a.data, a.custo_total,
           public.fn_pecuaria_parametro(a.tenant_id, 'diasDiferimentoPasto', 30, 1095, 365, a.fazenda_id)::int AS dias
      FROM public.frota_apontamentos a
     WHERE a.pasto_id IS NOT NULL AND a.lote_id IS NULL AND COALESCE(a.custo_total, 0) > 0
), cd AS (
    SELECT ap.id AS apontamento_id, ap.tenant_id, ap.custo_total, es.animal_id,
           greatest(0, least(es.fim, ap.data + ap.dias - 1) - greatest(es.ini, ap.data) + 1) AS dias_animal
      FROM ap JOIN public.vw_pasto_estadias es ON es.pasto_id = ap.pasto_id AND es.tenant_id = ap.tenant_id
     WHERE es.ini <= ap.data + ap.dias - 1 AND es.fim >= ap.data
)
SELECT c.tenant_id, c.animal_id, c.apontamento_id,
       c.custo_total * c.dias_animal / NULLIF(sum(c.dias_animal) OVER (PARTITION BY c.apontamento_id), 0) AS custo_rateado
  FROM (SELECT apontamento_id, tenant_id, custo_total, animal_id, sum(dias_animal) AS dias_animal
          FROM cd WHERE dias_animal > 0 GROUP BY apontamento_id, tenant_id, custo_total, animal_id) c;

REVOKE ALL ON public.vw_pasto_estadias, public.vw_pasto_maquinario_animal FROM PUBLIC, anon, authenticated;

DO $g$ BEGIN
  IF md5(pg_get_viewdef('public.vw_custo_animal_lancamentos'::regclass)) <> 'b6f1f9676bad16f89f5c1876ca27ce29' THEN
    RAISE EXCEPTION 'PCT38: a definicao viva de vw_custo_animal_lancamentos mudou desde a leitura; releia-a.';
  END IF;
END $g$;

CREATE OR REPLACE VIEW public.vw_custo_animal_lancamentos WITH (security_invoker = true) AS
SELECT a.tenant_id,
    a.id AS animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    ((a.created_at AT TIME ZONE 'America/Sao_Paulo'::text))::date AS data,
    'AQUISICAO'::text AS componente,
    a.valor_compra AS valor,
    'animais'::text AS origem,
    a.id AS origem_id,
    NULL::text AS fase
   FROM animais a
  WHERE ((a.deleted_at IS NULL) AND (COALESCE(a.valor_compra, (0)::numeric) > (0)::numeric))
UNION ALL
 SELECT c.tenant_id,
    c.animal_id,
    COALESCE(c.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    c.data_consumo AS data,
    'NUTRICAO'::text AS componente,
    c.valor_total_aplicado AS valor,
    'custos_animal'::text AS origem,
    c.id AS origem_id,
    fn_fase_custo_em(c.tenant_id, COALESCE(c.lote_id, a.lote_id, a.lote_saida_id), c.data_consumo) AS fase
   FROM (custos_animal c
     JOIN animais a ON (((a.id = c.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(c.valor_total_aplicado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT sa.tenant_id,
    sa.animal_id,
    COALESCE(s.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    COALESCE(sa.data_aplicacao, s.data_manejo) AS data,
    'SANIDADE'::text AS componente,
    sa.valor_total_aplicado AS valor,
    'sanidade_animais'::text AS origem,
    sa.id AS origem_id,
    fn_fase_custo_em(sa.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), COALESCE(sa.data_aplicacao, s.data_manejo)) AS fase
   FROM ((sanidade_animais sa
     JOIN sanidade s ON (((s.id = sa.sanidade_id) AND (s.deleted_at IS NULL) AND (upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text))))
     JOIN animais a ON (((a.id = sa.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(sa.valor_total_aplicado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT s.tenant_id,
    x.animal_id,
    COALESCE(s.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    s.data_manejo AS data,
    'SANIDADE_SERVICO'::text AS componente,
    (s.custo / (x.n)::numeric) AS valor,
    'sanidade'::text AS origem,
    s.id AS origem_id,
    fn_fase_custo_em(s.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), s.data_manejo) AS fase
   FROM ((sanidade s
     CROSS JOIN LATERAL ( SELECT sa.animal_id,
            count(*) OVER () AS n
           FROM sanidade_animais sa
          WHERE (sa.sanidade_id = s.id)
        UNION ALL
         SELECT s.animal_id,
            1
          WHERE ((s.animal_id IS NOT NULL) AND (NOT (EXISTS ( SELECT 1
                   FROM sanidade_animais sa
                  WHERE (sa.sanidade_id = s.id)))))) x)
     JOIN animais a ON (((a.id = x.animal_id) AND (a.deleted_at IS NULL))))
  WHERE ((s.produto_id IS NULL) AND (COALESCE(s.custo, (0)::numeric) > (0)::numeric) AND (s.deleted_at IS NULL) AND (upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text))
UNION ALL
 SELECT e.tenant_id,
    e.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    e.data_evento AS data,
    'REPRODUCAO'::text AS componente,
    e.custo AS valor,
    'eventos_reprodutivos'::text AS origem,
    e.id AS origem_id,
    fn_fase_custo_em(e.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), e.data_evento) AS fase
   FROM (eventos_reprodutivos e
     JOIN animais a ON (((a.id = e.animal_id) AND (a.deleted_at IS NULL))))
  WHERE ((e.deleted_at IS NULL) AND (COALESCE(e.custo, (0)::numeric) > (0)::numeric) AND (NOT (EXISTS ( SELECT 1
           FROM sanidade s
          WHERE ((s.tenant_id = e.tenant_id) AND (s.deleted_at IS NULL) AND (s.observacao ~~ (('%[REF:'::text || e.id) || ']%'::text)))))))
UNION ALL
 SELECT m.tenant_id,
    m.animal_id,
    COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id) AS lote_id,
    m.data_movimentacao AS data,
    'ESTOQUE'::text AS componente,
    (m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)) AS valor,
    'movimentacoes_estoque'::text AS origem,
    m.id AS origem_id,
    fn_fase_custo_em(m.tenant_id, COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id), m.data_movimentacao) AS fase
   FROM (movimentacoes_estoque m
     JOIN animais a ON (((a.id = m.animal_id) AND (a.deleted_at IS NULL))))
  WHERE ((m.deleted_at IS NULL) AND (m.animal_id IS NOT NULL) AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text])) AND (COALESCE(m.observacao, ''::text) !~~ 'estorno_de:%'::text) AND (COALESCE(m.observacao, ''::text) !~~ 'trato_id:%'::text) AND (COALESCE(m.origem_destino, ''::text) !~~ '%[REF:%'::text) AND (COALESCE((m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)), (0)::numeric) <> (0)::numeric) AND (NOT (EXISTS ( SELECT 1
           FROM movimentacoes_estoque x
          WHERE ((x.tenant_id = m.tenant_id) AND (x.observacao = ('estorno_de:'::text || m.id)))))))
UNION ALL
 SELECT m.tenant_id,
    es.animal_id,
    m.lote_pecuario_id AS lote_id,
    m.data_movimentacao AS data,
    'ESTOQUE'::text AS componente,
    ((m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)) / (count(*) OVER (PARTITION BY m.id))::numeric) AS valor,
    'movimentacoes_estoque'::text AS origem,
    m.id AS origem_id,
    fn_fase_custo_em(m.tenant_id, m.lote_pecuario_id, m.data_movimentacao) AS fase
   FROM (movimentacoes_estoque m
     JOIN vw_frota_estadias_lote es ON (((es.lote_id = m.lote_pecuario_id) AND (es.tenant_id = m.tenant_id) AND (m.data_movimentacao >= es.ini) AND (m.data_movimentacao <= es.fim))))
  WHERE ((m.deleted_at IS NULL) AND (m.animal_id IS NULL) AND (m.lote_pecuario_id IS NOT NULL) AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text])) AND (COALESCE(m.observacao, ''::text) !~~ 'estorno_de:%'::text) AND (COALESCE(m.observacao, ''::text) !~~ 'trato_id:%'::text) AND (COALESCE(m.origem_destino, ''::text) !~~ '%[REF:%'::text) AND (COALESCE((m.quantidade * COALESCE(m.custo_unitario, (0)::numeric)), (0)::numeric) <> (0)::numeric) AND (NOT (EXISTS ( SELECT 1
           FROM movimentacoes_estoque x
          WHERE ((x.tenant_id = m.tenant_id) AND (x.observacao = ('estorno_de:'::text || m.id)))))))
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    v.lote_id,
    ap.data,
    'MAQUINARIO'::text AS componente,
    v.custo_rateado AS valor,
    'frota_apontamentos'::text AS origem,
    v.apontamento_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, v.lote_id, ap.data) AS fase
   FROM (vw_frota_maquinario_animal v
     JOIN frota_apontamentos ap ON ((ap.id = v.apontamento_id)))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    v.lote_id,
    f.data,
    'FRETE'::text AS componente,
    v.custo_rateado AS valor,
    'frota_fretes'::text AS origem,
    v.frete_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, v.lote_id, f.data) AS fase
   FROM (vw_frota_frete_animal v
     JOIN frota_fretes f ON ((f.id = v.frete_id)))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(v.lote_destino_id, a.lote_id, a.lote_saida_id) AS lote_id,
    v.data,
    'DESPESA'::text AS componente,
    v.valor,
    'categorias_sistema'::text AS origem,
    v.categoria_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(v.lote_destino_id, a.lote_id, a.lote_saida_id), v.data) AS fase
   FROM (vw_custo_despesa_animal v
     JOIN animais a ON (((a.id = v.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(v.valor, (0)::numeric) <> (0)::numeric)
UNION ALL
 -- PCT-38/INT-27: maquinario apontado ao PASTO (sem lote) rateado por cabeca-dia entre quem pastejou na janela de diferimento.
 -- Entra como MAQUINARIO (os leitores do motor somam esse componente; nao muda custo_animais_resumo).
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    ap.data,
    'MAQUINARIO'::text AS componente,
    v.custo_rateado AS valor,
    'frota_apontamentos'::text AS origem,
    v.apontamento_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), ap.data) AS fase
   FROM ((vw_pasto_maquinario_animal v
     JOIN frota_apontamentos ap ON ((ap.id = v.apontamento_id)))
     JOIN animais a ON (((a.id = v.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric);

COMMIT;
