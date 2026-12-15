-- PCT-16 (INT-14, D-07): mão de obra, energia, arrendamento e demais despesas entram no custo do animal.
-- Componente DESPESA de vw_custo_animal_lancamentos. Definições vivas de 15/12/2026.
--
-- Qual título entra: conta a pagar não cancelada que NÃO vira custo por outro caminho (compra de animais, financiamento,
-- nota com item de estoque, posto, oficina, frete, retenção de nota).
-- Para onde vai: (1) o lote do título; (2) os lotes do rateio por percentual; (3) sem lote, todo o rebanho da fazenda,
-- só quando a categoria financeira está marcada "ratear no rebanho" (categorias_sistema.is_custeio_rateio, hoje sempre falso).
-- Como divide: no MÊS de competência do título, por cabeça-dia (padrão) ou UA-dia (peso ÷ 450 kg), conforme
-- fazendas.configuracoes.pecuaria.rateioDespesasUA (0/1). Bezerro antes da desmama não recebe (D-06: custo zero).
-- Nada muda para quem não lança despesa com lote nem marca categoria.

CREATE OR REPLACE VIEW public.vw_titulos_rateaveis WITH (security_invoker = true) AS
SELECT c.id, c.tenant_id, c.fazenda_id, c.lote_id, c.categoria_id,
       COALESCE(c.valor_original, c.valor_total) AS valor,
       public.fn_titulo_competencia(c.data_emissao, c.created_at) AS competencia
  FROM public.contas_pagar c
 WHERE upper(COALESCE(c.status, '')) <> 'CANCELADO'
   AND c.compra_id IS NULL AND c.financiamento_id IS NULL AND c.tipo_retencao IS NULL
   AND NOT EXISTS (SELECT 1 FROM public.categorias_sistema k WHERE k.id = c.categoria_id AND lower(btrim(k.nome)) = 'compra de animais')
   AND NOT EXISTS (SELECT 1 FROM public.abastecimentos a WHERE a.conta_pagar_id = c.id)
   AND NOT EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.conta_pagar_id = c.id)
   AND NOT EXISTS (SELECT 1 FROM public.frota_fretes f WHERE f.conta_pagar_id = c.id)
   AND NOT EXISTS (SELECT 1 FROM public.notas_entrada_itens i WHERE i.nota_id = c.nota_entrada_id AND i.is_storable);
COMMENT ON VIEW public.vw_titulos_rateaveis IS 'PCT-16: contas a pagar que podem ser rateadas no custo do lote/rebanho (não são custo por outro caminho).';
REVOKE ALL ON public.vw_titulos_rateaveis FROM anon;

CREATE INDEX IF NOT EXISTS idx_abastecimentos_conta_pagar ON public.abastecimentos (conta_pagar_id) WHERE conta_pagar_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_manutencao_frota_conta_pagar ON public.manutencao_frota (conta_pagar_id) WHERE conta_pagar_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_frota_fretes_conta_pagar ON public.frota_fretes (conta_pagar_id) WHERE conta_pagar_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.fn_titulo_rateavel(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
    SELECT EXISTS (SELECT 1 FROM public.vw_titulos_rateaveis t WHERE t.id = p_id)
$function$;
REVOKE ALL ON FUNCTION public.fn_titulo_rateavel(uuid) FROM PUBLIC, anon, authenticated;

-- Despesa somada por mês, categoria e destino (lote, ou fazenda quando é do rebanho todo).
CREATE OR REPLACE VIEW public.vw_despesas_rateadas_mes WITH (security_invoker = true) AS
SELECT x.tenant_id, date_trunc('month', x.competencia::timestamp)::date AS mes, x.categoria_id, x.lote_id, x.fazenda_id, sum(x.valor) AS valor
  FROM (
    SELECT t.tenant_id, t.competencia, t.categoria_id, t.lote_id, NULL::uuid AS fazenda_id, t.valor
      FROM public.vw_titulos_rateaveis t WHERE t.lote_id IS NOT NULL
    UNION ALL
    SELECT t.tenant_id, t.competencia, t.categoria_id, r.lote_id, NULL::uuid, t.valor * r.percentual / 100.0
      FROM public.vw_titulos_rateaveis t
      JOIN public.titulos_rateio_lotes r ON r.titulo_tipo = 'PAGAR' AND r.titulo_id = t.id AND r.tenant_id = t.tenant_id
     WHERE t.lote_id IS NULL
    UNION ALL
    SELECT t.tenant_id, t.competencia, t.categoria_id, NULL::uuid, t.fazenda_id, t.valor
      FROM public.vw_titulos_rateaveis t
      JOIN public.categorias_sistema k ON k.id = t.categoria_id AND k.is_custeio_rateio
     WHERE t.lote_id IS NULL
       AND NOT EXISTS (SELECT 1 FROM public.titulos_rateio_lotes r WHERE r.titulo_tipo = 'PAGAR' AND r.titulo_id = t.id)
  ) x
 GROUP BY 1, 2, 3, 4, 5
HAVING sum(x.valor) <> 0;
REVOKE ALL ON public.vw_despesas_rateadas_mes FROM anon;

-- A parte de cada animal: cabeça-dia (ou UA-dia) dentro do mês da despesa.
CREATE OR REPLACE VIEW public.vw_custo_despesa_animal WITH (security_invoker = true) AS
WITH g AS (
    SELECT d.* FROM public.vw_despesas_rateadas_mes d
), alvo AS (
    -- os dias de cada animal dependem só do destino e do mês, não da categoria: calcula uma vez
    SELECT DISTINCT g.tenant_id, g.mes, g.lote_id, g.fazenda_id, (g.mes + interval '1 month' - interval '1 day')::date AS mes_fim FROM g
), par AS MATERIALIZED (
    SELECT t.tenant_id,
           public.fn_pecuaria_parametro(t.tenant_id, 'diasDesmama', 90, 365, 205)::int AS desmama,
           public.fn_pecuaria_parametro(t.tenant_id, 'rateioDespesasUA', 0, 1, 0) >= 1 AS por_ua
      FROM (SELECT DISTINCT g.tenant_id FROM g) t
), bicho AS MATERIALIZED (
    -- permanência na fazenda, peso em UA e data a partir da qual o animal recebe despesa
    SELECT a.id, a.tenant_id, a.fazenda_id,
           (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS ini,
           COALESCE(a.baixa_data, CASE WHEN upper(COALESCE(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')
                                       THEN (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date
                                       ELSE (timezone('America/Sao_Paulo', now()))::date END) AS fim,
           CASE WHEN lower(COALESCE(a.origem, '')) IN ('nascido', 'nascimento') AND a.data_nascimento IS NOT NULL
                THEN a.data_nascimento + par.desmama END AS desde,
           CASE WHEN par.por_ua THEN COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 450) / 450.0 ELSE 1 END AS ua
      FROM par JOIN public.animais a ON a.tenant_id = par.tenant_id AND a.deleted_at IS NULL
), pres AS (
    SELECT x.tenant_id, x.mes, x.lote_id, x.fazenda_id, x.mes_fim, b.id AS animal_id, b.desde, b.ua, es.ini, es.fim
      FROM alvo x
      JOIN public.vw_frota_estadias_lote es ON es.tenant_id = x.tenant_id AND es.lote_id = x.lote_id AND es.ini <= x.mes_fim AND es.fim >= x.mes
      JOIN bicho b ON b.id = es.animal_id
     WHERE x.lote_id IS NOT NULL
    UNION ALL
    SELECT x.tenant_id, x.mes, x.lote_id, x.fazenda_id, x.mes_fim, b.id, b.desde, b.ua, b.ini, b.fim
      FROM alvo x
      JOIN bicho b ON b.tenant_id = x.tenant_id AND (x.fazenda_id IS NULL OR b.fazenda_id = x.fazenda_id) AND b.ini <= x.mes_fim AND b.fim >= x.mes
     WHERE x.lote_id IS NULL
), dias AS (
    SELECT p.tenant_id, p.mes, p.lote_id, p.fazenda_id, p.animal_id,
           sum(LEAST(p.fim, p.mes_fim) - GREATEST(p.ini, p.mes, p.desde) + 1) * max(p.ua) AS peso,
           max(LEAST(p.fim, p.mes_fim)) AS ate
      FROM pres p
     WHERE LEAST(p.fim, p.mes_fim) >= GREATEST(p.ini, p.mes, p.desde)
     GROUP BY p.tenant_id, p.mes, p.lote_id, p.fazenda_id, p.animal_id
), parte AS (
    SELECT d.*, d.peso::numeric / sum(d.peso) OVER (PARTITION BY d.tenant_id, d.mes, d.lote_id, d.fazenda_id) AS fracao FROM dias d
)
SELECT q.tenant_id, q.animal_id, g.lote_id AS lote_destino_id, g.fazenda_id AS fazenda_destino_id, g.mes, g.categoria_id, q.ate AS data,
       g.valor * q.fracao AS valor
  FROM parte q
  JOIN g ON g.tenant_id = q.tenant_id AND g.mes = q.mes AND g.lote_id IS NOT DISTINCT FROM q.lote_id AND g.fazenda_id IS NOT DISTINCT FROM q.fazenda_id;
REVOKE ALL ON public.vw_custo_despesa_animal FROM anon;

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
  WHERE COALESCE(v.valor, 0::numeric) <> 0::numeric;

CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento') AND a.data_nascimento IS NOT NULL
                THEN a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int END
      INTO v_fim_cria
      FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id;

    RETURN QUERY
    SELECT l.data, l.componente, l.valor,
           CASE l.componente
               WHEN 'AQUISICAO' THEN 'Compra do animal'
               WHEN 'NUTRICAO' THEN COALESCE((SELECT d.nome FROM public.custos_animal c
                                               JOIN public.dietas d ON d.id = c.dieta_id WHERE c.id = l.origem_id), 'Trato')
               WHEN 'SANIDADE' THEN COALESCE((SELECT COALESCE(s.titulo, s.produto) FROM public.sanidade_animais sa
                                               JOIN public.sanidade s ON s.id = sa.sanidade_id WHERE sa.id = l.origem_id), 'Manejo sanitário')
               WHEN 'SANIDADE_SERVICO' THEN COALESCE((SELECT s.titulo FROM public.sanidade s WHERE s.id = l.origem_id), 'Serviço sanitário')
               WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento FROM public.eventos_reprodutivos e WHERE e.id = l.origem_id), 'Manejo reprodutivo')
               WHEN 'ESTOQUE' THEN COALESCE((SELECT p.nome FROM public.movimentacoes_estoque m
                                              JOIN public.produtos p ON p.id = m.produto_id WHERE m.id = l.origem_id), 'Insumo do estoque')
               WHEN 'MAQUINARIO' THEN 'Maquinário do lote'
               WHEN 'FRETE' THEN 'Frete do lote'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
     ORDER BY l.data DESC NULLS LAST, l.componente;
END
$function$;

-- Despesa lançada num lote que não tinha animal no mês: não some, aparece no resultado do lote.
CREATE OR REPLACE FUNCTION public.fn_lote_despesas_sem_animais(p_tenant uuid, p_lote uuid)
RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
    SELECT round(GREATEST(
        COALESCE((SELECT sum(d.valor) FROM public.vw_despesas_rateadas_mes d WHERE d.tenant_id = p_tenant AND d.lote_id = p_lote), 0)
      - COALESCE((SELECT sum(v.valor) FROM public.vw_custo_despesa_animal v WHERE v.tenant_id = p_tenant AND v.lote_destino_id = p_lote), 0), 0), 2)
$function$;
REVOKE ALL ON FUNCTION public.fn_lote_despesas_sem_animais(uuid, uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.resultado_lote(p_lote_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_lt   public.lotes%ROWTYPE;
    v_snap jsonb;
    v_when timestamptz;
    c      public.resultado_lote_calc;
    v_sem  boolean;
BEGIN
    SELECT * INTO v_lt FROM public.lotes l WHERE l.id = p_lote_id AND l.deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lote não encontrado.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(v_lt.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o resultado do lote.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_lt.fazenda_id);

    -- Lote encerrado: vale o retrato gravado (não muda com custo lançado depois).
    SELECT f.dados, f.fechado_em INTO v_snap, v_when FROM public.lotes_fechamento f WHERE f.lote_id = p_lote_id;
    IF v_snap IS NOT NULL THEN
        RETURN v_snap || jsonb_build_object('fechado', true, 'fechado_em', v_when);
    END IF;

    v_sem := public.fn_pecuaria_parametro(v_lt.tenant_id, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    SELECT * INTO c
      FROM public.fn_resultado_lotes_calc(v_lt.tenant_id, ARRAY[p_lote_id],
               CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_lt.fazenda_id END);
    IF NOT FOUND THEN
        -- Lote sem nenhum animal que tenha passado por ele: resultado vazio, não erro.
        RETURN jsonb_build_object('lote_id', v_lt.id, 'lote_nome', v_lt.nome, 'status', v_lt.status,
                                  'cabecas_entraram', 0, 'cabecas_atuais', 0, 'vendidas', 0, 'perdas_qtd', 0,
                                  'receita', 0, 'margem', 0, 'fechado', false, 'principal_sem_perdas', v_sem);
    END IF;
    RETURN public.fn_resultado_lote_json(c, v_sem, v_lt) || jsonb_build_object(
        -- PCT-16: parte de custo_outros que veio de despesas do Financeiro, e o que ficou sem animal para receber
        'custo_despesas', (SELECT round(COALESCE(sum(r.despesas), 0), 2)
                             FROM public.custo_animais_resumo(v_lt.tenant_id, NULL, p_lote_id,
                                      CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_lt.fazenda_id END) r),
        'despesas_sem_animais', public.fn_lote_despesas_sem_animais(v_lt.tenant_id, p_lote_id));
END
$function$;

CREATE OR REPLACE FUNCTION public.financeiro_ratear_titulo(p_tipo text, p_id uuid, p_rateio jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_soma   numeric;
    v_n      int;
    v_ok     boolean;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ratear lançamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    IF v_tipo = 'PAGAR' THEN
        SELECT EXISTS (SELECT 1 FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    ELSE
        SELECT EXISTS (SELECT 1 FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    END IF;
    IF NOT v_ok THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF p_rateio IS NULL OR jsonb_typeof(p_rateio) <> 'array' THEN
        RAISE EXCEPTION 'Informe o rateio.' USING ERRCODE = '22023';
    END IF;
    v_n := jsonb_array_length(p_rateio);
    -- PCT-16 (INT-14): título que já vira custo por outro caminho não pode ser rateado (contaria duas vezes)
    IF v_tipo = 'PAGAR' AND v_n > 0 AND NOT public.fn_titulo_rateavel(p_id) THEN
        RAISE EXCEPTION 'TITULO_JA_E_CUSTO: este título já entra no custo do lote por outro caminho (compra de animais, consumo de estoque, máquina ou frete) e não pode ser rateado.'
            USING ERRCODE = '22023';
    END IF;
    IF v_n > 30 THEN RAISE EXCEPTION 'Rateie entre no máximo 30 lotes.' USING ERRCODE = '22023'; END IF;

    DELETE FROM public.titulos_rateio_lotes WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id;
    IF v_n = 0 THEN
        RETURN jsonb_build_object('rateio', 0);
    END IF;
    SELECT COALESCE(sum((x->>'percentual')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_rateio) x;
    IF abs(v_soma - 100) > 0.001 THEN
        RAISE EXCEPTION 'Os percentuais somam % e devem somar 100.', round(v_soma, 3) USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rateio) x
                WHERE NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = (x->>'lote_id')::uuid AND l.tenant_id = v_tenant)) THEN
        RAISE EXCEPTION 'Algum lote do rateio é inválido.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.titulos_rateio_lotes (tenant_id, titulo_tipo, titulo_id, lote_id, percentual)
    SELECT v_tenant, v_tipo, p_id, (x->>'lote_id')::uuid, (x->>'percentual')::numeric FROM jsonb_array_elements(p_rateio) x;
    -- com rateio, o lote único do título deixa de valer (senão o custo contaria duas vezes)
    IF v_tipo = 'PAGAR' THEN UPDATE public.contas_pagar SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant;
    ELSE UPDATE public.contas_receber SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant; END IF;
    RETURN jsonb_build_object('rateio', v_n);
END $function$;

NOTIFY pgrst, 'reload schema';
