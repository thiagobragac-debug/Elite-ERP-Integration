-- Teste de 24/12/2026, T-06 e T-17. Depende de 20270505140000 (Lote 15).
-- T-06: a DRE por competência não via a devolução de venda. A receita e o custo ficavam cheios, e a devolução total
--       apagava a receita do mês da venda. Agora a venda fica no mês dela, a devolução entra como dedução no mês em
--       que aconteceu e o custo da mercadoria que voltou é abatido.
-- T-17: o mesmo envio gravava duas devoluções. A tela manda uma chave por devolução; repetida, devolve a já gravada.
do $guarda$
begin
  if md5(replace(pg_get_functiondef('public.financeiro_dre(date,date,uuid,text,text)'::regprocedure), chr(13), '')) <> '135786068551d75b9217a2d69f7c59dd' then
    raise exception 'financeiro_dre mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.registrar_devolucao_venda(uuid,jsonb,text)'::regprocedure)) <> '5677073a0c964d171502e304d1f32651' then
    raise exception 'registrar_devolucao_venda mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.financeiro_dre(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_regime text DEFAULT 'COMPETENCIA'::text, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint, sem_categoria boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_r  text := upper(COALESCE(p_regime, 'COMPETENCIA'));
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
    -- venda, morte e compra de gado pertencem ao centro de custo da bovinocultura (o mesmo do título do acerto)
    v_bov boolean;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    IF v_r NOT IN ('COMPETENCIA', 'CAIXA') THEN
        RAISE EXCEPTION 'Regime inválido: use competência ou caixa.' USING ERRCODE = '22023';
    END IF;
    v_bov := v_cc IS NULL OR v_cc = 'bovinocultura';

    IF v_r = 'CAIXA' THEN
        RETURN QUERY
        WITH m AS (
            SELECT mb.data, mb.origem, mb.titulo_tipo, t.cat, t.fin, t.centro,
                   CASE WHEN mb.tipo = 'CREDITO' THEN mb.valor ELSE -mb.valor END AS v,
                   COALESCE(t.faz, b.fazenda_id) AS faz
              FROM public.movimentos_bancarios mb
              JOIN public.contas_bancarias b ON b.id = mb.conta_bancaria_id
              LEFT JOIN LATERAL (
                  SELECT k.nome AS cat, cp.financiamento_id IS NOT NULL AS fin, cp.centro_custo AS centro, cp.fazenda_id AS faz
                    FROM public.contas_pagar cp LEFT JOIN public.categorias_sistema k ON k.id = cp.categoria_id
                   WHERE mb.titulo_tipo = 'PAGAR' AND cp.id = mb.titulo_id
                  UNION ALL
                  SELECT k.nome, false, cr.centro_custo, cr.fazenda_id
                    FROM public.contas_receber cr LEFT JOIN public.categorias_sistema k ON k.id = cr.categoria_id
                   WHERE mb.titulo_tipo = 'RECEBER' AND cr.id = mb.titulo_id
              ) t ON true
             WHERE mb.tenant_id = v_t AND mb.data BETWEEN p_inicio AND p_fim
        )
        SELECT x.g, x.l, date_trunc('month', x.data::timestamp)::date, round(sum(x.v), 2), count(*), bool_or(x.sc)
          FROM (
            SELECT CASE WHEN m.titulo_tipo = 'RECEBER' THEN 'RECEITA'
                        WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'FINANCIAMENTO'
                        WHEN m.titulo_tipo = 'PAGAR' THEN 'DESPESA' ELSE 'OUTROS' END AS g,
                   CASE WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'Parcelas de financiamento'
                        WHEN m.titulo_tipo IN ('RECEBER', 'PAGAR') THEN COALESCE(NULLIF(btrim(m.cat), ''), 'Sem categoria')
                        WHEN m.origem ILIKE 'TRANSF%' THEN 'Transferências entre contas'
                        WHEN m.origem ILIKE 'ADIANT%' THEN 'Adiantamentos'
                        WHEN m.origem = 'SALDO_INICIAL' THEN 'Saldo inicial das contas'
                        ELSE 'Ajustes e liberação de crédito' END AS l,
                   m.data,
                   CASE WHEN m.titulo_tipo = 'PAGAR' THEN -m.v ELSE m.v END AS v,
                   m.titulo_tipo IN ('RECEBER', 'PAGAR') AND NOT COALESCE(m.fin, false) AND m.cat IS NULL AS sc
              FROM m
             WHERE (p_fazenda IS NULL OR m.faz = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(m.centro)), btrim(split_part(lower(m.centro), ':', 1))))
          ) x
         GROUP BY 1, 2, 3
        HAVING round(sum(x.v), 2) <> 0;
        RETURN;
    END IF;

    RETURN QUERY
    WITH rom AS (
        SELECT r.acerto_data AS data, COALESCE(r.valor_bruto, 0) + COALESCE(r.valor_bonificacoes, 0) AS bruto,
               COALESCE(r.valor_funrural, 0) AS funrural, COALESCE(r.valor_descontos, 0) AS descontos
          FROM public.romaneios r
         WHERE r.tenant_id = v_t AND r.acerto_em IS NOT NULL AND r.acerto_data BETWEEN p_inicio AND p_fim
           AND r.status NOT ILIKE 'cancelad%' AND v_bov AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
    ), nota AS (
        -- nota com título: receita pelo valor cheio; as retenções aparecem como dedução
        SELECT COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS data, COALESCE(n.valor_total, 0) AS bruto,
               COALESCE(n.funrural_retido, 0) + COALESCE(n.iss_retido, 0) + COALESCE(n.irrf_retido, 0) + COALESCE(n.csll_retido, 0)
                   + COALESCE(n.pis_retido, 0) + COALESCE(n.cofins_retido, 0) + COALESCE(n.inss_retido, 0) AS retido,
               t.cat
          FROM public.notas_saida n
          JOIN LATERAL (SELECT max(k.nome) AS cat, count(*) AS n, bool_or(v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1)))) AS cc
                          FROM public.contas_receber c LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
                         WHERE c.nota_saida_id = n.id
                           -- a devolução total cancela os títulos, mas a venda aconteceu: a receita fica e a devolução deduz
                           AND (upper(COALESCE(c.status, '')) <> 'CANCELADO'
                                OR EXISTS (SELECT 1 FROM public.notas_saida_devolucoes d WHERE d.nota_id = n.id))) t ON t.n > 0 AND t.cc
         WHERE n.tenant_id = v_t AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled'
           AND COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
    ), devol_venda AS (
        -- devolução de venda: deduz da receita no mês em que o cliente devolveu
        SELECT (d.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS data, d.valor AS v
          FROM public.notas_saida_devolucoes d
          JOIN public.notas_saida n ON n.id = d.nota_id
         WHERE d.tenant_id = v_t AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled'
           AND (d.created_at AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
           AND EXISTS (SELECT 1 FROM public.contas_receber c WHERE c.nota_saida_id = n.id AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1)))))
    ), receber AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat
          FROM public.contas_receber c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO'
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))
           AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = c.romaneio_id AND r.acerto_em IS NOT NULL AND r.acerto_data IS NOT NULL)
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.id = c.nota_saida_id AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled')
    ), pagar AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat,
               (c.compra_id IS NOT NULL OR lower(btrim(COALESCE(k.nome, ''))) = 'compra de animais') AS gado,
               -- quanto da nota foi para o estoque (vira custo no consumo)
               CASE WHEN c.entrada_estoque_ids IS NOT NULL THEN 1
                    WHEN c.nota_entrada_id IS NOT NULL THEN public.fn_nota_entrada_fracao_estoque(c.nota_entrada_id)
                    ELSE 0 END AS est
          FROM public.contas_pagar c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.financiamento_id IS NULL
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))
    ), devol AS (
        -- devolução que virou crédito (nota já paga ou de mês fechado): reduz a compra no mês em que foi devolvida
        SELECT (d.created_at AT TIME ZONE 'America/Sao_Paulo')::date AS data, d.valor_credito AS v, t.cat,
               COALESCE((SELECT sum((e ->> 'quantidade')::numeric * i.valor_total / NULLIF(i.quantidade_estoque, 0)) FILTER (WHERE i.is_storable)
                                / NULLIF(sum((e ->> 'quantidade')::numeric * i.valor_total / NULLIF(i.quantidade_estoque, 0)), 0)
                           FROM jsonb_array_elements(CASE WHEN jsonb_typeof(d.itens) = 'array' THEN d.itens ELSE '[]'::jsonb END) e
                           JOIN public.notas_entrada_itens i ON i.id = (e ->> 'item_id')::uuid),
                        public.fn_nota_entrada_fracao_estoque(d.nota_id)) AS est
          FROM public.compras_devolucoes d
          JOIN LATERAL (SELECT max(k.nome) AS cat, count(*) AS n
                          FROM public.contas_pagar c LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
                         WHERE c.nota_entrada_id = d.nota_id AND c.tipo_retencao IS NULL
                           AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))) t ON t.n > 0
         WHERE d.tenant_id = v_t AND COALESCE(d.valor_credito, 0) > 0
           AND (d.created_at AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR d.fazenda_id = p_fazenda)
    ), bicho AS (
        SELECT CASE WHEN upper(a.status) IN ('VENDIDO', 'ABATIDO') THEN COALESCE(r.acerto_data, a.baixa_data) ELSE a.baixa_data END AS data,
               upper(a.status) IN ('VENDIDO', 'ABATIDO') AS venda, COALESCE(a.valor_compra, 0) AS v
          FROM public.animais a
          LEFT JOIN public.romaneios r ON r.id = a.romaneio_id AND r.acerto_em IS NOT NULL
         WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND v_bov AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
           AND upper(COALESCE(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')
    ), mov AS (
        SELECT m.data_ef AS data,
               CASE WHEN m.tipo = 'ENTRADA' THEN -1 ELSE 1 END * m.qtd_ef * COALESCE(m.custo_unitario, 0) AS v,
               CASE WHEN m.origem IN ('VENDA', 'DEVOLUCAO_VENDA') THEN 'CUSTO_PRODUTOS'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO', 'out') AND COALESCE(m.origem, '') = 'INVENTARIO' THEN 'PERDA'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') AND public.fn_saida_e_descarte(m.origem_destino, m.motivo) THEN 'PERDA'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') AND (m.motivo ILIKE 'ajuste%' OR m.origem_destino ILIKE 'ajuste de esto%') THEN 'PERDA'
                    ELSE 'INSUMO' END AS g,
               CASE WHEN COALESCE(m.origem, '') = 'INVENTARIO' THEN 'Faltas de inventário'
                    WHEN public.fn_saida_e_descarte(m.origem_destino, m.motivo) THEN 'Perdas e vencimentos'
                    ELSE 'Ajustes manuais de estoque (saídas)' END AS lbl,
               COALESCE(k.nome, 'Sem categoria do produto') AS cat
          FROM (
                SELECT a.*, a.data_movimentacao AS data_ef, a.quantidade AS qtd_ef, false AS volta
                  FROM public.movimentacoes_estoque a
                 WHERE a.tenant_id = v_t AND a.data_movimentacao BETWEEN p_inicio AND p_fim
                UNION ALL
                -- saída de mês fechado estornada depois: o mês fechado não muda e a volta entra na data do estorno
                SELECT o.*, e.data_movimentacao, -e.quantidade, true
                  FROM public.movimentacoes_estoque e
                  JOIN public.movimentacoes_estoque o ON o.tenant_id = e.tenant_id
                   AND o.id = CASE WHEN e.observacao ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN substr(e.observacao, 12)::uuid END
                 WHERE e.tenant_id = v_t AND e.deleted_at IS NULL AND e.data_movimentacao BETWEEN p_inicio AND p_fim
                   AND e.observacao LIKE 'estorno_de:%' AND o.tipo IN ('SAIDA', 'CONSUMO', 'out')
                   AND public.fn_mes_ja_fechado_em(o.tenant_id, o.fazenda_id, o.data_movimentacao, e.created_at)
               ) m
          JOIN public.produtos p ON p.id = m.produto_id
          LEFT JOIN public.categorias_sistema k ON k.id = p.categoria_id
         WHERE m.deleted_at IS NULL
           AND (p_fazenda IS NULL OR m.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(m.centro_custo)), btrim(split_part(lower(m.centro_custo), ':', 1))))
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%' AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.origem, '') <> 'DEVOLUCAO_COMPRA'
           AND (
                ((m.tipo IN ('SAIDA', 'CONSUMO') OR (m.tipo = 'out' AND COALESCE(m.origem, '') = 'INVENTARIO'))
                 -- saída estornada não é consumo (a de mês fechado fica no mês dela e volta no mês do estorno)
                 AND (m.volta
                      OR NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id
                                        AND NOT public.fn_mes_ja_fechado_em(m.tenant_id, m.fazenda_id, m.data_movimentacao, x.created_at))))
             OR (m.tipo = 'ENTRADA'
                 -- mercadoria devolvida pelo cliente volta pelo custo da saída e deixa de ser custo da venda;
                 -- devolução de trato/manejo desfeito reduz o consumo; sobra de inventário e ajuste não são perda negativa
                 AND (m.observacao LIKE 'estorno_trato_id:%' OR m.origem_destino LIKE '[ESTORNO%' OR m.origem = 'DEVOLUCAO_VENDA')
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id))
           )
    ), transito AS (
        SELECT (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date AS data,
               (i->>'perda_transito')::numeric * COALESCE((i->>'custo_unitario')::numeric, 0) AS v
          FROM public.transferencias_estoque t CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
         WHERE t.tenant_id = v_t AND t.status = 'RECEBIDA' AND COALESCE((i->>'perda_transito')::numeric, 0) > 0
           AND (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR t.origem_fazenda_id = p_fazenda) AND v_cc IS NULL
    ), baixa AS (
        SELECT b.data, b.titulo_tipo, b.juros_multa, b.desconto
          FROM public.titulos_baixas b
          LEFT JOIN public.contas_pagar cp ON b.titulo_tipo = 'PAGAR' AND cp.id = b.titulo_id
          LEFT JOIN public.contas_receber cr ON b.titulo_tipo = 'RECEBER' AND cr.id = b.titulo_id
         WHERE b.tenant_id = v_t AND NOT b.estornada AND b.data BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR COALESCE(cp.fazenda_id, cr.fazenda_id) = p_fazenda)
           AND (v_cc IS NULL OR v_cc IN (lower(btrim(COALESCE(cp.centro_custo, cr.centro_custo))), btrim(split_part(lower(COALESCE(cp.centro_custo, cr.centro_custo)), ':', 1))))
    ), fin AS (
        -- juro real gravado em cada parcela (valor_juros); parcela sem o dado (contrato antigo) cai na média do contrato (estimativa)
        SELECT c.data_vencimento AS data, COALESCE(c.valor_juros, COALESCE(c.valor_original, c.valor_total) * GREATEST(f.total_a_pagar - f.valor, 0) / NULLIF(f.total_a_pagar, 0)) AS v, (c.valor_juros IS NULL) AS est
          FROM public.contas_pagar c JOIN public.financiamentos f ON f.id = c.financiamento_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.data_vencimento BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR v_cc IN (lower(btrim(c.centro_custo)), btrim(split_part(lower(c.centro_custo), ':', 1))))
    ), tudo AS (
        SELECT 'RECEITA' AS g, 'Venda de Animais' AS l, data, bruto AS v, false AS sc FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Funrural sobre a venda de animais', data, funrural, false FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Descontos do frigorífico', data, descontos, false FROM rom
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, bruto, cat IS NULL FROM nota
        UNION ALL SELECT 'DEDUCAO', 'Retenções nas notas de saída', data, retido, false FROM nota
        UNION ALL SELECT 'DEDUCAO', 'Devoluções de venda', data, v, false FROM devol_venda
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, v, cat IS NULL FROM receber
        UNION ALL SELECT 'CUSTO_ANIMAIS', 'Compra dos animais vendidos', data, v, false FROM bicho WHERE venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT 'PERDA', 'Animais mortos, descartados ou extraviados (valor de compra)', data, v, false FROM bicho WHERE NOT venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT g, CASE g WHEN 'PERDA' THEN lbl WHEN 'CUSTO_PRODUTOS' THEN 'Produtos vendidos (custo médio)' ELSE cat END, data, v, false FROM mov
        UNION ALL SELECT 'PERDA', 'Perdas em trânsito entre fazendas', data, v, false FROM transito
        UNION ALL SELECT 'DESPESA', COALESCE(cat, 'Sem categoria'), data, v * (1 - est), cat IS NULL AND est < 1 FROM pagar WHERE NOT gado
        UNION ALL SELECT 'INFO', 'Compras de animais no período', data, v, false FROM pagar WHERE gado
        UNION ALL SELECT 'INFO', 'Compras de insumos que foram para o estoque', data, v * est, false FROM pagar WHERE NOT gado AND est > 0
        UNION ALL SELECT 'DESPESA', COALESCE(cat, 'Sem categoria'), data, -v * (1 - est), cat IS NULL AND est < 1 FROM devol
        UNION ALL SELECT 'INFO', 'Compras de insumos que foram para o estoque', data, -v * est, false FROM devol WHERE est > 0
        UNION ALL SELECT 'FIN_DESPESA', 'Juros e multas pagos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', 'Descontos concedidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Juros e multas recebidos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Descontos obtidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', CASE WHEN est THEN 'Juros de financiamentos (estimado)' ELSE 'Juros de financiamentos' END, data, v, false FROM fin
    )
    SELECT t.g, t.l, date_trunc('month', t.data::timestamp)::date, round(sum(t.v), 2), count(*), bool_or(t.sc)
      FROM tudo t
     WHERE COALESCE(t.v, 0) <> 0
     GROUP BY 1, 2, 3
    HAVING round(sum(t.v), 2) <> 0;
END $function$;

-- assinatura nova: a chave é opcional, a chamada antiga continua valendo
drop function public.registrar_devolucao_venda(uuid,jsonb,text);
CREATE OR REPLACE FUNCTION public.registrar_devolucao_venda(p_nota uuid, p_itens jsonb, p_motivo text, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    it        public.notas_saida_itens%ROWTYPE;
    x         jsonb;
    t         record;
    v_dev     uuid := coalesce(p_chave, gen_random_uuid());
    v_origem  text;
    v_qtd     numeric;
    v_ja      numeric;
    v_valor   numeric;
    v_total   numeric := 0;
    v_resta   numeric;
    v_take    numeric;
    v_abatido numeric := 0;
    v_credito numeric;
    v_fator   numeric;
    v_custo   numeric;
    v_dep     uuid;
    v_cc      text;
    v_mov     numeric;
    v_entradas int := 0;
    v_pct     numeric;
    v_com     numeric;
    v_com_ajuste numeric := 0;
    v_com_paga boolean := false;
    cm        record;
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar devolução de venda.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo da devolução (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Informe os itens devolvidos.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    -- mesmo envio repetido (duas abas, queda da internet): a trava da nota acima põe os dois em fila
    IF p_chave IS NOT NULL THEN
        SELECT sum(d.valor) INTO v_total FROM public.notas_saida_devolucoes d WHERE d.devolucao = p_chave AND d.nota_id = n.id;
        IF v_total IS NOT NULL THEN
            RETURN jsonb_build_object('devolucao', p_chave, 'valor_devolvido', v_total, 'repetida', true);
        END IF;
        v_total := 0;
    END IF;
    IF n.status = 'canceled' THEN RAISE EXCEPTION 'A nota está cancelada: não há o que devolver.'; END IF;
    IF n.romaneio_id IS NOT NULL THEN
        RAISE EXCEPTION 'Nota de venda de animais: o desfazimento é pelo estorno do acerto do romaneio, não por devolução.';
    END IF;
    v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);

    FOR x IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_qtd := round(coalesce((x->>'quantidade')::numeric, 0), 4);
        IF v_qtd <= 0 THEN RAISE EXCEPTION 'A quantidade devolvida deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
        SELECT * INTO it FROM public.notas_saida_itens WHERE id = (x->>'item_id')::uuid AND nota_id = n.id;
        IF NOT FOUND THEN RAISE EXCEPTION 'Item não pertence a esta nota.' USING ERRCODE = '22023'; END IF;
        SELECT COALESCE(sum(d.quantidade), 0) INTO v_ja FROM public.notas_saida_devolucoes d WHERE d.item_id = it.id;
        IF v_ja + v_qtd > it.quantidade THEN
            RAISE EXCEPTION 'DEVOLUCAO_ACIMA: o item "%" foi vendido em % e já teve % devolvido(s); não dá para devolver mais % .',
                COALESCE(it.descricao, '?'), trim_scale(it.quantidade), trim_scale(v_ja), trim_scale(v_qtd);
        END IF;
        v_valor := round(v_qtd * it.total / NULLIF(it.quantidade, 0), 2);
        v_total := v_total + v_valor;
        INSERT INTO public.notas_saida_devolucoes (tenant_id, nota_id, item_id, devolucao, quantidade, valor, motivo)
        VALUES (n.tenant_id, n.id, it.id, v_dev, v_qtd, v_valor, trim(p_motivo));

        -- estoque: só quando a venda baixou estoque deste produto (a baixa é a "saída original" da nota)
        IF it.produto_id IS NOT NULL THEN
            SELECT sum(m.quantidade), sum(m.quantidade * m.custo_unitario) / NULLIF(sum(m.quantidade), 0),
                   (array_agg(m.deposito_id))[1], max(m.centro_custo)
              INTO v_mov, v_custo, v_dep, v_cc
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = n.tenant_id AND m.origem_destino = v_origem AND m.tipo = 'SAIDA' AND m.produto_id = it.produto_id
               AND m.deleted_at IS NULL AND COALESCE(m.motivo, '') <> 'ESTORNO';
            IF v_mov IS NOT NULL AND v_mov > 0 AND it.quantidade > 0 THEN
                v_fator := v_mov / it.quantidade;           -- unidade da nota -> unidade de estoque (embalagem)
                INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade,
                        data_movimentacao, origem_destino, responsavel, custo_unitario, origem, motivo, observacao, centro_custo)
                VALUES (n.tenant_id, n.fazenda_id, it.produto_id, v_dep, 'ENTRADA', round(v_qtd * v_fator, 4), public.fn_hoje(),
                        'Devolução de venda: ' || v_origem, 'Sistema', COALESCE(v_custo, 0), 'DEVOLUCAO_VENDA', 'DEVOLUCAO',
                        left(trim(p_motivo), 200), v_cc);
                v_entradas := v_entradas + 1;
            END IF;
        END IF;
    END LOOP;

    -- financeiro: abate os títulos em aberto, do último vencimento para o primeiro
    v_resta := v_total;
    FOR t IN SELECT c.id, c.valor_total FROM public.contas_receber c
              WHERE c.nota_saida_id = n.id AND c.status = 'PENDENTE' AND COALESCE(c.valor_baixado, 0) = 0
              ORDER BY c.data_vencimento DESC, c.id DESC
    LOOP
        EXIT WHEN v_resta <= 0;
        v_take := least(v_resta, t.valor_total);
        IF v_take >= t.valor_total THEN
            UPDATE public.contas_receber SET status = 'CANCELADO' WHERE id = t.id;
        ELSE
            UPDATE public.contas_receber SET valor_total = round(valor_total - v_take, 2) WHERE id = t.id;
        END IF;
        v_resta := round(v_resta - v_take, 2);
        v_abatido := v_abatido + v_take;
    END LOOP;
    v_credito := round(v_total - v_abatido, 2);
    IF v_credito > 0 THEN
        INSERT INTO public.adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, descricao)
        VALUES (n.tenant_id, n.fazenda_id, n.cliente_id, 'CLIENTE', 'OUTRO', v_credito, public.fn_hoje(),
                left('Crédito de devolução da NF ' || n.numero_nota || ': ' || trim(p_motivo), 200));
    END IF;

    -- comissão do pedido: acompanha a devolução (só a parte ainda pendente)
    SELECT p.comissao_percentual INTO v_pct FROM public.pedidos_venda p WHERE p.id = n.pedido_id AND p.tenant_id = n.tenant_id;
    IF COALESCE(v_pct, 0) > 0 THEN
        v_com := round(v_total * v_pct / 100, 2);
        FOR cm IN SELECT cp.id, cp.valor_total FROM public.contas_pagar cp
                  WHERE cp.nota_saida_id = n.id AND cp.descricao LIKE 'Comissão%' AND cp.status = 'PENDENTE'
                  ORDER BY cp.data_vencimento DESC, cp.id DESC
        LOOP
            EXIT WHEN v_com <= 0;
            v_take := least(v_com, cm.valor_total);
            IF v_take >= cm.valor_total THEN
                UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE id = cm.id;
            ELSE
                UPDATE public.contas_pagar SET valor_total = round(valor_total - v_take, 2) WHERE id = cm.id;
            END IF;
            v_com := round(v_com - v_take, 2);
            v_com_ajuste := v_com_ajuste + v_take;
        END LOOP;
        v_com_paga := v_com > 0 AND EXISTS (SELECT 1 FROM public.contas_pagar cp WHERE cp.nota_saida_id = n.id AND cp.descricao LIKE 'Comissão%' AND cp.status NOT IN ('PENDENTE', 'CANCELADO'));
    END IF;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'DEVOLUCAO', left(trim(p_motivo) || ' (R$ ' || public.fmt_brl(v_total) || ')' || CASE WHEN v_com_ajuste > 0 THEN ' — comissão pendente reduzida em R$ ' || public.fmt_brl(v_com_ajuste) ELSE '' END || CASE WHEN v_com_paga THEN ' — comissão já paga: tratar no financeiro' ELSE '' END, 500), auth.uid());

    RETURN jsonb_build_object('devolucao', v_dev, 'valor_devolvido', v_total, 'abatido_em_titulos', v_abatido,
                              'credito_do_cliente', v_credito, 'entradas_de_estoque', v_entradas,
                              'comissao_reduzida', v_com_ajuste, 'comissao_ja_paga', v_com_paga, 'repetida', false);
END
$function$;
revoke all on function public.registrar_devolucao_venda(uuid,jsonb,text,uuid) from public, anon;
grant execute on function public.registrar_devolucao_venda(uuid,jsonb,text,uuid) to authenticated, service_role;
