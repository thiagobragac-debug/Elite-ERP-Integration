-- PCT-14 · Motor único de custo do animal (INT-02, parte 1: base do motor).
--
-- Antes: seis fórmulas diferentes (painel, margem do romaneio, Financeiro › Custo por lote, dossiê, relatório
-- e fechamento do confinamento). Agora: UMA visão com todos os lançamentos de custo por animal e UMA função que
-- soma por componente. As telas (migration seguinte) passam a ler só daqui.
--
--  1. animais.lote_saida_id: lote de onde o animal saiu (venda, abate, morte, descarte, extravio). Sem ele o custo
--     do animal baixado some do lote (INT-04). Preenchido por gatilho (conclude_romaneio e rpc_baixar_animal
--     zeram lote_id; o gatilho pega o valor antigo, sem reescrever essas funções e suas guardas) + retroativo.
--  2. fn_fase_custo_em(): fase do custo pela DATA do lançamento (CONFINAMENTO se o lote tinha confinamento
--     aberto naquele dia; senão RECRIA).
--  3. vw_custo_animal_lancamentos: um lançamento por linha (aquisição, nutrição, sanidade, serviço sanitário,
--     reprodução, saída de estoque apropriada, maquinário, frete). Despesas indiretas rateadas são do PCT-16.
--  4. custo_animais_resumo(): soma por animal e por componente (+ status e "é perda", para separar o custo dos
--     mortos, D-06). custo_animal_itens(): as linhas de um animal, para o extrato do dossiê.
--     custo_lotes_lancamentos(): lançamentos dos lotes por dia e componente, para o relatório de confinamento.
--
-- Idempotente. Não altera nenhuma função existente.

-- ── 1. Lote de saída ────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS lote_saida_id uuid;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'animais_lote_saida_id_fkey') THEN
        ALTER TABLE public.animais
            ADD CONSTRAINT animais_lote_saida_id_fkey
            FOREIGN KEY (lote_saida_id) REFERENCES public.lotes(id) ON DELETE SET NULL;
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_animais_lote_saida
    ON public.animais (tenant_id, lote_saida_id) WHERE lote_saida_id IS NOT NULL;

COMMENT ON COLUMN public.animais.lote_saida_id IS
    'Lote de onde o animal saiu ao ser baixado (venda, abate, morte, descarte, extravio). Preenchido pelo gatilho trg_animais_lote_saida; o lote do custo é COALESCE(lote_id, lote_saida_id).';

CREATE OR REPLACE FUNCTION public.trg_animais_lote_saida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $fn$
BEGIN
    -- O animal deixa o lote E é baixado na mesma gravação (conclude_romaneio, rpc_baixar_animal, mortes na chegada).
    -- Sair do lote vivo (remanejo, soltura do confinamento) não marca saída: o animal segue no custo do lote novo.
    IF OLD.lote_id IS NOT NULL AND NEW.lote_id IS NULL
       AND (NEW.baixa_data IS NOT NULL
            OR upper(coalesce(NEW.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')) THEN
        NEW.lote_saida_id := OLD.lote_id;
    END IF;
    RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS trg_animais_lote_saida ON public.animais;
CREATE TRIGGER trg_animais_lote_saida
    BEFORE UPDATE OF lote_id, status, baixa_data ON public.animais
    FOR EACH ROW EXECUTE FUNCTION public.trg_animais_lote_saida();

-- Retroativo: último lote de onde o animal saiu, pelo histórico de movimentação.
UPDATE public.animais a
   SET lote_saida_id = (
        SELECT h.lote_origem_id
          FROM public.historico_movimentacao_animal h
         WHERE h.animal_id = a.id AND h.tenant_id = a.tenant_id
           AND h.lote_destino_id IS NULL AND h.lote_origem_id IS NOT NULL
         ORDER BY h.data_movimentacao DESC
         LIMIT 1)
 WHERE a.lote_id IS NULL AND a.baixa_data IS NOT NULL AND a.lote_saida_id IS NULL
   AND EXISTS (SELECT 1 FROM public.lotes l
                WHERE l.id = (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                               WHERE h.animal_id = a.id AND h.tenant_id = a.tenant_id
                                 AND h.lote_destino_id IS NULL AND h.lote_origem_id IS NOT NULL
                               ORDER BY h.data_movimentacao DESC LIMIT 1));

-- ── 2. Fase do custo pela data ──────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_fase_custo_em(p_tenant uuid, p_lote uuid, p_data date)
RETURNS text
LANGUAGE sql
STABLE
SET search_path TO 'public'
AS $fn$
    SELECT CASE
        WHEN p_lote IS NOT NULL AND p_data IS NOT NULL AND EXISTS (
            SELECT 1 FROM public.confinamento c
             WHERE c.tenant_id = p_tenant AND c.lote_id = p_lote AND c.deleted_at IS NULL
               AND c.data_inicio IS NOT NULL AND c.data_inicio <= p_data
               AND (c.data_fim IS NULL OR c.data_fim >= p_data)
        ) THEN 'CONFINAMENTO'
        ELSE 'RECRIA'
    END
$fn$;

COMMENT ON FUNCTION public.fn_fase_custo_em(uuid, uuid, date) IS
    'Fase do custo pela data do lançamento: CONFINAMENTO se o lote tem confinamento com data_inicio <= data e (data_fim nula ou >= data); senão RECRIA.';

-- ── 3. Visão: um lançamento de custo por linha ──────────────────────────────────────────────────
CREATE OR REPLACE VIEW public.vw_custo_animal_lancamentos
WITH (security_invoker = true) AS
-- AQUISICAO: o que o animal custou (a compra de gado já redistribui o valor dos mortos no transporte)
SELECT a.tenant_id,
       a.id AS animal_id,
       COALESCE(a.lote_id, a.lote_saida_id) AS lote_id,
       (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS data,
       'AQUISICAO'::text AS componente,
       a.valor_compra AS valor,
       'animais'::text AS origem,
       a.id AS origem_id,
       NULL::text AS fase
  FROM public.animais a
 WHERE a.deleted_at IS NULL AND COALESCE(a.valor_compra, 0) > 0
UNION ALL
-- NUTRICAO: trato lançado (o estorno do trato apaga estas linhas)
SELECT c.tenant_id, c.animal_id,
       COALESCE(c.lote_id, a.lote_id, a.lote_saida_id),
       c.data_consumo,
       'NUTRICAO', c.valor_total_aplicado, 'custos_animal', c.id,
       public.fn_fase_custo_em(c.tenant_id, COALESCE(c.lote_id, a.lote_id, a.lote_saida_id), c.data_consumo)
  FROM public.custos_animal c
  JOIN public.animais a ON a.id = c.animal_id AND a.deleted_at IS NULL
 WHERE COALESCE(c.valor_total_aplicado, 0) <> 0
UNION ALL
-- SANIDADE: produto aplicado, só manejo realizado e não excluído
SELECT sa.tenant_id, sa.animal_id,
       COALESCE(s.lote_id, a.lote_id, a.lote_saida_id),
       COALESCE(sa.data_aplicacao, s.data_manejo),
       'SANIDADE', sa.valor_total_aplicado, 'sanidade_animais', sa.id,
       public.fn_fase_custo_em(sa.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), COALESCE(sa.data_aplicacao, s.data_manejo))
  FROM public.sanidade_animais sa
  JOIN public.sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND upper(coalesce(s.status, '')) = 'REALIZADO'
  JOIN public.animais a ON a.id = sa.animal_id AND a.deleted_at IS NULL
 WHERE COALESCE(sa.valor_total_aplicado, 0) <> 0
UNION ALL
-- SANIDADE_SERVICO: manejo sem produto com custo informado (veterinário, exame): dividido pelos animais tratados
SELECT s.tenant_id, x.animal_id,
       COALESCE(s.lote_id, a.lote_id, a.lote_saida_id),
       s.data_manejo,
       'SANIDADE_SERVICO', s.custo / x.n, 'sanidade', s.id,
       public.fn_fase_custo_em(s.tenant_id, COALESCE(s.lote_id, a.lote_id, a.lote_saida_id), s.data_manejo)
  FROM public.sanidade s
 CROSS JOIN LATERAL (
        SELECT sa.animal_id, count(*) OVER () AS n
          FROM public.sanidade_animais sa WHERE sa.sanidade_id = s.id
        UNION ALL
        SELECT s.animal_id, 1
         WHERE s.animal_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa WHERE sa.sanidade_id = s.id)
       ) x
  JOIN public.animais a ON a.id = x.animal_id AND a.deleted_at IS NULL
 WHERE s.produto_id IS NULL AND COALESCE(s.custo, 0) > 0
   AND s.deleted_at IS NULL AND upper(coalesce(s.status, '')) = 'REALIZADO'
UNION ALL
-- REPRODUCAO: evento com custo, sem contar de novo o fármaco que já entrou pela sanidade ([REF:<evento>])
SELECT e.tenant_id, e.animal_id,
       COALESCE(a.lote_id, a.lote_saida_id),
       e.data_evento,
       'REPRODUCAO', e.custo, 'eventos_reprodutivos', e.id,
       public.fn_fase_custo_em(e.tenant_id, COALESCE(a.lote_id, a.lote_saida_id), e.data_evento)
  FROM public.eventos_reprodutivos e
  JOIN public.animais a ON a.id = e.animal_id AND a.deleted_at IS NULL
 WHERE e.deleted_at IS NULL AND COALESCE(e.custo, 0) > 0
   AND NOT EXISTS (SELECT 1 FROM public.sanidade s
                    WHERE s.tenant_id = e.tenant_id AND s.deleted_at IS NULL
                      AND s.observacao LIKE '%[REF:' || e.id || ']%')
UNION ALL
-- ESTOQUE: saída manual apropriada ao animal (vai direto) ou ao lote (dividida pelos animais PRESENTES na data)
SELECT m.tenant_id, m.animal_id,
       COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id),
       m.data_movimentacao,
       'ESTOQUE', m.quantidade * COALESCE(m.custo_unitario, 0), 'movimentacoes_estoque', m.id,
       public.fn_fase_custo_em(m.tenant_id, COALESCE(m.lote_pecuario_id, a.lote_id, a.lote_saida_id), m.data_movimentacao)
  FROM public.movimentacoes_estoque m
  JOIN public.animais a ON a.id = m.animal_id AND a.deleted_at IS NULL
 WHERE m.deleted_at IS NULL AND m.animal_id IS NOT NULL
   AND m.tipo IN ('SAIDA', 'CONSUMO')
   AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
   AND COALESCE(m.observacao, '') NOT LIKE 'trato_id:%'
   AND COALESCE(m.origem_destino, '') NOT LIKE '%[REF:%'
   AND COALESCE(m.quantidade * COALESCE(m.custo_unitario, 0), 0) <> 0
   AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x
                    WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id)
UNION ALL
SELECT m.tenant_id, es.animal_id,
       m.lote_pecuario_id,
       m.data_movimentacao,
       'ESTOQUE',
       (m.quantidade * COALESCE(m.custo_unitario, 0)) / (count(*) OVER (PARTITION BY m.id))::numeric,
       'movimentacoes_estoque', m.id,
       public.fn_fase_custo_em(m.tenant_id, m.lote_pecuario_id, m.data_movimentacao)
  FROM public.movimentacoes_estoque m
  JOIN public.vw_frota_estadias_lote es
    ON es.lote_id = m.lote_pecuario_id AND es.tenant_id = m.tenant_id
   AND m.data_movimentacao BETWEEN es.ini AND es.fim
 WHERE m.deleted_at IS NULL AND m.animal_id IS NULL AND m.lote_pecuario_id IS NOT NULL
   AND m.tipo IN ('SAIDA', 'CONSUMO')
   AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
   AND COALESCE(m.observacao, '') NOT LIKE 'trato_id:%'
   AND COALESCE(m.origem_destino, '') NOT LIKE '%[REF:%'
   AND COALESCE(m.quantidade * COALESCE(m.custo_unitario, 0), 0) <> 0
   AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x
                    WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id)
UNION ALL
-- MAQUINARIO: apontamento do lote, rateado pelos animais presentes na data (vw_frota_maquinario_animal)
SELECT v.tenant_id, v.animal_id, v.lote_id, ap.data,
       'MAQUINARIO', v.custo_rateado, 'frota_apontamentos', v.apontamento_id,
       public.fn_fase_custo_em(v.tenant_id, v.lote_id, ap.data)
  FROM public.vw_frota_maquinario_animal v
  JOIN public.frota_apontamentos ap ON ap.id = v.apontamento_id
 WHERE COALESCE(v.custo_rateado, 0) <> 0
UNION ALL
-- FRETE: transportadora de compra/interno do lote, rateado pelos animais presentes na data
SELECT v.tenant_id, v.animal_id, v.lote_id, f.data,
       'FRETE', v.custo_rateado, 'frota_fretes', v.frete_id,
       public.fn_fase_custo_em(v.tenant_id, v.lote_id, f.data)
  FROM public.vw_frota_frete_animal v
  JOIN public.frota_fretes f ON f.id = v.frete_id
 WHERE COALESCE(v.custo_rateado, 0) <> 0;

COMMENT ON VIEW public.vw_custo_animal_lancamentos IS
    'Motor único de custo (PCT-14/INT-02): um lançamento de custo por linha e por animal. Despesas indiretas rateadas entram no PCT-16. Leitura só pela função custo_animais_resumo (com a guarda de permissão); sem acesso direto para o navegador.';

-- A visão não tem guarda de permissão do Financeiro: o navegador lê pela função (SECURITY DEFINER com guarda).
REVOKE ALL ON public.vw_custo_animal_lancamentos FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.vw_custo_animal_lancamentos TO service_role;

-- ── 4. Função: soma por animal e por componente ─────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.custo_animais_resumo(
    p_tenant_id  uuid,
    p_animal_ids uuid[] DEFAULT NULL,
    p_lote_id    uuid   DEFAULT NULL,
    p_fazenda_id uuid   DEFAULT NULL
)
RETURNS TABLE (
    animal_id  uuid,
    aquisicao  numeric,
    nutricao   numeric,
    sanidade   numeric,
    reproducao numeric,
    estoque    numeric,
    maquinario numeric,
    frete      numeric,
    despesas   numeric,
    total      numeric,
    status     text,
    lote_id    uuid,
    e_perda    boolean
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    -- Custo é dado financeiro: sem a permissão, nada é calculado.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    WITH alvo AS (
        SELECT a.id, a.status AS st, COALESCE(a.lote_id, a.lote_saida_id) AS lote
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
               sum(l.valor) FILTER (WHERE l.componente = 'ESTOQUE') AS es,
               sum(l.valor) FILTER (WHERE l.componente = 'MAQUINARIO') AS ma,
               sum(l.valor) FILTER (WHERE l.componente = 'FRETE') AS fr,
               sum(l.valor) FILTER (WHERE l.componente = 'DESPESA') AS de,
               sum(l.valor) AS tot
          FROM public.vw_custo_animal_lancamentos l
         WHERE l.tenant_id = p_tenant_id
           AND (p_animal_ids IS NULL OR l.animal_id = ANY (p_animal_ids))
           AND l.animal_id IN (SELECT id FROM alvo)
         GROUP BY l.animal_id
    )
    SELECT al.id,
           COALESCE(s.aq, 0), COALESCE(s.nu, 0), COALESCE(s.sa, 0), COALESCE(s.re, 0),
           COALESCE(s.es, 0), COALESCE(s.ma, 0), COALESCE(s.fr, 0), COALESCE(s.de, 0),
           COALESCE(s.tot, 0),
           al.st,
           al.lote,
           upper(coalesce(al.st, '')) IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO')
      FROM alvo al
      LEFT JOIN soma s ON s.aid = al.id;
END
$fn$;

COMMENT ON FUNCTION public.custo_animais_resumo(uuid, uuid[], uuid, uuid) IS
    'Motor único de custo (PCT-14/INT-02). Uma linha por animal, com os componentes e o total (= soma de vw_custo_animal_lancamentos). e_perda = animal morto, descartado ou extraviado (custo absorvido pelo lote, D-06). Exige financeiro:read.';

REVOKE ALL ON FUNCTION public.custo_animais_resumo(uuid, uuid[], uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.custo_animais_resumo(uuid, uuid[], uuid, uuid) TO authenticated, service_role;

-- ── 5. Função: as linhas de custo de um animal (extrato do dossiê) ──────────────────────────────
CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
RETURNS TABLE (
    data       date,
    componente text,
    valor      numeric,
    descricao  text,
    fase       text,
    origem     text,
    origem_id  uuid
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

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
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
     ORDER BY l.data DESC NULLS LAST, l.componente;
END
$fn$;

REVOKE ALL ON FUNCTION public.custo_animal_itens(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.custo_animal_itens(uuid, uuid) TO authenticated, service_role;

-- ── 6. Função: lançamentos dos lotes por dia e componente (relatório de confinamento) ──────────────
-- Sem a aquisição: o confinamento mede o custo de engordar. Um animal pertence ao lote por COALESCE(lote_id, lote_saida_id).
CREATE OR REPLACE FUNCTION public.custo_lotes_lancamentos(p_tenant_id uuid, p_lote_ids uuid[], p_desde date)
RETURNS TABLE (
    lote_id    uuid,
    data       date,
    componente text,
    valor      numeric
)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT COALESCE(a.lote_id, a.lote_saida_id) AS lid,
           l.data,
           CASE WHEN l.componente = 'SANIDADE_SERVICO' THEN 'SANIDADE' ELSE l.componente END AS comp,
           sum(l.valor)
      FROM public.vw_custo_animal_lancamentos l
      JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant_id
     WHERE l.tenant_id = p_tenant_id
       AND COALESCE(a.lote_id, a.lote_saida_id) = ANY (p_lote_ids)
       AND l.componente <> 'AQUISICAO'
       AND (p_desde IS NULL OR l.data >= p_desde)
     GROUP BY 1, 2, 3
     ORDER BY 2, 3;
END
$fn$;

REVOKE ALL ON FUNCTION public.custo_lotes_lancamentos(uuid, uuid[], date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.custo_lotes_lancamentos(uuid, uuid[], date) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.fn_fase_custo_em(uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_fase_custo_em(uuid, uuid, date) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.trg_animais_lote_saida() FROM PUBLIC, anon, authenticated;
