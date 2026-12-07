-- Carência única, GMD/ocupação consistentes e encerramento transacional do confinamento.
--
-- NÃO APLICADA: o responsável valida e aplica (nunca `supabase db push`;
-- usar `supabase db query --linked -f`). Idempotente. Independente da 20261208140000.
-- Dependências já aplicadas: fn_pode_modulo, 20261206200000 (carência/dashboard), 20261206140000 (pastos).
--
-- O que muda
--  1) fn_animais_em_carencia_abate (interna) + get_animais_em_carencia (RPC): UMA regra de carência
--     de abate para lista de animais, KPIs e confinamento = a do romaneio (process_romaneio_embarque):
--     só manejo REALIZADO, não excluído, vale o maior entre carencia_dias e carencia_abate_dias, alvo =
--     animal direto | animais do sanidade_animais | lote legado sem sanidade_animais. Sem janela de
--     histórico e sem o corte de 1000 linhas da consulta direta (a RPC é paginável com .range()).
--  2) vw_animais_metricas_dashboard: computed_gmd deixa de ser "GMD de vida" e passa a vir das
--     pesagens reais (tabela `pesagens`, deleted_at nulo; intervalos plausíveis ±5 kg/dia dos últimos
--     90 dias, ponderado por dias). Ganha em_carencia_abate / carencia_abate_ate (colunas ao final)
--     para o filtro "ocultar em carência" rodar no banco (nada de `not.in` com centenas de uuids).
--  3) calculate_herd_gmd / calculate_lotes_gmd: só animais vivos (ATIVO/QUARENTENA), teto de
--     plausibilidade ±5 kg/dia, janela de 30 dias e média ponderada por dias (igual get_dashboard_gmd).
--  4) "Animal vivo" = ATIVO + QUARENTENA na lotação do pasto (get_paddock_lotation_summary) e no
--     bloqueio de reforma/exclusão com animais (trg_valida_pasto_com_animais).
--  5) encerrar_ciclo_confinamento (NOVA): encerra o ciclo numa transação, bloqueia destino ABATE com
--     animais em carência, libera só animais vivos do lote (destino PASTO) e NÃO cria pesagem sintética.

DO $guard$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe.';
    END IF;
END
$guard$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1) Carência de abate: regra única
-- ─────────────────────────────────────────────────────────────────────────────
-- Interna (SECURITY INVOKER: a RLS do sanidade vale para quem chama). p_tenant_id NULL = todos os
-- tenants visíveis a quem chama (usado pela view, que é security_invoker).
CREATE OR REPLACE FUNCTION public.fn_animais_em_carencia_abate(p_tenant_id uuid, p_ref date DEFAULT NULL)
RETURNS TABLE (animal_id uuid, liberacao date, manejo text)
LANGUAGE sql
STABLE
AS $function$
    WITH m AS (
        SELECT s.id, s.tenant_id, s.animal_id, s.lote_id,
               COALESCE(NULLIF(s.produto, ''), s.titulo) AS manejo,
               (s.data_manejo + GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)))::date AS liberacao
          FROM public.sanidade s
         WHERE s.deleted_at IS NULL
           AND s.status = 'REALIZADO'
           AND (p_tenant_id IS NULL OR s.tenant_id = p_tenant_id)
           AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
           AND s.data_manejo + GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0))
               >= COALESCE(p_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
    )
    SELECT m.animal_id, m.liberacao, m.manejo FROM m WHERE m.animal_id IS NOT NULL
    UNION ALL
    SELECT sa.animal_id, m.liberacao, m.manejo
      FROM m JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
     WHERE sa.animal_id IS NOT NULL
    UNION ALL
    SELECT a.id, m.liberacao, m.manejo
      FROM m
      JOIN public.animais a ON a.lote_id = m.lote_id AND a.tenant_id = m.tenant_id AND a.deleted_at IS NULL
     WHERE m.animal_id IS NULL
       AND m.lote_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id);
$function$;

REVOKE ALL ON FUNCTION public.fn_animais_em_carencia_abate(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_animais_em_carencia_abate(uuid, date) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.get_animais_em_carencia(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS TABLE (animal_id uuid, brinco text, lote_id uuid, fazenda_id uuid, manejo text, liberacao date, dias_restantes integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_auth_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF v_auth_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Um registro por animal vivo (a liberação mais distante vence), ordenado de forma estável
    -- para a paginação por .range() não repetir/pular linhas.
    RETURN QUERY
    SELECT x.id, x.brinco::text, x.lote_id, x.fazenda_id, x.manejo, x.liberacao, (x.liberacao - v_hoje)::integer
      FROM (
          SELECT DISTINCT ON (a.id)
                 a.id, a.brinco, a.lote_id, a.fazenda_id, c.manejo, c.liberacao
            FROM public.fn_animais_em_carencia_abate(v_auth_tenant, v_hoje) c
            JOIN public.animais a
              ON a.id = c.animal_id
             AND a.tenant_id = v_auth_tenant
             AND a.deleted_at IS NULL
             AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           WHERE (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           ORDER BY a.id, c.liberacao DESC
      ) x
     ORDER BY x.liberacao, x.brinco, x.id;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_animais_em_carencia(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_animais_em_carencia(uuid, uuid) TO authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2) vw_animais_metricas_dashboard: GMD real das pesagens + carência de abate
--    (as colunas existentes mantêm nome/tipo/ordem; as novas entram no final)
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE VIEW public.vw_animais_metricas_dashboard
WITH (security_invoker = true) AS
 SELECT a.id,
    a.tenant_id,
    a.fazenda_id,
    a.brinco,
    a.raca,
    a.sexo,
    a.fase_atual,
    a.status,
    a.created_at,
    a.lote_id,
    a.peso_inicial,
    a.peso_atual,
    a.peso_objetivo,
    a.data_nascimento,
    a.pelagem,
    a.origem,
    a.mae_brinco,
    a.pai_brinco,
    a.valor_compra,
    a.categoria,
    a.finalidade,
    a.pasto_id,
    a.romaneio_id,
    a.brinco_eletronico,
    a.valor_venda,
    a.sanidade_ok,
    a.data_ultima_pesagem,
    a.deleted_at,
    COALESCE(EXTRACT(year FROM age(now(), a.data_nascimento::timestamp with time zone)) * 12::numeric + EXTRACT(month FROM age(now(), a.data_nascimento::timestamp with time zone)), 0::numeric)::integer AS computed_age_months,
    COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) AS computed_weight,
    COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) - COALESCE(a.peso_inicial, 0::numeric) AS computed_gain,
    EXTRACT(epoch FROM age(now(), a.created_at)) / 86400::numeric AS computed_days_on_farm,
    g.gmd AS computed_gmd,
    f.peso_meta_abate,
        CASE
            WHEN COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) >= COALESCE(f.peso_meta_abate, 500::numeric) THEN 0::numeric
            WHEN g.gmd > 0::numeric THEN (COALESCE(f.peso_meta_abate, 500::numeric) - COALESCE(a.peso_atual, a.peso_inicial, 0::numeric)) / g.gmd
            ELSE NULL::numeric
        END AS computed_dias_abate,
        CASE
            WHEN COALESCE(a.peso_atual, a.peso_inicial, 0::numeric) >= COALESCE(f.peso_meta_abate, 500::numeric) THEN CURRENT_DATE
            WHEN g.gmd > 0::numeric THEN CURRENT_DATE + ((COALESCE(f.peso_meta_abate, 500::numeric) - COALESCE(a.peso_atual, a.peso_inicial, 0::numeric)) / g.gmd)::integer
            ELSE NULL::date
        END AS data_estimada_abate,
    a.nome,
    a.castrado,
    a.data_nascimento_estimada,
    a.categoria_manual,
    COALESCE(p.partos, 0::bigint)::integer AS partos,
    car.liberacao AS carencia_abate_ate,
    (car.liberacao IS NOT NULL) AS em_carencia_abate
   FROM public.animais a
     LEFT JOIN public.fazendas f ON a.fazenda_id = f.id
     -- GMD das PESAGENS reais: intervalos consecutivos plausíveis (±5 kg/dia) dos últimos 90 dias,
     -- ponderado pelos dias (soma dos ganhos ÷ soma dos dias). Sem intervalo válido = 0 ("sem dado"),
     -- igual ao comportamento anterior para animal sem histórico. Antes: (peso_atual - peso_inicial)
     -- ÷ dias desde o cadastro = GMD de vida, que não reflete o desempenho recente.
     LEFT JOIN LATERAL ( SELECT COALESCE(sum(q.ganho) / NULLIF(sum(q.dias), 0)::numeric, 0::numeric) AS gmd
           FROM ( SELECT pe.data_pesagem,
                         pe.peso - lag(pe.peso) OVER w AS ganho,
                         (pe.data_pesagem - lag(pe.data_pesagem) OVER w) AS dias
                    FROM public.pesagens pe
                   WHERE pe.animal_id = a.id
                     AND pe.tenant_id = a.tenant_id
                     AND pe.deleted_at IS NULL
                  WINDOW w AS (ORDER BY pe.data_pesagem, pe.created_at)) q
          WHERE q.dias > 0
            AND q.data_pesagem > (now() AT TIME ZONE 'America/Sao_Paulo')::date - 90
            AND q.data_pesagem <= (now() AT TIME ZONE 'America/Sao_Paulo')::date
            AND (q.ganho / q.dias::numeric) BETWEEN -5 AND 5) g ON true
     LEFT JOIN LATERAL ( SELECT count(*) AS partos
           FROM public.eventos_reprodutivos er
          WHERE er.animal_id = a.id AND er.tenant_id = a.tenant_id AND er.deleted_at IS NULL AND lower(er.tipo_evento) = 'parto'::text AND (COALESCE(lower(er.status), 'completed'::text) <> ALL (ARRAY['cancelled'::text, 'draft'::text]))) p ON true
     LEFT JOIN ( SELECT c.animal_id, max(c.liberacao) AS liberacao
           FROM public.fn_animais_em_carencia_abate(NULL, NULL) c
          GROUP BY c.animal_id) car ON car.animal_id = a.id
  WHERE a.deleted_at IS NULL;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3) GMD do rebanho e dos lotes: vivos, plausível, janela, ponderado
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.calculate_herd_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_gmd NUMERIC;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pares AS (
      SELECT p.data_pesagem,
             p.peso - LAG(p.peso) OVER w                   AS ganho,
             (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
        FROM public.pesagens p
        JOIN public.animais a
          ON a.id = p.animal_id AND a.tenant_id = p.tenant_id AND a.deleted_at IS NULL
         AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
       WHERE p.tenant_id = v_auth_tenant
         AND p.deleted_at IS NULL
         AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
      WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    )
    SELECT COALESCE(ROUND(SUM(ganho) / NULLIF(SUM(dias), 0)::NUMERIC, 3), 0) INTO v_gmd
      FROM pares
     WHERE dias > 0
       AND data_pesagem >  v_hoje - 30
       AND data_pesagem <= v_hoje
       AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5;

    RETURN v_gmd;
END;
$function$;

CREATE OR REPLACE FUNCTION public.calculate_lotes_gmd(p_tenant_id uuid, p_lote_ids uuid[])
RETURNS TABLE(lote_id uuid, gmd numeric, animais_pesados integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_auth_tenant uuid;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    RETURN QUERY
    WITH pares AS (
      SELECT a.lote_id AS lote,
             p.animal_id,
             p.data_pesagem,
             p.peso - LAG(p.peso) OVER w                   AS ganho,
             (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
        FROM public.pesagens p
        JOIN public.animais a ON a.id = p.animal_id
       WHERE p.tenant_id = v_auth_tenant
         AND a.tenant_id = v_auth_tenant
         AND p.deleted_at IS NULL
         AND a.deleted_at IS NULL
         AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         AND a.lote_id = ANY (p_lote_ids)
      WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
      SELECT * FROM pares
       WHERE dias > 0
         AND data_pesagem >  v_hoje - 30
         AND data_pesagem <= v_hoje
         AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5
    )
    SELECT v.lote,
           ROUND(SUM(v.ganho) / NULLIF(SUM(v.dias), 0)::numeric, 3)::numeric,
           COUNT(DISTINCT v.animal_id)::integer
      FROM validos v
     GROUP BY v.lote;
END;
$function$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4) Animal vivo = ATIVO + QUARENTENA na lotação do pasto
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pastos_ativos AS (
      SELECT p.id, p.area, p.status, p.capacidade_ua
      FROM public.pastos p
      WHERE p.tenant_id = v_auth_tenant
        AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        AND p.deleted_at IS NULL
    ),
    animais_ativos AS (
      SELECT a.pasto_id,
             CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0 ELSE 1 END AS ua
      FROM public.animais a
      WHERE a.tenant_id = v_auth_tenant
        AND a.deleted_at IS NULL
        AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
        AND a.pasto_id IN (SELECT id FROM pastos_ativos)
    )
    SELECT jsonb_build_object(
      'pastos_total',    (SELECT COUNT(*) FROM pastos_ativos),
      'area_total',      COALESCE((SELECT SUM(area) FROM pastos_ativos), 0),
      'ua_total',        COALESCE((SELECT SUM(ua) FROM animais_ativos), 0),
      'cabecas_total',   (SELECT COUNT(*) FROM animais_ativos),
      'media_lotacao',   COALESCE((SELECT SUM(ua) FROM animais_ativos)
                                  / NULLIF((SELECT SUM(area) FROM pastos_ativos WHERE area > 0), 0), 0),
      'capacidade_total', COALESCE((SELECT SUM(area * COALESCE(NULLIF(capacidade_ua, 0), 1.0)) FROM pastos_ativos), 0),
      'pastos_descanso', (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'resting'),
      'pastos_reforma',  (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'em_reforma')
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_valida_pasto_com_animais()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_qtd integer;
BEGIN
  IF (NEW.status = 'em_reforma' AND NEW.status IS DISTINCT FROM OLD.status)
     OR (NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL) THEN
    SELECT count(*) INTO v_qtd
      FROM public.animais a
     WHERE a.pasto_id = NEW.id
       AND a.deleted_at IS NULL
       AND upper(a.status) IN ('ATIVO', 'QUARENTENA');
    IF v_qtd > 0 THEN
      IF NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL THEN
        RAISE EXCEPTION 'Ação bloqueada: o pasto tem % animal(is) alocado(s). Remaneje-os antes de excluir.', v_qtd;
      END IF;
      RAISE EXCEPTION 'Ação bloqueada: o pasto tem % animal(is) alocado(s). Remaneje-os antes de iniciar a reforma.', v_qtd;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5) Encerramento do ciclo de confinamento (transacional)
--    Sem pesagem sintética: o peso médio de saída fica no próprio ciclo (peso_final); as pesagens
--    individuais reais vêm da tela de Pesagem. Falhou algo = o ciclo NÃO encerra.
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(
    p_id                  uuid,
    p_tenant_id           uuid,
    p_data_fim            date,
    p_peso_final          numeric,
    p_destino             text,
    p_gmd_realizado       numeric,
    p_dof_real            integer,
    p_arrobas_produzidas  numeric,
    p_custo_total_ciclo   numeric,
    p_gta                 text,
    p_liberar_animais     boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_auth_tenant();
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF v_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_tenant THEN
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

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = p_gmd_realizado,
           dof_real = p_dof_real,
           arrobas_produzidas = p_arrobas_produzidas,
           custo_total_ciclo = p_custo_total_ciclo,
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

    RETURN jsonb_build_object('success', true, 'animais_liberados', v_liberados);
END;
$function$;

REVOKE ALL ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, numeric, integer, numeric, numeric, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.encerrar_ciclo_confinamento(uuid, uuid, date, numeric, text, numeric, integer, numeric, numeric, text, boolean) TO authenticated;
