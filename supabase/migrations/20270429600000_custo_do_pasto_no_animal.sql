-- LOTE 7 / PAS-03: adubo, calcário, herbicida e reforma de pasto não entravam no custo do animal nem da arroba;
-- a recria a pasto parecia mais barata do que é. Só o uso de máquina entrava.
--   * Quem pasta paga: rateio por UA-dia (peso ÷ 450 x dias no pasto).
--   * O gasto é diluído no tempo que ele serve ao pasto: manejo no prazo do parâmetro diasDiferimentoPasto (padrão
--     365 dias, o mesmo da máquina no pasto) e reforma em anosVidaReformaPasto (padrão 5 anos). A cada dia só entra a
--     parte já decorrida, para o primeiro lote que pisa no pasto não pagar a reforma inteira.
--   * Serviço de terceiros da reforma entra, salvo se a categoria "Reforma de pastagem" já é rateada pelo Financeiro.
-- É custo gerencial: não muda DRE, estoque nem contas a pagar.
SET LOCAL lock_timeout = '8s';

do $guarda_view$
begin
  if md5(pg_get_viewdef('public.vw_custo_animal_lancamentos'::regclass)) <> '74f00e096af98202e295aa5b8c0400e0' then
    raise exception 'vw_custo_animal_lancamentos mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda_view$;

CREATE OR REPLACE VIEW public.vw_pasto_custo_animal WITH (security_invoker = true) AS
WITH gasto AS (
  SELECT m.tenant_id, m.pasto_id, m.id AS origem_id, 'pasto_manejos'::text AS origem, m.data_manejo AS data,
         m.custo_total AS custo,
         public.fn_pecuaria_parametro(m.tenant_id, 'diasDiferimentoPasto', 30, 1095, 365, m.fazenda_id)::int AS dias
    FROM public.pasto_manejos m
   WHERE m.deleted_at IS NULL AND m.estornado_em IS NULL AND COALESCE(m.custo_total, 0) > 0
  UNION ALL
  SELECT e.tenant_id, r.pasto_id, e.id, 'reforma_etapas'::text, e.data_registro,
         CASE WHEN EXISTS (SELECT 1 FROM public.categorias_sistema k
                            WHERE k.tenant_id = e.tenant_id AND k.is_custeio_rateio
                              AND lower(btrim(k.nome)) = 'reforma de pastagem')
              THEN COALESCE((SELECT sum((i->>'quantidade')::numeric * COALESCE(NULLIF(i->>'valor_unitario', '')::numeric, 0))
                               FROM jsonb_array_elements(COALESCE(e.itens_consumidos, '[]'::jsonb)) i
                              WHERE NULLIF(i->>'quantidade', '') IS NOT NULL), 0)
                   + COALESCE(e.horas_trabalhadas, 0) * COALESCE(e.custo_hora, 0)
              ELSE e.custo_etapa END,
         (public.fn_pecuaria_parametro(e.tenant_id, 'anosVidaReformaPasto', 1, 20, 5, r.fazenda_id) * 365)::int
    FROM public.reforma_etapas e
    JOIN public.reformas_pasto r ON r.id = e.reforma_id AND r.tenant_id = e.tenant_id
   WHERE COALESCE(e.custo_etapa, 0) > 0
), janela AS (
  SELECT g.*, LEAST((now() AT TIME ZONE 'America/Sao_Paulo')::date, g.data + g.dias - 1) AS ate
    FROM gasto g
   WHERE g.data <= (now() AT TIME ZONE 'America/Sao_Paulo')::date
), parte AS (
  SELECT j.tenant_id, j.origem_id, j.origem, es.animal_id,
         j.custo * (j.ate - j.data + 1) / j.dias AS custo_decorrido,
         min(GREATEST(es.ini, j.data)) AS data,
         sum(LEAST(es.fim, j.ate) - GREATEST(es.ini, j.data) + 1)
           * (COALESCE(NULLIF(max(a.peso_atual), 0), NULLIF(max(a.peso_inicial), 0), 450) / 450.0) AS ua_dias
    FROM janela j
    JOIN public.vw_pasto_estadias es ON es.pasto_id = j.pasto_id AND es.tenant_id = j.tenant_id
                                    AND es.ini <= j.ate AND es.fim >= j.data
    JOIN public.animais a ON a.id = es.animal_id
   GROUP BY j.tenant_id, j.origem_id, j.origem, es.animal_id, j.custo, j.ate, j.data, j.dias
)
SELECT p.tenant_id, p.animal_id, p.origem, p.origem_id, p.data,
       p.custo_decorrido * p.ua_dias / NULLIF(sum(p.ua_dias) OVER (PARTITION BY p.origem, p.origem_id), 0) AS custo_rateado
  FROM parte p;
REVOKE ALL ON public.vw_pasto_custo_animal FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vw_pasto_custo_animal TO service_role;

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
  WHERE ((s.produto_id IS NULL) AND (COALESCE(s.custo, (0)::numeric) > (0)::numeric) AND (s.deleted_at IS NULL) AND (upper(COALESCE(s.status, ''::text)) = 'REALIZADO'::text) AND (NOT (EXISTS ( SELECT 1
           FROM sanidade_animais sx
          WHERE ((sx.sanidade_id = s.id) AND (COALESCE(sx.valor_total_aplicado, (0)::numeric) <> (0)::numeric))))))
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
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric)
UNION ALL
 SELECT v.tenant_id,
    v.animal_id,
    COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
    v.data,
    'PASTO'::text AS componente,
    v.custo_rateado AS valor,
    v.origem,
    v.origem_id,
    fn_fase_custo_em(v.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), v.data) AS fase
   FROM (vw_pasto_custo_animal v
     JOIN animais a ON (((a.id = v.animal_id) AND (a.deleted_at IS NULL))))
  WHERE (COALESCE(v.custo_rateado, (0)::numeric) <> (0)::numeric);

do $guarda$
begin
  if md5(pg_get_functiondef('public.custo_animais_resumo(uuid,uuid[],uuid,uuid)'::regprocedure)) <> 'b43fe29b4f692f35d34effa2d9d51fff' then
    raise exception 'custo_animais_resumo mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.custo_animal_itens(uuid,uuid)'::regprocedure)) <> 'c84a10f51c6eabaa2e973d7e66d5882b' then
    raise exception 'custo_animal_itens mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- O pasto soma na coluna estoque (insumo), que as telas já mostram em "Diversos / Rateio".
CREATE OR REPLACE FUNCTION public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL::uuid[], p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_desmama int;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    -- Custo é dado financeiro: sem a permissão, nada é calculado.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;
    v_desmama := public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int;

    RETURN QUERY
    WITH alvo AS (
        SELECT a.id, a.status AS st, COALESCE(a.lote_id, a.lote_saida_id) AS lote,
               -- bezerro nascido na fazenda: custo zero até a desmama real (data_desmama) ou, sem ela, nascimento + diasDesmama (D-06)
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                    THEN COALESCE(a.data_desmama, a.data_nascimento + v_desmama) END AS fim_cria,
               -- custo de formação (parâmetro da fazenda): entra no bezerro nascido já desmamado ou vendido.
               -- É gerencial: não altera valor_compra, DRE de resultado nem LCDPR.
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (COALESCE(a.data_desmama, a.data_nascimento + v_desmama) <= current_date
                          OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
                     AND COALESCE(a.valor_compra, 0) <= 0  -- V-11: valor de implantação digitado substitui a formação
                    THEN public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id)
                    ELSE 0 END AS formacao
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND (p_animal_ids IS NULL OR a.id = ANY (p_animal_ids))
           AND (p_lote_id IS NULL OR COALESCE(a.lote_id, a.lote_saida_id) = p_lote_id)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ), soma AS (
        SELECT l.animal_id AS aid,
               sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO') AS aq,
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO') AS nu,
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO')) AS sa,
               sum(l.valor) FILTER (WHERE l.componente = 'REPRODUCAO') AS re,
               sum(l.valor) FILTER (WHERE l.componente IN ('ESTOQUE', 'PASTO')) AS es,
               sum(l.valor) FILTER (WHERE l.componente = 'MAQUINARIO') AS ma,
               sum(l.valor) FILTER (WHERE l.componente = 'FRETE') AS fr,
               sum(l.valor) FILTER (WHERE l.componente = 'DESPESA') AS de,
               sum(l.valor) AS tot
          FROM public.vw_custo_animal_lancamentos l
          JOIN alvo al0 ON al0.id = l.animal_id
         WHERE l.tenant_id = p_tenant_id
           AND (p_animal_ids IS NULL OR l.animal_id = ANY (p_animal_ids))
           AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria)
         GROUP BY l.animal_id
    )
    SELECT al.id,
           COALESCE(s.aq, 0), COALESCE(s.nu, 0), COALESCE(s.sa, 0), COALESCE(s.re, 0) + al.formacao,
           COALESCE(s.es, 0), COALESCE(s.ma, 0), COALESCE(s.fr, 0), COALESCE(s.de, 0),
           COALESCE(s.tot, 0) + al.formacao,
           al.st,
           al.lote,
           upper(coalesce(al.st, '')) IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO')
      FROM alvo al
      LEFT JOIN soma s ON s.aid = al.id;
END
$function$;

CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                 AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                THEN COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) END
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
               WHEN 'PASTO' THEN COALESCE(
                    (SELECT 'Manejo do pasto ' || ps.nome FROM public.pasto_manejos pm JOIN public.pastos ps ON ps.id = pm.pasto_id WHERE pm.id = l.origem_id),
                    (SELECT 'Reforma do pasto ' || ps.nome FROM public.reforma_etapas re JOIN public.reformas_pasto rp ON rp.id = re.reforma_id
                       JOIN public.pastos ps ON ps.id = rp.pasto_id WHERE re.id = l.origem_id), 'Pasto') || ' (rateio por UA-dia)'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
    UNION ALL
    -- custo de formação do bezerro nascido: o mesmo valor que custo_animais_resumo soma
    SELECT COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int),
           'REPRODUCAO'::text, f.valor::numeric, 'Formação do bezerro (até a desmama)'::text, NULL::text, 'animais'::text, a.id
      FROM public.animais a
     CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
     WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND f.valor > 0 AND COALESCE(a.valor_compra, 0) <= 0
       AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
       AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) <= current_date
            OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
     ORDER BY 1 DESC NULLS LAST, 2;
END
$function$;
