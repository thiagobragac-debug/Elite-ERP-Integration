-- PCT-14 (achado na validação de tela de 17/12/2026): o custo de serviço de um manejo sem produto (PCT-32) era contado duas vezes
-- no motor de custo do animal. register_health_event/rpc_confirm_health_event gravam o serviço em sanidade_animais.valor_servico e o
-- somam em valor_total_aplicado (ramo SANIDADE da visão), e também em sanidade.custo (ramo SANIDADE_SERVICO). Um manejo de R$ 20 por animal
-- aparecia como R$ 40. O ramo SANIDADE_SERVICO passa a valer só quando nenhum animal do manejo tem valor aplicado (manejo antigo, só com sanidade.custo).
-- Parte da definição VIVA (md5 abaixo, pg_get_viewdef em 17/12/2026); só muda o WHERE do ramo SANIDADE_SERVICO. Colunas, opções (security_invoker), comentário e privilégios iguais.
DO $trava$
DECLARE v_def text := pg_get_viewdef('public.vw_custo_animal_lancamentos'::regclass, true);
BEGIN
  IF md5(v_def) <> '34eda468c538d7ea9928ae3085d546be' THEN
    RAISE EXCEPTION 'vw_custo_animal_lancamentos mudou desde a leitura (md5 %): refazer a migration a partir da definição viva', md5(v_def);
  END IF;
END
$trava$;

CREATE OR REPLACE VIEW public.vw_custo_animal_lancamentos WITH (security_invoker = true) AS
SELECT a.tenant_id,
    a.id AS animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    (a.created_at AT TIME ZONE 'America/Sao_Paulo'::text)::date AS data,
    'AQUISICAO'::text AS componente,
    a.valor_compra AS valor,
    'animais'::text AS origem,
    a.id AS origem_id,
    NULL::text AS fase
   FROM animais a
  WHERE a.deleted_at IS NULL AND COALESCE(a.valor_compra, 0::numeric) > 0::numeric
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
   FROM custos_animal c
     JOIN animais a ON a.id = c.animal_id AND a.deleted_at IS NULL
  WHERE COALESCE(c.valor_total_aplicado, 0::numeric) <> 0::numeric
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
   FROM sanidade_animais sa
     JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text
     JOIN animais a ON a.id = sa.animal_id AND a.deleted_at IS NULL
  WHERE COALESCE(sa.valor_total_aplicado, 0::numeric) <> 0::numeric
UNION ALL
 SELECT s.tenant_id,
    x.animal_id,
    COALESCE(s.lote_id, a.lote_id, a.lote_saida_id) AS lote_id,
    s.data_manejo AS data,
    'SANIDADE_SERVICO'::text AS componente,
    s.custo / x.n::numeric AS valor,
    'sanidade'::text AS origem,
    s.id AS origem_id,
    fn_fase_custo_em(s.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), s.data_manejo) AS fase
   FROM sanidade s
     CROSS JOIN LATERAL ( SELECT sa.animal_id,
            count(*) OVER () AS n
           FROM sanidade_animais sa
          WHERE sa.sanidade_id = s.id
        UNION ALL
         SELECT s.animal_id,
            1
          WHERE s.animal_id IS NOT NULL AND NOT (EXISTS ( SELECT 1
                   FROM sanidade_animais sa
                  WHERE sa.sanidade_id = s.id))) x
     JOIN animais a ON a.id = x.animal_id AND a.deleted_at IS NULL
  WHERE s.produto_id IS NULL AND COALESCE(s.custo, 0::numeric) > 0::numeric AND s.deleted_at IS NULL AND upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text
  -- PCT-14: manejo com custo de serviço rateado (PCT-32) já vem em sanidade_animais.valor_total_aplicado: não contar de novo.
  AND NOT EXISTS (SELECT 1 FROM sanidade_animais sx WHERE sx.sanidade_id = s.id AND COALESCE(sx.valor_total_aplicado, 0) <> 0)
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
   FROM eventos_reprodutivos e
     JOIN animais a ON a.id = e.animal_id AND a.deleted_at IS NULL
  WHERE e.deleted_at IS NULL AND COALESCE(e.custo, 0::numeric) > 0::numeric AND NOT (EXISTS ( SELECT 1
           FROM sanidade s
          WHERE s.tenant_id = e.tenant_id AND s.deleted_at IS NULL AND s.observacao ~~ (('%[REF:'::text || e.id) || ']%'::text)))
UNION ALL
 SELECT m.tenant_id,
    m.animal_id,
    COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id) AS lote_id,
    m.data_movimentacao AS data,
    'ESTOQUE'::text AS componente,
    m.quantidade * COALESCE(m.custo_unitario, 0::numeric) AS valor,
    'movimentacoes_estoque'::text AS origem,
    m.id AS origem_id,
    fn_fase_custo_em(m.tenant_id, COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id), m.data_movimentacao) AS fase
   FROM movimentacoes_estoque m
     JOIN animais a ON a.id = m.animal_id AND a.deleted_at IS NULL
  WHERE m.deleted_at IS NULL AND m.animal_id IS NOT NULL AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text])) AND COALESCE(m.observacao, ''::text) !~~ 'estorno_de:%'::text AND COALESCE(m.observacao, ''::text) !~~ 'trato_id:%'::text AND COALESCE(m.origem_destino, ''::text) !~~ '%[REF:%'::text AND COALESCE(m.quantidade * COALESCE(m.custo_unitario, 0::numeric), 0::numeric) <> 0::numeric AND NOT (EXISTS ( SELECT 1
           FROM movimentacoes_estoque x
          WHERE x.tenant_id = m.tenant_id AND x.observacao = ('estorno_de:'::text || m.id)))
UNION ALL
 SELECT m.tenant_id,
    es.animal_id,
    m.lote_pecuario_id AS lote_id,
    m.data_movimentacao AS data,
    'ESTOQUE'::text AS componente,
    m.quantidade * COALESCE(m.custo_unitario, 0::numeric) / count(*) OVER (PARTITION BY m.id)::numeric AS valor,
    'movimentacoes_estoque'::text AS origem,
    m.id AS origem_id,
    fn_fase_custo_em(m.tenant_id, m.lote_pecuario_id, m.data_movimentacao) AS fase
   FROM movimentacoes_estoque m
     JOIN vw_frota_estadias_lote es ON es.lote_id = m.lote_pecuario_id AND es.tenant_id = m.tenant_id AND m.data_movimentacao >= es.ini AND m.data_movimentacao <= es.fim
  WHERE m.deleted_at IS NULL AND m.animal_id IS NULL AND m.lote_pecuario_id IS NOT NULL AND (m.tipo = ANY (ARRAY['SAIDA'::text, 'CONSUMO'::text])) AND COALESCE(m.observacao, ''::text) !~~ 'estorno_de:%'::text AND COALESCE(m.observacao, ''::text) !~~ 'trato_id:%'::text AND COALESCE(m.origem_destino, ''::text) !~~ '%[REF:%'::text AND COALESCE(m.quantidade * COALESCE(m.custo_unitario, 0::numeric), 0::numeric) <> 0::numeric AND NOT (EXISTS ( SELECT 1
           FROM movimentacoes_estoque x
          WHERE x.tenant_id = m.tenant_id AND x.observacao = ('estorno_de:'::text || m.id)))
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
   FROM vw_frota_maquinario_animal v
     JOIN frota_apontamentos ap ON ap.id = v.apontamento_id
  WHERE COALESCE(v.custo_rateado, 0::numeric) <> 0::numeric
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
   FROM vw_frota_frete_animal v
     JOIN frota_fretes f ON f.id = v.frete_id
  WHERE COALESCE(v.custo_rateado, 0::numeric) <> 0::numeric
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
   FROM vw_custo_despesa_animal v
     JOIN animais a ON a.id = v.animal_id AND a.deleted_at IS NULL
  WHERE COALESCE(v.valor, 0::numeric) <> 0::numeric
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    ap.data,
    'MAQUINARIO'::text AS componente,
    v.custo_rateado AS valor,
    'frota_apontamentos'::text AS origem,
    v.apontamento_id AS origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), ap.data) AS fase
   FROM vw_pasto_maquinario_animal v
     JOIN frota_apontamentos ap ON ap.id = v.apontamento_id
     JOIN animais a ON a.id = v.animal_id AND a.deleted_at IS NULL
  WHERE COALESCE(v.custo_rateado, 0::numeric) <> 0::numeric;

DO $trava2$
DECLARE v_def text := pg_get_viewdef('public.vw_custo_animal_lancamentos'::regclass, true);
BEGIN
  IF v_def !~ 'NOT \(EXISTS \( SELECT 1\s+FROM sanidade_animais sx' THEN
    RAISE EXCEPTION 'PCT-14: a trava contra o serviço em dobro não entrou na visão';
  END IF;
  IF (SELECT reloptions::text FROM pg_class WHERE oid = 'public.vw_custo_animal_lancamentos'::regclass) IS DISTINCT FROM '{security_invoker=true}' THEN
    RAISE EXCEPTION 'PCT-14: a visão perdeu security_invoker';
  END IF;
  IF has_table_privilege('authenticated', 'public.vw_custo_animal_lancamentos', 'SELECT') OR has_table_privilege('anon', 'public.vw_custo_animal_lancamentos', 'SELECT') THEN
    RAISE EXCEPTION 'PCT-14: a visão não pode ser lida direto por authenticated/anon';
  END IF;
END
$trava2$;
