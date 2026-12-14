-- PCT-15 · Resultado e fechamento do lote (INT-07, INT-08 = PNL-01, REB-18, VIVO-10; parte 1: o motor do resultado).
-- Depende do motor de custo do PCT-14 (vw_custo_animal_lancamentos / custo_animais_resumo) e da restrição por fazenda
-- do PCT-05. Nada aqui soma custo por conta própria: tudo vem de custo_animais_resumo().
--
--  1. fn_resultado_lotes_calc()  — números por lote, uma só passada pelo motor de custo (interna; sem acesso do navegador).
--  2. resultado_lote(lote)       — o resultado de UM lote (jsonb). Lote encerrado devolve o retrato gravado.
--  3. resultado_lotes(fazenda)   — a mesma conta para todos os lotes da fazenda (Financeiro › Custo por lote).
--  4. lotes_fechamento + lote_finalizar() — "Encerrar lote": apura no servidor, grava o retrato e muda o status.
--  5. Bezerro nascido: custo zero até a desmama (D-06) em custo_animais_resumo() e custo_animal_itens().
--  6. Parâmetros em fazendas.configuracoes.pecuaria: custoArrobaSemPerdas (0/1, padrão 0 = "com perdas") e
--     diasDesmama (padrão 205).
--
-- @ = 15 kg de carcaça. Rendimento de saída = parâmetro rendimentoCarcaca (padrão 52%); o de entrada é 4 p.p. menor
-- (mesma regra de arrobasProduzidasPorAnimal em src/utils/zootecnia.ts). Idempotente.

-- ── 1. Cálculo por lote (interno) ───────────────────────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.fn_resultado_lote_json(public.resultado_lote_calc, boolean, public.lotes);
DROP FUNCTION IF EXISTS public.fn_resultado_lotes_calc(uuid, uuid[], uuid);
DROP TYPE IF EXISTS public.resultado_lote_calc;

CREATE TYPE public.resultado_lote_calc AS (
    lote_id                   uuid,
    cabecas_entraram          integer,
    cabecas_atuais            integer,
    vendidas                  integer,
    perdas_qtd                integer,
    custo_aquisicao           numeric,
    custo_nutricao            numeric,
    custo_sanidade            numeric,
    custo_outros              numeric,
    custo_total_com_perdas    numeric,
    custo_perdas              numeric,
    custo_vendidos            numeric,
    receita                   numeric,
    receita_estimada          boolean,
    arrobas_entrada           numeric,
    arrobas_saida             numeric,
    arrobas_vendidas          numeric,
    arrobas_produzidas        numeric,
    custo_producao_com_perdas numeric,
    custo_producao_sem_perdas numeric,
    cabeca_dias               numeric,
    rendimento_saida_pct      numeric
);

CREATE FUNCTION public.fn_resultado_lotes_calc(p_tenant uuid, p_lote_ids uuid[], p_fazenda uuid DEFAULT NULL)
RETURNS SETOF public.resultado_lote_calc
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
DECLARE
    v_rc  numeric := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52);
    v_rce numeric;
BEGIN
    v_rce := v_rc - 4;   -- DIFERENCA_RENDIMENTO_ENTRADA_PP (src/utils/zootecnia.ts)

    RETURN QUERY
    WITH base AS (
        -- Motor único: uma linha por animal (lote = COALESCE(lote_id, lote_saida_id)), com o custo por componente.
        SELECT r.animal_id, r.lote_id AS lid, r.aquisicao, r.nutricao, r.sanidade,
               r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas AS outros,
               r.total, r.e_perda,
               upper(coalesce(r.status, '')) AS st,
               a.peso_inicial, a.peso_atual, a.valor_venda, a.romaneio_id,
               a.lote_id AS lote_atual, rx.acerto_em
          FROM public.custo_animais_resumo(p_tenant, NULL, NULL, p_fazenda) r
          JOIN public.animais a ON a.id = r.animal_id
          LEFT JOIN public.romaneios rx ON rx.id = a.romaneio_id
         WHERE r.lote_id = ANY (p_lote_ids)
    ), rom AS (
        -- Carcaça real do acerto, para ratear entre os animais do romaneio pelo peso de embarque.
        SELECT ro.id AS rid, ro.peso_carcaca_kg AS carcaca,
               sum(ra.peso_embarque) FILTER (WHERE ra.peso_embarque > 0) AS peso_emb,
               count(*) AS n
          FROM public.romaneios ro
          JOIN public.romaneios_animais ra ON ra.romaneio_id = ro.id
         WHERE ro.tenant_id = p_tenant
           AND ro.id IN (SELECT romaneio_id FROM base WHERE romaneio_id IS NOT NULL)
         GROUP BY ro.id, ro.peso_carcaca_kg
    ), arr AS (
        SELECT b.lid,
               -- só animais com peso de entrada medem produção (sem ele, a @ de saída inteira viraria "produzida")
               sum(b.peso_inicial * v_rce / 100.0 / 15.0)
                   FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_ent,
               sum(CASE
                       WHEN b.st IN ('VENDIDO', 'ABATIDO') THEN
                           CASE WHEN COALESCE(rm.carcaca, 0) > 0
                                THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                              THEN ra.peso_embarque / rm.peso_emb
                                                              ELSE 1.0 / NULLIF(rm.n, 0) END
                                ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * v_rc / 100.0 / 15.0
                           END
                       ELSE COALESCE(NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * v_rc / 100.0 / 15.0
                   END) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_sai,
               sum(CASE
                       WHEN COALESCE(rm.carcaca, 0) > 0
                            THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                          THEN ra.peso_embarque / rm.peso_emb
                                                          ELSE 1.0 / NULLIF(rm.n, 0) END
                       ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * v_rc / 100.0 / 15.0
                   END) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS a_vend
          FROM base b
          LEFT JOIN public.romaneios_animais ra ON ra.animal_id = b.animal_id AND ra.romaneio_id = b.romaneio_id
          LEFT JOIN rom rm ON rm.rid = b.romaneio_id
         GROUP BY b.lid
    ), est AS (
        SELECT e.lote_id AS lid, sum(GREATEST(e.fim - e.ini, 0))::numeric AS dias
          FROM public.vw_frota_estadias_lote e
         WHERE e.tenant_id = p_tenant AND e.lote_id = ANY (p_lote_ids)
         GROUP BY e.lote_id
    ), soma AS (
        SELECT b.lid,
               count(*)::int AS entraram,
               count(*) FILTER (WHERE b.lote_atual = b.lid AND b.st IN ('ATIVO', 'QUARENTENA', 'EM_TRANSITO'))::int AS atuais,
               count(*) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO'))::int AS vendidas,
               count(*) FILTER (WHERE b.e_perda)::int AS perdas,
               sum(b.aquisicao) AS aq, sum(b.nutricao) AS nu, sum(b.sanidade) AS sa, sum(b.outros) AS ou,
               sum(b.total) AS tot,
               sum(b.total) FILTER (WHERE b.e_perda) AS perd,
               sum(b.total) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO') AND NOT b.e_perda) AS vend,
               sum(b.valor_venda) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS rec,
               bool_or(b.st IN ('VENDIDO', 'ABATIDO') AND b.acerto_em IS NULL) AS rec_est,
               sum(b.total - b.aquisicao) AS prod_all,
               sum(b.total - b.aquisicao) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS prod_ok
          FROM base b
         GROUP BY b.lid
    )
    SELECT s.lid, s.entraram, s.atuais, s.vendidas, s.perdas,
           round(COALESCE(s.aq, 0), 2), round(COALESCE(s.nu, 0), 2), round(COALESCE(s.sa, 0), 2), round(COALESCE(s.ou, 0), 2),
           round(COALESCE(s.tot, 0), 2), round(COALESCE(s.perd, 0), 2), round(COALESCE(s.vend, 0), 2),
           round(COALESCE(s.rec, 0), 2), COALESCE(s.rec_est, false),
           round(COALESCE(ar.a_ent, 0), 3), round(COALESCE(ar.a_sai, 0), 3), round(COALESCE(ar.a_vend, 0), 3),
           round(COALESCE(ar.a_sai, 0) - COALESCE(ar.a_ent, 0), 3),
           -- numerador do custo da @ produzida: custo sem a aquisição. Com perdas: o custo dos que morreram também entra.
           round(COALESCE(s.prod_all, 0), 2),
           round(COALESCE(s.prod_ok, 0), 2),
           COALESCE(es.dias, 0),
           v_rc
      FROM soma s
      LEFT JOIN arr ar ON ar.lid = s.lid
      LEFT JOIN est es ON es.lid = s.lid;
END
$fn$;

REVOKE ALL ON FUNCTION public.fn_resultado_lotes_calc(uuid, uuid[], uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_resultado_lotes_calc(uuid, uuid[], uuid) TO service_role;

-- jsonb de UM lote a partir da linha de cálculo (compartilhado por resultado_lote e resultado_lotes).
CREATE OR REPLACE FUNCTION public.fn_resultado_lote_json(c public.resultado_lote_calc, p_sem_perdas boolean, p_lote public.lotes)
RETURNS jsonb
LANGUAGE sql
STABLE
AS $fn$
    SELECT jsonb_build_object(
        'lote_id', p_lote.id,
        'lote_nome', p_lote.nome,
        'status', p_lote.status,
        'cabecas_entraram', c.cabecas_entraram,
        'cabecas_atuais', c.cabecas_atuais,
        'vendidas', c.vendidas,
        'perdas_qtd', c.perdas_qtd,
        'custo_aquisicao', c.custo_aquisicao,
        'custo_nutricao', c.custo_nutricao,
        'custo_sanidade', c.custo_sanidade,
        'custo_outros', c.custo_outros,
        'custo_total_com_perdas', c.custo_total_com_perdas,
        'custo_perdas', c.custo_perdas,
        'custo_vendidos', c.custo_vendidos,
        'receita', c.receita,
        'receita_estimada', c.receita_estimada,
        'arrobas_entrada', c.arrobas_entrada,
        'arrobas_saida', c.arrobas_saida,
        'arrobas_vendidas', c.arrobas_vendidas,
        'arrobas_produzidas', c.arrobas_produzidas,
        'rendimento_saida_pct', c.rendimento_saida_pct,
        'cabeca_dias', c.cabeca_dias,
        -- D-06: os dois números sempre calculados; o principal vem do parâmetro por fazenda (padrão: com perdas).
        'custo_arroba_produzida_com_perdas',
            CASE WHEN c.arrobas_produzidas > 0 THEN round(c.custo_producao_com_perdas / c.arrobas_produzidas, 2) END,
        'custo_arroba_produzida_sem_perdas',
            CASE WHEN c.arrobas_produzidas > 0 THEN round(c.custo_producao_sem_perdas / c.arrobas_produzidas, 2) END,
        'custo_arroba_produzida',
            CASE WHEN c.arrobas_produzidas > 0
                 THEN round(CASE WHEN p_sem_perdas THEN c.custo_producao_sem_perdas ELSE c.custo_producao_com_perdas END
                            / c.arrobas_produzidas, 2) END,
        'principal_sem_perdas', p_sem_perdas,
        'custo_arroba_vendida', CASE WHEN c.arrobas_vendidas > 0 THEN round(c.custo_vendidos / c.arrobas_vendidas, 2) END,
        'custo_cabeca_dia', CASE WHEN c.cabeca_dias > 0 THEN round(c.custo_producao_com_perdas / c.cabeca_dias, 2) END,
        'margem', round(c.receita - c.custo_vendidos - c.custo_perdas, 2),
        'margem_pct', CASE WHEN c.receita > 0 THEN round((c.receita - c.custo_vendidos - c.custo_perdas) / c.receita * 100, 1) END,
        'margem_cabeca', CASE WHEN c.vendidas > 0 THEN round((c.receita - c.custo_vendidos - c.custo_perdas) / c.vendidas, 2) END,
        'margem_arroba', CASE WHEN c.arrobas_vendidas > 0 THEN round((c.receita - c.custo_vendidos - c.custo_perdas) / c.arrobas_vendidas, 2) END,
        'custo_producao_com_perdas', c.custo_producao_com_perdas,
        'custo_producao_sem_perdas', c.custo_producao_sem_perdas,
        'fechado', false
    )
$fn$;

REVOKE ALL ON FUNCTION public.fn_resultado_lote_json(public.resultado_lote_calc, boolean, public.lotes) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_resultado_lote_json(public.resultado_lote_calc, boolean, public.lotes) TO authenticated, service_role;

-- ── 4a. Tabela do retrato do fechamento ─────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.lotes_fechamento (
    lote_id    uuid PRIMARY KEY REFERENCES public.lotes(id) ON DELETE CASCADE,
    tenant_id  uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid,
    fechado_em timestamptz NOT NULL DEFAULT now(),
    fechado_por uuid,
    dados      jsonb NOT NULL
);
COMMENT ON TABLE public.lotes_fechamento IS
    'PCT-15/REB-18: retrato do resultado do lote no dia em que foi encerrado (lote_finalizar). Não muda se um custo for lançado depois.';

ALTER TABLE public.lotes_fechamento ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS lotes_fechamento_select ON public.lotes_fechamento;
CREATE POLICY lotes_fechamento_select ON public.lotes_fechamento FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read'));

DROP POLICY IF EXISTS restricao_fazenda ON public.lotes_fechamento;
CREATE POLICY restricao_fazenda ON public.lotes_fechamento AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    WITH CHECK (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));

-- Só leitura pelo navegador; a gravação é de lote_finalizar() (SECURITY DEFINER).
REVOKE ALL ON public.lotes_fechamento FROM PUBLIC, anon;
GRANT SELECT ON public.lotes_fechamento TO authenticated;
GRANT ALL ON public.lotes_fechamento TO service_role;

SELECT auth_helpers.suporte_aplicar_restricao();

-- ── 2. resultado_lote ───────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.resultado_lote(p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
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
    RETURN public.fn_resultado_lote_json(c, v_sem, v_lt);
END
$fn$;

REVOKE ALL ON FUNCTION public.resultado_lote(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resultado_lote(uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public.resultado_lote(uuid) IS
    'PCT-15/INT-07: resultado de UM lote lido do motor de custo (custo_animais_resumo). Custo da @ produzida (com e sem perdas, D-06), custo cabeça-dia, receita e margem. Lote encerrado devolve o retrato gravado. Exige financeiro:read.';

-- ── 3. resultado_lotes (lista) ──────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.resultado_lotes(p_fazenda_id uuid DEFAULT NULL)
RETURNS SETOF jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_sem    boolean;
    v_ids    uuid[];
    lt       public.lotes%ROWTYPE;
    c        public.resultado_lote_calc;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    v_sem := public.fn_pecuaria_parametro(v_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    SELECT array_agg(l.id) INTO v_ids
      FROM public.lotes l
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id);

    FOR c IN SELECT * FROM public.fn_resultado_lotes_calc(v_tenant, COALESCE(v_ids, ARRAY[]::uuid[]), p_fazenda_id) LOOP
        SELECT * INTO lt FROM public.lotes l WHERE l.id = c.lote_id;
        RETURN NEXT COALESCE(
            (SELECT f.dados || jsonb_build_object('fechado', true, 'fechado_em', f.fechado_em)
               FROM public.lotes_fechamento f WHERE f.lote_id = c.lote_id),
            public.fn_resultado_lote_json(c, v_sem, lt));
    END LOOP;
    RETURN;
END
$fn$;

REVOKE ALL ON FUNCTION public.resultado_lotes(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resultado_lotes(uuid) TO authenticated, service_role;

-- ── 4b. lote_finalizar: "Encerrar lote" ─────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.lote_finalizar(p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
DECLARE
    v_lt    public.lotes%ROWTYPE;
    v_vivos int;
    v_res   jsonb;
    v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    SELECT * INTO v_lt FROM public.lotes l WHERE l.id = p_lote_id AND l.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lote não encontrado.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(v_lt.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode encerrar lotes.' USING ERRCODE = '42501';
    END IF;
    -- O encerramento grava o resultado financeiro: quem encerra precisa poder ver o Financeiro.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: encerrar o lote grava o resultado financeiro. Peça a quem tem acesso ao Financeiro.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_lt.fazenda_id);

    IF upper(coalesce(v_lt.status, '')) = 'FINALIZADO' THEN
        RAISE EXCEPTION 'Este lote já foi encerrado.' USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_vivos
      FROM public.animais a
     WHERE a.tenant_id = v_lt.tenant_id AND a.lote_id = p_lote_id AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) NOT IN ('ABATIDO', 'MORTO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'EXCLUIDO', 'TRANSFERIDO');
    IF v_vivos > 0 THEN
        RAISE EXCEPTION 'O lote "%" ainda tem % animal(is). Venda, abata ou remaneje todos antes de encerrar.', v_lt.nome, v_vivos
            USING ERRCODE = 'P0001';
    END IF;

    v_res := public.resultado_lote(p_lote_id);   -- ainda não há retrato: calcula ao vivo

    INSERT INTO public.lotes_fechamento (lote_id, tenant_id, fazenda_id, fechado_por, dados)
         VALUES (p_lote_id, v_lt.tenant_id, v_lt.fazenda_id, auth.uid(), v_res || jsonb_build_object('fechado_em_data', v_hoje))
    ON CONFLICT (lote_id) DO NOTHING;

    UPDATE public.lotes SET status = 'FINALIZADO'
     WHERE id = p_lote_id AND tenant_id = v_lt.tenant_id;

    RETURN v_res || jsonb_build_object('fechado', true);
END
$fn$;

REVOKE ALL ON FUNCTION public.lote_finalizar(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lote_finalizar(uuid) TO authenticated, service_role;

-- Lotes que ficaram vazios e ainda ativos depois de um romaneio (o front oferece "Encerrar lote").
CREATE OR REPLACE FUNCTION public.romaneio_lotes_zerados(p_romaneio uuid)
RETURNS TABLE (lote_id uuid, lote_nome text)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
#variable_conflict use_column
DECLARE v_t uuid;
BEGIN
    SELECT r.tenant_id INTO v_t FROM public.romaneios r WHERE r.id = p_romaneio;
    IF v_t IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_t) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver lotes.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT l.id, l.nome
      FROM public.lotes l
     WHERE l.tenant_id = v_t AND l.deleted_at IS NULL AND upper(coalesce(l.status, 'ATIVO')) = 'ATIVO'
       AND l.id IN (SELECT DISTINCT COALESCE(a.lote_id, a.lote_saida_id)
                      FROM public.animais a
                     WHERE a.tenant_id = v_t AND a.romaneio_id = p_romaneio
                       AND COALESCE(a.lote_id, a.lote_saida_id) IS NOT NULL)
       AND NOT EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = v_t AND a.lote_id = l.id AND a.deleted_at IS NULL
                          AND upper(coalesce(a.status, '')) NOT IN ('ABATIDO', 'MORTO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'EXCLUIDO', 'TRANSFERIDO'));
END
$fn$;

REVOKE ALL ON FUNCTION public.romaneio_lotes_zerados(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.romaneio_lotes_zerados(uuid) TO authenticated, service_role;

-- ── 5. Bezerro nascido: custo zero até a desmama (D-06) ─────────────────────────────────────────
-- Partido da definição VIVA (inclui a guarda de fazenda do PCT-05). O animal "Nascido" com data de nascimento não
-- recebe custo (trato, sanidade, estoque...) com data anterior ao nascimento + diasDesmama (padrão 205 dias).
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
               -- bezerro nascido na fazenda: custo zero até a desmama (D-06)
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento') AND a.data_nascimento IS NOT NULL
                    THEN a.data_nascimento + v_desmama END AS fim_cria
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
          JOIN alvo al0 ON al0.id = l.animal_id
         WHERE l.tenant_id = p_tenant_id
           AND (p_animal_ids IS NULL OR l.animal_id = ANY (p_animal_ids))
           AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria)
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
$function$;

REVOKE ALL ON FUNCTION public.custo_animais_resumo(uuid, uuid[], uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.custo_animais_resumo(uuid, uuid[], uuid, uuid) TO authenticated, service_role;

-- Extrato do animal (dossiê): mesma regra da cria, partido da definição viva.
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
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
     ORDER BY l.data DESC NULLS LAST, l.componente;
END
$function$;

REVOKE ALL ON FUNCTION public.custo_animal_itens(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.custo_animal_itens(uuid, uuid) TO authenticated, service_role;
