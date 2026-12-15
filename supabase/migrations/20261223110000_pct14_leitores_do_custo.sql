-- PCT-14 · Motor único de custo do animal (INT-02, parte 2: os leitores passam a ler do motor).
-- Depende de 20261223100000_pct14_motor_custo_animal.sql.
--
-- Cada função abaixo foi reescrita a partir da definição VIVA no banco (09/12/2026), mantendo as guardas de
-- permissão do PCT-04 (fn_pode_modulo) e de sessão de suporte do PCT-03c (auth_helpers.pode_acessar_tenant).
--  · get_dashboard_custeio     — custo por animal vem de custo_animais_resumo; soma as perdas dos animais mortos,
--                                descartados e extraviados dos lotes ativos (INT-04, D-06): custo_arroba = com perdas
--                                (padrão), custo_arroba_sem_perdas ao lado.
--  · margem_romaneio           — custo de aquisição, nutrição, sanidade, maquinário/frete e outros dos animais do
--                                romaneio, ANTES e DEPOIS de concluir (INT-01 = ROM-01, EST-01).
--  · financeiro_custo_por_lote — acrescenta o custo dos animais que passaram pelo lote (FIN-10, parte do custo).
--  · encerrar_ciclo_confinamento — o servidor calcula o custo do ciclo; o valor enviado pelo navegador é ignorado.
--  · DROP da visão vw_custeio_cabeca_diario (constantes inventadas; sem uso no app).

-- ── get_dashboard_custeio ───────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_result JSONB;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), 0);

    WITH custo AS (
        -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id
          FROM public.custo_animais_resumo(v_auth_tenant, NULL, NULL, p_fazenda_id) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((CURRENT_DATE - a.created_at::date), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, (peso * v_rend / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM base), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- ── margem_romaneio ─────────────────────────────────────────────────────────────────────────────
-- Continua SECURITY INVOKER (a RLS de romaneios vale); o custo vem do motor, que tem a própria guarda.
CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    r           public.romaneios%ROWTYPE;
    v_receita   numeric;
    v_total     int := 0;
    v_sem       int := 0;
    v_aquis     numeric := 0;
    v_nut       numeric := 0;
    v_san       numeric := 0;
    v_maq       numeric := 0;
    v_outros    numeric := 0;
    v_custo     numeric := 0;
    v_perdas    numeric := 0;
    v_ids       uuid[];
BEGIN
    -- Custo e margem são dado financeiro (PCT-04).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o resultado da venda.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    v_receita := COALESCE(r.valor_liquido, r.valor_bruto, r.valor_estimado, 0);

    SELECT array_agg(ra.animal_id) INTO v_ids
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id AND a.tenant_id = r.tenant_id
     WHERE ra.romaneio_id = p_romaneio;

    -- Motor único: o custo do animal é o mesmo do painel, do dossiê e do Financeiro, antes e depois de concluir.
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE NOT c.e_perda AND c.total <= 0),
           COALESCE(SUM(c.aquisicao), 0),
           COALESCE(SUM(c.nutricao), 0),
           COALESCE(SUM(c.sanidade), 0),
           COALESCE(SUM(c.maquinario + c.frete), 0),
           COALESCE(SUM(c.estoque + c.despesas + c.reproducao), 0),
           COALESCE(SUM(c.total), 0),
           COALESCE(SUM(c.total) FILTER (WHERE c.e_perda), 0)
      INTO v_total, v_sem, v_aquis, v_nut, v_san, v_maq, v_outros, v_custo, v_perdas
      FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c;

    RETURN jsonb_build_object(
        'receita', v_receita,
        'custo_aquisicao', round(v_aquis, 2),
        'margem', v_receita - v_aquis,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_aquis) / v_receita * 100, 1) END,
        'custo_sanidade', round(v_san, 2),
        'custo_nutricao', round(v_nut, 2),
        'custo_maquinario', round(v_maq, 2),
        'custo_outros', round(v_outros, 2),
        'custo_perdas', round(v_perdas, 2),
        'custo_total', round(v_custo, 2),
        'margem_completa', round(v_receita - v_custo, 2),
        'margem_completa_pct', CASE WHEN v_receita > 0
              THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem
    );
END
$function$;

REVOKE ALL ON FUNCTION public.margem_romaneio(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.margem_romaneio(uuid) TO authenticated, service_role;

-- ── financeiro_custo_por_lote ───────────────────────────────────────────────────────────────────
-- Mantém as colunas de contas (despesas, receitas, resultado); acrescenta o custo dos animais que passaram pelo
-- lote (motor único) e passa o custo por cabeça a dividir pelas cabeças que ENTRARAM, não pelas de hoje.
DROP FUNCTION IF EXISTS public.financeiro_custo_por_lote(uuid);

CREATE FUNCTION public.financeiro_custo_por_lote(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, status text, cabecas bigint, despesas numeric, receitas numeric, custo_por_cabeca numeric, resultado numeric, despesas_em_aberto numeric,
               cabecas_entraram bigint, perdas_qtd bigint, custo_aquisicao numeric, custo_nutricao numeric, custo_sanidade numeric, custo_outros numeric, custo_perdas numeric, custo_animais numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH desp AS (
        SELECT x.l, sum(CASE WHEN x.st = 'PAGO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) pago,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_pagar c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_pagar c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'PAGAR'
          ) x GROUP BY x.l
    ), rec AS (
        SELECT x.l, sum(CASE WHEN x.st = 'RECEBIDO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) recebido,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_receber c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_receber c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'RECEBER'
          ) x GROUP BY x.l
    ), cab AS (
        -- Motor único: os animais que passaram pelo lote (vivos, vendidos, abatidos e baixados).
        SELECT r.lote_id AS l,
               count(*) AS entraram,
               count(*) FILTER (WHERE r.e_perda) AS perdas_qtd,
               sum(r.aquisicao) AS aquis,
               sum(r.nutricao) AS nut,
               sum(r.sanidade) AS san,
               sum(r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas) AS outros,
               sum(r.total) FILTER (WHERE r.e_perda) AS perdas,
               sum(r.total) AS total
          FROM public.custo_animais_resumo(v_tenant) r
         WHERE r.lote_id IS NOT NULL
         GROUP BY r.lote_id
    )
    SELECT l.id, l.nome, l.status,
           (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'),
           round(COALESCE(d.pago, 0) + COALESCE(d.aberto, 0), 2),
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0), 2),
           CASE WHEN COALESCE(c.entraram, 0) > 0 THEN round(c.total / c.entraram, 2) END,
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0) - COALESCE(d.pago, 0) - COALESCE(d.aberto, 0), 2),
           round(COALESCE(d.aberto, 0), 2),
           COALESCE(c.entraram, 0),
           COALESCE(c.perdas_qtd, 0),
           round(COALESCE(c.aquis, 0), 2),
           round(COALESCE(c.nut, 0), 2),
           round(COALESCE(c.san, 0), 2),
           round(COALESCE(c.outros, 0), 2),
           round(COALESCE(c.perdas, 0), 2),
           round(COALESCE(c.total, 0), 2)
      FROM public.lotes l
      LEFT JOIN desp d ON d.l = l.id
      LEFT JOIN rec r ON r.l = l.id
      LEFT JOIN cab c ON c.l = l.id
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND (d.l IS NOT NULL OR r.l IS NOT NULL OR c.l IS NOT NULL)
     ORDER BY COALESCE(c.total, 0) + COALESCE(d.pago, 0) + COALESCE(d.aberto, 0) DESC;
END $function$;

REVOKE ALL ON FUNCTION public.financeiro_custo_por_lote(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_custo_por_lote(uuid) TO authenticated, service_role;

-- ── encerrar_ciclo_confinamento ─────────────────────────────────────────────────────────────────
-- O custo do ciclo é calculado aqui: soma dos componentes (exceto aquisição) dos animais do lote com data entre
-- a entrada e a saída. O parâmetro p_custo_total_ciclo continua na assinatura (compatibilidade), mas é ignorado.
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gmd_realizado numeric, p_dof_real integer, p_arrobas_produzidas numeric, p_custo_total_ciclo numeric, p_gta text, p_liberar_animais boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
    v_custo_ciclo numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, lote_id, data_inicio, status INTO v_ciclo
      FROM confinamento
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    IF v_ciclo.status = 'archived' THEN
        RAISE EXCEPTION 'Este curral não está mais ativo (já foi encerrado). Atualize a página.';
    END IF;

    IF p_data_fim IS NULL OR p_data_fim > v_hoje THEN
        RAISE EXCEPTION 'A data de saída não pode ser futura.';
    END IF;
    IF v_ciclo.data_inicio IS NOT NULL AND p_data_fim < v_ciclo.data_inicio THEN
        RAISE EXCEPTION 'A data de saída não pode ser anterior à entrada (%).', v_ciclo.data_inicio;
    END IF;
    IF p_peso_final IS NULL OR p_peso_final <= 0 OR p_peso_final > 1500 THEN
        RAISE EXCEPTION 'Peso médio de saída inválido (informe entre 1 e 1500 kg).';
    END IF;
    IF v_destino NOT IN ('ABATE', 'PASTO', 'VENDA', 'OUTRO') THEN
        RAISE EXCEPTION 'Destino inválido: %.', COALESCE(p_destino, '(vazio)');
    END IF;
    IF v_destino IN ('ABATE', 'VENDA') AND NULLIF(btrim(COALESCE(p_gta, '')), '') IS NULL THEN
        RAISE EXCEPTION 'A GTA é obrigatória para o destino selecionado.';
    END IF;

    -- Abate: animal em carência de abate na data de saída não pode sair (mesma regra do embarque).
    IF v_destino = 'ABATE' AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(DISTINCT a.id), max(c.liberacao) INTO v_bloq, v_lib
          FROM public.fn_animais_em_carencia_abate(v_tenant, p_data_fim) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE a.lote_id = v_ciclo.lote_id;
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Bloqueio sanitário: % animal(is) do lote estão em carência de abate (liberação em %). Aguarde a liberação ou escolha outro destino.',
                v_bloq, to_char(v_lib, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- Custo do ciclo calculado no servidor (motor único): tudo que o lote consumiu entre a entrada e a saída,
    -- sem o custo de aquisição (o confinamento mede o custo de engordar, não o do boi magro). Inclui os animais
    -- que morreram no ciclo (D-06). O valor vindo do navegador não vale. Sem nenhum lançamento o custo fica
    -- DESCONHECIDO (NULL), não R$ 0,00.
    IF v_ciclo.lote_id IS NOT NULL THEN
        SELECT sum(l.valor) INTO v_custo_ciclo
          FROM public.vw_custo_animal_lancamentos l
          JOIN animais a ON a.id = l.animal_id AND a.tenant_id = v_tenant
         WHERE l.tenant_id = v_tenant
           AND COALESCE(a.lote_id, a.lote_saida_id) = v_ciclo.lote_id
           AND l.componente <> 'AQUISICAO'
           AND l.data BETWEEN COALESCE(v_ciclo.data_inicio, DATE '1900-01-01') AND p_data_fim;
    END IF;

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = p_gmd_realizado,
           dof_real = p_dof_real,
           arrobas_produzidas = p_arrobas_produzidas,
           custo_total_ciclo = round(v_custo_ciclo, 2),
           gta = NULLIF(btrim(COALESCE(p_gta, '')), '')
     WHERE id = p_id;

    -- Recria/Pasto: só os animais VIVOS do lote saem do confinamento (vendido/morto/excluído ficam
    -- como estão). Abate e venda têm fluxo próprio (romaneio).
    IF v_destino = 'PASTO' AND COALESCE(p_liberar_animais, false) AND v_ciclo.lote_id IS NOT NULL THEN
        UPDATE animais SET lote_id = NULL
         WHERE tenant_id = v_tenant AND lote_id = v_ciclo.lote_id AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- O custo só volta na resposta para quem lê o Financeiro (a função é DEFINER).
    RETURN jsonb_build_object('success', true, 'animais_liberados', v_liberados,
                              'custo_total_ciclo', CASE WHEN auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read')
                                                        THEN round(v_custo_ciclo, 2) END);
END;
$function$;

-- ── Visão com constantes inventadas ─────────────────────────────────────────────────────────────
-- (nutrição = quantidade × R$ 1, sanidade 0, R$ 1,50/dia fixo, @ = peso ÷ 30). Sem uso no app e sem dependentes.
DROP VIEW IF EXISTS public.vw_custeio_cabeca_diario;
