-- Etapa 1, parte 5 das criações: arroba e carcaça só para quem é vendido por arroba.
-- A arroba é uma unidade (15 kg de carcaça, 30 kg de peso vivo) e continua igual para todos. O que passa a depender da
-- espécie é quem entra na conta e o rendimento de carcaça: o configurado na fazenda é do gado, as outras usam o da tabela.
-- Preço configurado e cotações são do boi: nenhuma outra espécie é avaliada por eles.
-- Nada muda para os bovinos. Rodar depois de 20270509150000 e 20270509155000, que reescreveram três destas funções.
-- Cenário: supabase/tests/cenario_especies_parte5.sql

do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.financeiro_dre_economico(date,date,uuid,text)', 'a74c311afb562cc52bd1e2dec5d87ea6'),
    ('public.financeiro_projecao_vendas(uuid)', '4e5e17a10e422374a74ad3f4cf9cb55a'),
    ('public.fn_confinamento_fechamento(uuid,uuid,date,numeric)', '7871fd0bb20dbf03e79aa9689b702373'),
    ('public.fn_romaneio_item_nota(uuid,numeric)', '8443eb4ac03271dc7740da00add2448b'),
    ('public.get_animais_embarque(uuid,uuid)', '0ea1917bb31fe1eddd1a43fd67e8e498'),
    ('public.frota_frete_salvar(jsonb)', '1bb2a7909facc022751315b133b78f50'),
    ('public.get_dashboard_custo_arroba_produzida(uuid,uuid,integer)', 'f861d72658c25c0c6d55493751a94ca3'),
    ('public.get_nutricao_indicadores_lote(uuid,uuid,integer)', 'b4a5221c8795c2118a583263e7595a77'),
    ('public.mercado_ponto_equilibrio(uuid,uuid,uuid,numeric,numeric)', '2562a29c8d7a84668b91298639faeded'),
    ('public.rebanho_indicadores(uuid,date,date)', '837696192bf4e0c215884445173a9d5d'),
    ('public.registrar_acerto_romaneio(uuid,uuid,jsonb)', '12c2e5e3aa90823d19c8bec7158f4224'),
    ('public.relatorio_vendas_por_comprador(date,date,uuid)', '5e130831a28924c3cf72fd7a6eed04b1'),
    ('public.get_painel_executivo(uuid,uuid[])', '3648ac4b93ef942ddcab91cb6ff32dc8'),
    ('public.trg_lotes_metas_possiveis()', '85b38054c4e8a71c9cb4c79d28646c28')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
  for r in select * from (values
    ('fn_resultado_lotes_das_linhas', 'cbe032b3aba1e0a655cc79d8ca35ac3d'),
    ('get_dashboard_custeio', '18179f847195ad2782d4046798742c27')
  ) x(funcao, esperado) loop
    if (select md5(replace(p.prosrc, chr(13), '')) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = r.funcao)
       is distinct from r.esperado then
      raise exception '% não está como a migration 20270509150000 deixou; aplique-a antes ou refaça esta', r.funcao;
    end if;
  end loop;
  if md5(pg_get_viewdef('public.vw_frota_fretes'::regclass, true)) <> 'ec27be861424431b7cdd46bb65335f4b' then
    raise exception 'vw_frota_fretes mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

alter table public.especies add constraint especies_arroba_e_unidade check (not vende_por_arroba or kg_por_arroba = 15);

-- Romaneio antigo sem animais ficou sem espécie: é de antes de existir outra criação, vale como gado.
create function public.fn_vende_por_arroba(p_especie text)
 returns boolean
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  SELECT coalesce((SELECT e.vende_por_arroba FROM public.especies e WHERE e.id = coalesce(p_especie, 'bovino')), false)
$function$;

create function public.fn_rendimento_carcaca(p_tenant uuid, p_especie text, p_fazenda uuid)
 returns numeric
 language sql
 stable
 set search_path to 'public', 'pg_temp'
as $function$
  SELECT CASE WHEN coalesce(p_especie, 'bovino') = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda)
              ELSE (SELECT e.rendimento_padrao_pct FROM public.especies e WHERE e.id = p_especie) END
$function$;

revoke all on function public.fn_vende_por_arroba(text), public.fn_rendimento_carcaca(uuid, text, uuid) from public, anon;
grant execute on function public.fn_vende_por_arroba(text), public.fn_rendimento_carcaca(uuid, text, uuid) to authenticated, service_role;

create or replace view public.vw_frota_fretes with (security_invoker = true) as
 SELECT f.id,
    f.tenant_id,
    f.fazenda_id,
    f.tipo,
    f.data,
    f.origem,
    f.destino,
    f.lote_id,
    l.nome AS lote_nome,
    f.cabecas,
    f.peso_kg,
    f.maquina_id,
    m.nome AS maquina_nome,
    f.uso,
    f.operador,
    f.transportadora_id,
    COALESCE(NULLIF(btrim(t.fantasia), ''::text), t.nome) AS transportadora_nome,
    f.valor_terceiro,
    COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric) AS custo_proprio,
    f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric)) AS custo_total,
    f.cliente_id,
    COALESCE(NULLIF(btrim(c.fantasia), ''::text), c.nome) AS cliente_nome,
    f.valor_cobrado,
        CASE
            WHEN f.tipo = 'PRESTACAO'::text THEN f.valor_cobrado - (f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric)))
            ELSE NULL::numeric
        END AS margem,
        CASE
            WHEN f.cabecas > 0 THEN round((f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric))) / f.cabecas::numeric, 2)
            ELSE NULL::numeric
        END AS custo_por_cabeca,
    f.conta_pagar_id,
    f.conta_receber_id,
    f.apontamento_id,
    f.observacao,
    f.created_at,
    f.compra_id,
    f.romaneio_id,
    f.gta_numero,
    f.documento,
    f.km,
    f.base_cobranca,
    f.valor_unitario,
        CASE
            WHEN f.compra_id IS NOT NULL THEN ('Compra de '::text || to_char(cg.data_compra::timestamp with time zone, 'DD/MM/YYYY'::text)) || COALESCE(' · NF '::text || NULLIF(btrim(cg.nota_fiscal), ''::text), ''::text)
            WHEN f.romaneio_id IS NOT NULL THEN 'Romaneio '::text || ro.codigo
            ELSE NULL::text
        END AS origem_documento,
        CASE
            WHEN sp.vende_por_arroba AND COALESCE(ro.peso_carcaca_kg, f.peso_kg * sp.rendimento_padrao_pct / 100.0, 0::numeric) > 0::numeric THEN round((f.valor_terceiro + (COALESCE(a.custo_total, 0::numeric) + COALESCE(a.custo_operador, 0::numeric))) / (COALESCE(ro.peso_carcaca_kg, f.peso_kg * sp.rendimento_padrao_pct / 100.0) / 15.0), 2)
            ELSE NULL::numeric
        END AS custo_por_arroba,
    a.horas_operador,
    sp.id AS especie_id
   FROM frota_fretes f
     LEFT JOIN frota_apontamentos a ON a.id = f.apontamento_id
     LEFT JOIN maquinas m ON m.id = f.maquina_id
     LEFT JOIN lotes l ON l.id = f.lote_id
     LEFT JOIN parceiros t ON t.id = f.transportadora_id
     LEFT JOIN parceiros c ON c.id = f.cliente_id
     LEFT JOIN lotes_compra cg ON cg.id = f.compra_id
     LEFT JOIN romaneios ro ON ro.id = f.romaneio_id
     LEFT JOIN especies sp ON sp.id = COALESCE(ro.especie_id, l.especie_id, 'bovino'::text);

CREATE OR REPLACE FUNCTION public.financeiro_dre_economico(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;

    -- depreciação: só sem filtro de centro de custo
    IF v_cc IS NULL THEN
        RETURN QUERY
        SELECT 'DEPRECIACAO'::text, 'Depreciação de máquinas (pelo uso ou pelo tempo, o que for maior)'::text, d.mes,
               -- período que corta o mês leva só a parte dos dias
               round(sum(d.valor * GREATEST(LEAST(d.fim, p_fim) - GREATEST(d.ini, p_inicio) + 1, 0) / (d.fim - d.ini + 1)), 2),
               count(DISTINCT d.maquina_id)
          FROM public.fn_frota_depreciacao_mensal(v_t, p_fim) d
         WHERE d.valor > 0 AND d.fim >= p_inicio AND d.ini <= p_fim
           AND (p_fazenda IS NULL OR d.fazenda_id = p_fazenda)
         GROUP BY d.mes
        HAVING round(sum(d.valor * GREATEST(LEAST(d.fim, p_fim) - GREATEST(d.ini, p_inicio) + 1, 0) / (d.fim - d.ini + 1)), 2) <> 0;
    END IF;

    -- variação do valor do rebanho: só bovinos, porque as cotações são do boi e do bezerro
    IF v_cc IS NULL OR v_cc = 'bovinocultura' THEN
        -- MATERIALIZED em preco, base e val: sem isso o planejador embute as três e refaz a conta de cada animal
        -- (cotação, última pesagem, fazenda na data e rendimento) três vezes: no filtro, na soma e no corte final.
        RETURN QUERY
        WITH meses AS (
            SELECT gs::date AS m_ini,
                   LEAST((gs + interval '1 month - 1 day')::date, p_fim) AS m_fim,
                   GREATEST(gs::date, p_inicio) - 1 AS ref
              FROM generate_series(date_trunc('month', p_inicio::timestamp), date_trunc('month', p_fim::timestamp), interval '1 month') gs
        ), preco AS MATERIALIZED (
            SELECT mo.m_ini, mo.m_fim, mo.ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS p_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS p_ref,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.m_fim ORDER BY q.date DESC LIMIT 1) AS bz_fim,
                   (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= mo.ref ORDER BY q.date DESC LIMIT 1) AS bz_ref
              FROM meses mo
        ), base AS MATERIALIZED (
            SELECT pr.m_ini, a.id AS animal_id, (a.baixa_data IS NULL OR a.baixa_data > pr.m_fim) AS viva,
                   -- rendimento de carcaça configurável por fazenda (parâmetro rendimentoCarcaca; padrão 52%); @ = 15 kg de carcaça
                   public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52, fz.fazenda_id) / 100.0 / 15.0 AS k,
                   public.fn_pecuaria_parametro(v_t, 'rendimentoCarcaca', 40, 65, 52, fr.fazenda_id) / 100.0 / 15.0 AS k_ref, a.peso_inicial, a.valor_compra, COALESCE(a.data_entrada, a.created_at::date) AS entrada,
                   pr.m_fim, pr.ref, pr.p_fim, pr.p_ref, pr.bz_fim, pr.bz_ref,
                   -- categoria (mesma regra de utils/valorRebanho): vaca gorda com 12% de deságio; bezerro por cabeça
                   CASE WHEN lower(COALESCE(a.categoria, '')) ~ '^(vaca|matriz)' THEN 0.88 ELSE 1 END AS f_cat,
                   lower(COALESCE(a.categoria, '')) ~ '^bezerr' AS bezerro
              FROM preco pr
              JOIN public.animais a ON a.tenant_id = v_t AND a.deleted_at IS NULL AND a.status <> 'EXCLUIDO' AND a.especie_id = 'bovino'
               AND COALESCE(a.data_entrada, a.created_at::date) <= pr.m_fim
               AND (a.baixa_data > pr.m_fim OR (a.baixa_data IS NULL AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))
                    -- saiu neste mês e já tinha variação reconhecida nos anteriores
                    OR (a.baixa_data BETWEEN pr.ref + 1 AND pr.m_fim AND COALESCE(a.data_entrada, a.created_at::date) <= pr.ref))
              -- fazenda em que o animal estava no fim do mês (ou no dia da saída) e na referência
              CROSS JOIN LATERAL (SELECT COALESCE((SELECT h.fazenda_origem_id FROM public.historico_movimentacao_animal h
                        WHERE h.animal_id = a.id AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
                          AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > LEAST(pr.m_fim, COALESCE(a.baixa_data, pr.m_fim))
                        ORDER BY h.data_movimentacao, h.created_at LIMIT 1), a.fazenda_id) AS fazenda_id) fz
              CROSS JOIN LATERAL (SELECT COALESCE((SELECT h.fazenda_origem_id FROM public.historico_movimentacao_animal h
                        WHERE h.animal_id = a.id AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
                          AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > pr.ref
                        ORDER BY h.data_movimentacao, h.created_at LIMIT 1), a.fazenda_id) AS fazenda_id) fr
             WHERE pr.p_fim IS NOT NULL AND (p_fazenda IS NULL OR fz.fazenda_id = p_fazenda)
               -- CPC 29: matrizes e touros também são ativo biológico e variam o resultado
        ), val AS MATERIALIZED (
            SELECT b.m_ini, b.animal_id, b.viva,
                   CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_fim
                        ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.m_fim ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k * b.p_fim * b.f_cat
                   END AS v_fim,
                   CASE WHEN b.entrada <= b.ref THEN
                            CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN b.bz_ref
                                 ELSE COALESCE((SELECT p.peso FROM public.pesagens p WHERE p.animal_id = b.animal_id AND p.deleted_at IS NULL AND p.peso > 0
                                    AND p.data_pesagem <= b.ref ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1),
                                NULLIF(b.peso_inicial, 0)) * b.k_ref * b.p_ref * b.f_cat END
                        END AS v_ref,
                   CASE WHEN b.entrada > b.ref OR NOT b.viva THEN
                            COALESCE(NULLIF(b.valor_compra, 0),
                                     CASE WHEN b.bezerro AND b.bz_fim IS NOT NULL THEN (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'bezerro_ms_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                          ELSE NULLIF(b.peso_inicial, 0) * b.k * b.f_cat *
                                               (SELECT q.value FROM public.vw_mercado_cotacoes q WHERE q.indicator = 'boi_gordo_cepea' AND q.principal AND q.date <= b.entrada ORDER BY q.date DESC LIMIT 1)
                                     END)
                   END AS v_ent
              FROM base b
        )
        SELECT 'VAR_REBANHO'::text, 'Variação do valor do rebanho (a mercado, não realizada)'::text, v.m_ini,
               round(sum(CASE WHEN v.viva THEN v.v_fim - COALESCE(v.v_ref, v.v_ent) ELSE v.v_ent - v.v_ref END), 2), count(*)
          FROM val v
         WHERE CASE WHEN v.viva THEN v.v_fim - COALESCE(v.v_ref, v.v_ent) ELSE v.v_ent - v.v_ref END IS NOT NULL
         GROUP BY v.m_ini
        HAVING round(sum(CASE WHEN v.viva THEN v.v_fim - COALESCE(v.v_ref, v.v_ent) ELSE v.v_ent - v.v_ref END), 2) <> 0;
    END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.financeiro_projecao_vendas(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, fazenda_id uuid, data_prevista date, cabecas bigint, peso_atual_medio numeric, peso_projetado numeric, arrobas numeric, preco_arroba numeric, valor_previsto numeric, gmd_usado numeric, gmd_do_lote boolean, data_do_lote boolean, preco_fonte text, gmd_fonte text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH base AS (
        -- peso do boi gordo, rendimento e preço configurados na fazenda são do gado; outra espécie usa os números dela
        SELECT l.id, l.nome, l.especie_id AS esp, l.fazenda_id AS faz, l.data_fim_prevista,
               count(a.id) cab, avg(a.peso_atual) pm,
               l.gmd_alvo galvo,
               COALESCE(l.peso_alvo, CASE WHEN l.especie_id = 'bovino' THEN COALESCE(NULLIF(f.configuracoes->'pecuaria'->>'pesoBoiGordo', '')::numeric, f.peso_meta_abate, 500)
                                          ELSE sp.peso_terminado_kg END) meta,
               CASE WHEN l.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, COALESCE(f.rendimento_carcaca, 52), f.id)
                    ELSE sp.rendimento_padrao_pct END rend,
               CASE WHEN l.especie_id = 'bovino' THEN f.valor_arroba_venda END preco
          FROM public.lotes l
          JOIN public.fazendas f ON f.id = l.fazenda_id
          JOIN public.especies sp ON sp.id = l.especie_id AND sp.vende_por_arroba
          JOIN public.animais a ON a.lote_id = l.id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status) AND COALESCE(a.peso_atual, 0) > 0
         WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND (COALESCE(l.finalidade, '') ILIKE '%corte%' OR COALESCE(l.finalidade, '') ILIKE '%engorda%')
         GROUP BY f.id, sp.id, l.id, l.nome, l.fazenda_id, l.data_fim_prevista, l.gmd_alvo, l.peso_alvo, f.configuracoes, f.peso_meta_abate, f.rendimento_carcaca, f.valor_arroba_venda
    ), calc AS (
        SELECT b.*, COALESCE(rg.g, b.galvo, 0.8) AS gmd, (rg.g IS NOT NULL OR b.galvo IS NOT NULL) AS gmd_lote,
               CASE WHEN rg.g IS NOT NULL THEN 'real' WHEN b.galvo IS NOT NULL THEN 'alvo' ELSE 'padrao' END AS gmd_fonte,
               COALESCE(b.preco, cot.v) AS preco_final,
               CASE WHEN b.preco IS NOT NULL THEN 'fazenda' WHEN cot.v IS NOT NULL THEN 'mercado' END AS fonte,
               COALESCE(b.data_fim_prevista,
                             v_hoje + least(540, greatest(0, ceil((b.meta - b.pm) / NULLIF(COALESCE(rg.g, b.galvo, 0.8), 0))))::int) AS dt
          FROM base b
          LEFT JOIN LATERAL (SELECT g.gmd AS g FROM public.calculate_lotes_gmd(v_tenant, ARRAY[b.id]) g WHERE g.gmd IS NOT NULL AND g.gmd > 0) rg ON true
          LEFT JOIN LATERAL (SELECT q.value AS v FROM public.market_quotes q WHERE q.indicator = 'boi_gordo_cepea' AND b.esp = 'bovino' ORDER BY q.date DESC LIMIT 1) cot ON true
    )
    SELECT c.id, c.nome, c.faz, greatest(c.dt, v_hoje), c.cab, round(c.pm, 1),
           round(least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))), 1),
           round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15, 1),
           c.preco_final,
           CASE WHEN c.preco_final IS NOT NULL THEN round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15 * c.preco_final, 2) END,
           c.gmd, c.gmd_lote, (c.data_fim_prevista IS NOT NULL), c.fonte, c.gmd_fonte
      FROM calc c ORDER BY 4;
END $function$;

CREATE OR REPLACE FUNCTION public.fn_confinamento_fechamento(p_tenant uuid, p_id uuid, p_data_fim date, p_peso_final numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_c       public.confinamento%ROWTYPE;
    v_rend    numeric;
    v_esp     text;
    v_diaria  numeric := public.fn_pecuaria_parametro(p_tenant, 'diariaOperacionalConfinamento', 0, 500, 0);
    v_dof     int;
    v_gmd     numeric;
    v_vivos   int;
    v_entrada int;
    v_saida   int;
    v_mortes  int;
    v_arrobas numeric;
    v_dias    numeric;
    v_aq      numeric;
    v_nu      numeric;
    v_sa      numeric;
    v_ou      numeric;
    v_op      numeric;
    v_tem     boolean;
    v_custo   numeric;
    v_pode_fin boolean := (auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read'));
    cr        public.resultado_lote_calc;
    v_margem  numeric;
BEGIN
    SELECT * INTO v_c FROM public.confinamento WHERE id = p_id AND tenant_id = p_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    -- BOV-A-02: rendimento da fazenda do lote do curral (senão o da organização, senão 52).
    v_esp := COALESCE((SELECT l.especie_id FROM public.lotes l WHERE l.id = v_c.lote_id AND l.tenant_id = p_tenant), v_c.especie_id, 'bovino');
    v_rend := public.fn_rendimento_carcaca(p_tenant, v_esp, COALESCE((SELECT l.fazenda_id FROM public.lotes l WHERE l.id = v_c.lote_id AND l.tenant_id = p_tenant), v_c.fazenda_id));

    v_dof := GREATEST(1, p_data_fim - COALESCE(v_c.data_inicio, p_data_fim));
    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_gmd := round((p_peso_final - v_c.peso_entrada) / v_dof, 3);
        IF v_gmd > 5 THEN
            RAISE EXCEPTION 'GMD de % kg/dia é impossível (máximo 5). Confira o peso de entrada (%), o peso de saída (%) e as datas.',
                replace(v_gmd::text, '.', ','), v_c.peso_entrada, p_peso_final;
        END IF;
    END IF;

    IF v_c.lote_id IS NULL THEN
        v_vivos := 0; v_mortes := 0; v_saida := 0;
    ELSE
        -- BOV-A-06: conta quem está no lote e quem já saiu por romaneio/venda dentro deste ciclo
        SELECT count(*) FILTER (WHERE (a.lote_id = v_c.lote_id AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))
                                   OR (upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO')
                                       AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = a.romaneio_id AND r.data < v_c.data_inicio))),
               count(*) FILTER (WHERE upper(coalesce(a.baixa_tipo, '')) = 'MORTE'
                                  AND (v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.baixa_data <= p_data_fim),
               count(*) FILTER (WHERE upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO'))
          INTO v_vivos, v_mortes, v_saida
          FROM public.animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
           -- CONF-02: quem saiu antes deste ciclo é de outro ciclo do mesmo lote
           AND (a.baixa_data IS NULL OR v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.status IS DISTINCT FROM 'A_CHEGAR';
    END IF;
    v_entrada := COALESCE(v_c.cabecas_entrada, v_saida + v_mortes);

    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL AND public.fn_vende_por_arroba(v_esp) THEN
        v_arrobas := round(v_vivos * (p_peso_final * v_rend / 100.0 - v_c.peso_entrada * (v_rend - 4) / 100.0) / 15.0, 3);
    END IF;

    -- Animal-dias: presença de cada animal no lote dentro do ciclo (vw_frota_estadias_lote).
    SELECT COALESCE(sum(GREATEST(LEAST(e.fim, p_data_fim) - GREATEST(e.ini, COALESCE(v_c.data_inicio, e.ini)), 0)), 0)
      INTO v_dias
      FROM public.vw_frota_estadias_lote e
     WHERE e.tenant_id = p_tenant AND e.lote_id = v_c.lote_id;

    -- Custo do ciclo: tudo que o lote consumiu entre a entrada e a saída (motor único), por natureza.
    -- Aquisição à parte (não entra no custo do ciclo, PCT-14). Sem nenhum lançamento: desconhecido (NULL), não R$ 0.
    IF v_c.lote_id IS NOT NULL THEN
        SELECT sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO'),
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO') AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente NOT IN ('AQUISICAO', 'NUTRICAO', 'SANIDADE', 'SANIDADE_SERVICO')
                                      AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               bool_or(l.componente <> 'AQUISICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim)
          INTO v_aq, v_nu, v_sa, v_ou, v_tem
          FROM public.vw_custo_animal_lancamentos l
          JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant
         WHERE l.tenant_id = p_tenant
           -- CONF-01: aquisição é do animal; o resto é do lote em que foi gasto (a data já está no FILTER)
           AND CASE WHEN l.componente = 'AQUISICAO'
                    THEN COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
                         AND (a.baixa_data IS NULL OR v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.status IS DISTINCT FROM 'A_CHEGAR'
                    ELSE l.lote_id = v_c.lote_id END;
    END IF;
    -- bezerro nascido entra com o custo de formação, como se fosse o preço de compra
    IF v_c.lote_id IS NOT NULL THEN
        SELECT CASE WHEN COALESCE(sum(f.valor), 0) > 0 THEN COALESCE(v_aq, 0) + sum(f.valor) ELSE v_aq END
          INTO v_aq
          FROM public.animais a
         CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
           AND (a.baixa_data IS NULL OR v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.status IS DISTINCT FROM 'A_CHEGAR'
           AND COALESCE(a.valor_compra, 0) <= 0
           AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
           AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant, 'diasDesmama', 90, 365, 205)::int) <= p_data_fim
                OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'));
    END IF;
    v_op := round(v_diaria * v_dias, 2);
    IF COALESCE(v_tem, false) OR v_op > 0 THEN
        v_custo := round(COALESCE(v_nu, 0) + COALESCE(v_sa, 0) + COALESCE(v_ou, 0) + v_op, 2);
    END IF;

    -- Receita e margem (só com permissão do Financeiro): lê o MESMO resultado do lote (resultado_lote).
    IF v_pode_fin AND v_c.lote_id IS NOT NULL THEN
        SELECT * INTO cr FROM public.fn_resultado_lotes_calc(p_tenant, ARRAY[v_c.lote_id],
               CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_c.fazenda_id END);
        IF cr.lote_id IS NOT NULL THEN
            v_margem := round(cr.receita - cr.custo_vendidos - cr.custo_perdas - v_op, 2);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'dof_real', v_dof,
        'gmd_realizado', v_gmd,
        'cabecas', v_vivos,
        'arrobas_produzidas', v_arrobas,
        'rendimento_pct', v_rend,
        'cabecas_entrada', v_entrada,
        'cabecas_saida', v_saida,
        'mortes', v_mortes,
        'mortalidade_pct', CASE WHEN v_entrada > 0 THEN round(v_mortes::numeric / v_entrada * 100, 2) END,
        'animal_dias', v_dias,
        'custo_aquisicao', round(v_aq, 2),
        'custo_nutricao', round(v_nu, 2),
        'custo_sanidade', round(v_sa, 2),
        'custo_operacional', CASE WHEN v_diaria > 0 THEN v_op END,
        'custo_outros', round(v_ou, 2),
        'custo_total_ciclo', v_custo,
        'custo_arroba', CASE WHEN v_custo IS NOT NULL AND v_arrobas > 0 THEN round(v_custo / v_arrobas, 2) END,
        'custo_cabeca_dia', CASE WHEN v_custo IS NOT NULL AND v_dias > 0 THEN round(v_custo / v_dias, 2) END,
        'diaria_operacional', v_diaria,
        'receita', CASE WHEN cr.lote_id IS NOT NULL THEN cr.receita END,
        'resultado_pendente_acerto', CASE WHEN cr.lote_id IS NOT NULL THEN (cr.vendidas = 0 OR cr.receita_estimada) END,
        'margem', v_margem,
        'margem_cabeca', CASE WHEN v_margem IS NOT NULL AND cr.vendidas > 0 THEN round(v_margem / cr.vendidas, 2) END
    );
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_resultado_lotes_das_linhas(p_tenant uuid, p_lote_ids uuid[], p_linhas public.custo_animal_linha[])
 RETURNS SETOF resultado_lote_calc
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_rc_org numeric := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52);
BEGIN
    -- BOV-A-02: rendimento da fazenda do lote (senão o da organização, senão 52). Entrada = rendimento - 4
    -- (DIFERENCA_RENDIMENTO_ENTRADA_PP em src/utils/zootecnia.ts).

    RETURN QUERY
    WITH base AS (
        -- Motor único: uma linha por animal (lote = COALESCE(lote_id, lote_saida_id)), com o custo por componente.
        SELECT r.animal_id, r.lote_id AS lid, r.aquisicao, r.nutricao, r.sanidade,
               r.reproducao + r.estoque + r.maquinario + r.frete + r.despesas AS outros,
               r.total, r.e_perda,
               upper(coalesce(r.status, '')) AS st,
               a.peso_inicial, a.peso_atual, a.valor_venda, a.romaneio_id,
               a.lote_id AS lote_atual, rx.acerto_em,
               -- rendimento configurado na fazenda é do gado; quem não vende por arroba fica sem rendimento e fora das @
               CASE WHEN NOT sp.vende_por_arroba THEN NULL WHEN a.especie_id = 'bovino' THEN COALESCE(fz.rc, v_rc_org) ELSE sp.rendimento_padrao_pct END AS rc
          FROM unnest(p_linhas) r
          JOIN public.animais a ON a.id = r.animal_id
          JOIN public.especies sp ON sp.id = a.especie_id
          LEFT JOIN public.romaneios rx ON rx.id = a.romaneio_id
          LEFT JOIN public.lotes lt ON lt.id = r.lote_id
          LEFT JOIN (SELECT f.id, public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, f.id) AS rc
                       FROM public.fazendas f WHERE f.tenant_id = p_tenant) fz ON fz.id = lt.fazenda_id
         WHERE r.lote_id = ANY (p_lote_ids) AND a.status IS DISTINCT FROM 'A_CHEGAR'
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
               sum(b.peso_inicial * (b.rc - 4) / 100.0 / 15.0)
                   FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_ent,
               sum(CASE
                       WHEN b.st IN ('VENDIDO', 'ABATIDO') THEN
                           CASE WHEN COALESCE(rm.carcaca, 0) > 0
                                THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                              THEN ra.peso_embarque / rm.peso_emb
                                                              ELSE 1.0 / NULLIF(rm.n, 0) END
                                ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                           END
                       ELSE COALESCE(NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                   END) FILTER (WHERE NOT b.e_perda AND b.peso_inicial > 0) AS a_sai,
               sum(CASE
                       WHEN COALESCE(rm.carcaca, 0) > 0
                            THEN rm.carcaca / 15.0 * CASE WHEN COALESCE(rm.peso_emb, 0) > 0 AND COALESCE(ra.peso_embarque, 0) > 0
                                                          THEN ra.peso_embarque / rm.peso_emb
                                                          ELSE 1.0 / NULLIF(rm.n, 0) END
                       ELSE COALESCE(NULLIF(ra.peso_embarque, 0), NULLIF(b.peso_atual, 0), b.peso_inicial, 0) * b.rc / 100.0 / 15.0
                   END) FILTER (WHERE b.st IN ('VENDIDO', 'ABATIDO')) AS a_vend
          FROM base b
          LEFT JOIN public.romaneios_animais ra ON ra.animal_id = b.animal_id AND ra.romaneio_id = b.romaneio_id
          LEFT JOIN rom rm ON rm.rid = b.romaneio_id
         WHERE b.rc IS NOT NULL
         GROUP BY b.lid
    ), est AS (
        SELECT e.lote_id AS lid, sum(GREATEST(e.fim - e.ini, 0))::numeric AS dias
          FROM public.vw_frota_estadias_lote e
         WHERE e.tenant_id = p_tenant AND e.lote_id = ANY (p_lote_ids)
         GROUP BY e.lote_id
    ), soma AS (
        SELECT b.lid,
               max(b.rc) AS rc,
               count(*)::int AS entraram,
               count(*) FILTER (WHERE b.lote_atual = b.lid AND b.st IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))::int AS atuais,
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
           s.rc
      FROM soma s
      LEFT JOIN arr ar ON ar.lid = s.lid
      LEFT JOIN est es ON es.lid = s.lid;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_romaneio_item_nota(p_romaneio_id uuid, p_valor numeric)
 RETURNS TABLE(quantidade numeric, unidade text, base_peso text, preco_unitario numeric, descricao text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT x.q, x.u,
           CASE x.u WHEN 'kg' THEN 'VIVO' WHEN '@' THEN 'CARCACA' ELSE NULL END,
           CASE WHEN x.u IN ('@', 'kg') AND COALESCE(r.preco_acerto, 0) > 0 THEN r.preco_acerto
                ELSE round(p_valor / GREATEST(COALESCE(r.animais_qtd, 1), 1), 2) END,
           'Animais - romaneio ' || r.codigo || ': ' || COALESCE(r.animais_qtd, 0) || ' cab.'
           || CASE WHEN x.u = '@'
                   THEN ', ' || round(r.peso_carcaca_kg) || ' kg de carcaça'
                        || COALESCE(', rendimento ' || round(r.rendimento_real_pct, 1) || '%', '')
                   WHEN x.u = 'kg'
                   THEN ', ' || round(r.peso_vivo_acerto_kg) || ' kg vivos'
                   ELSE '' END
      FROM public.romaneios r
     CROSS JOIN LATERAL (
        SELECT CASE
                 WHEN r.acerto_base IN ('CARCACA', 'ANIMAL', 'CATEGORIA') AND COALESCE(r.peso_carcaca_kg, 0) > 0 AND public.fn_vende_por_arroba(r.especie_id) THEN round(r.peso_carcaca_kg / 15, 3)
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN r.peso_vivo_acerto_kg
                 ELSE GREATEST(COALESCE(r.animais_qtd, 1), 1)::numeric END AS q,
               CASE
                 WHEN r.acerto_base IN ('CARCACA', 'ANIMAL', 'CATEGORIA') AND COALESCE(r.peso_carcaca_kg, 0) > 0 AND public.fn_vende_por_arroba(r.especie_id) THEN '@'
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                 ELSE 'cab' END AS u
     ) x
     WHERE r.id = p_romaneio_id
$function$;

CREATE OR REPLACE FUNCTION public.frota_frete_salvar(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_id uuid := NULLIF(p->>'id', '')::uuid;
    v_old public.frota_fretes%ROWTYPE;
    v_tipo text := upper(btrim(COALESCE(p->>'tipo', '')));
    v_data date := COALESCE(NULLIF(p->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_origem text := NULLIF(btrim(COALESCE(p->>'origem', '')), '');
    v_destino text := NULLIF(btrim(COALESCE(p->>'destino', '')), '');
    v_lote uuid := NULLIF(p->>'lote_id', '')::uuid;
    v_cabecas integer := NULLIF(p->>'cabecas', '')::integer;
    v_peso numeric := NULLIF(p->>'peso_kg', '')::numeric;
    v_maq uuid := NULLIF(p->>'maquina_id', '')::uuid;
    v_uso numeric := NULLIF(p->>'uso', '')::numeric;
    v_oper text := NULLIF(btrim(COALESCE(p->>'operador', '')), '');
    v_horas numeric := NULLIF(p->>'horas_operador', '')::numeric;
    v_transp uuid := NULLIF(p->>'transportadora_id', '')::uuid;
    v_terc numeric := COALESCE(NULLIF(p->>'valor_terceiro', '')::numeric, 0);
    v_venc_pag date := NULLIF(p->>'vencimento_pagar', '')::date;
    v_metodo text := NULLIF(btrim(COALESCE(p->>'metodo_pagamento', '')), '');
    v_cli uuid := NULLIF(p->>'cliente_id', '')::uuid;
    v_cobr numeric := COALESCE(NULLIF(p->>'valor_cobrado', '')::numeric, 0);
    v_venc_rec date := NULLIF(p->>'vencimento_receber', '')::date;
    v_obs text := NULLIF(btrim(COALESCE(p->>'observacao', '')), '');
    v_fazenda uuid;
    v_apont uuid;
    v_conta_pag uuid;
    v_conta_rec uuid;
    v_rotulo text;
    v_desc text;
    v_centro text;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    -- frete de VENDA é despesa da venda daquela carga: o apontamento do caminhão NÃO vai para o lote
    -- (senão o custo cairia nos animais que ficaram). O lote continua em frota_fretes.lote_id.
    v_lote_apont uuid;
    -- PCT-16: vínculo com a origem, documento e base de cobrança
    v_compra uuid := NULLIF(p->>'compra_id', '')::uuid;
    v_rom uuid := NULLIF(p->>'romaneio_id', '')::uuid;
    v_gta text := NULLIF(btrim(COALESCE(p->>'gta_numero', '')), '');
    v_doc text := NULLIF(btrim(COALESCE(p->>'documento', '')), '');
    v_km numeric := NULLIF(p->>'km', '')::numeric;
    v_base text := upper(COALESCE(NULLIF(btrim(p->>'base_cobranca'), ''), 'VIAGEM'));
    v_unit numeric := NULLIF(p->>'valor_unitario', '')::numeric;
    v_qtd numeric;
    v_banco uuid := NULLIF(p->>'conta_bancaria_id', '')::uuid;
    v_cp public.lotes_compra%ROWTYPE;
    v_rm public.romaneios%ROWTYPE;
    v_esp text;
BEGIN
    IF v_t IS NULL OR NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para lançar fretes.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('COMPRA', 'VENDA', 'INTERNO', 'PRESTACAO') THEN
        RAISE EXCEPTION 'Escolha o tipo do frete (compra, venda, interno ou prestação a terceiros).' USING ERRCODE = '22023';
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do frete (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_origem IS NULL OR v_destino IS NULL THEN
        RAISE EXCEPTION 'Informe a origem e o destino do frete.' USING ERRCODE = '22023';
    END IF;
    IF v_terc < 0 OR v_cobr < 0 THEN
        RAISE EXCEPTION 'Valores do frete não podem ser negativos.' USING ERRCODE = '22023';
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_old FROM public.frota_fretes WHERE id = v_id AND tenant_id = v_t FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Frete não encontrado.' USING ERRCODE = 'P0002';
        END IF;
        IF v_old.tipo <> v_tipo THEN
            RAISE EXCEPTION 'O frete não muda de tipo: exclua e lance de novo.' USING ERRCODE = '22023';
        END IF;
    END IF;

    -- PCT-16: compra / embarque de onde o frete nasceu
    IF v_compra IS NOT NULL THEN
        IF v_tipo <> 'COMPRA' THEN
            RAISE EXCEPTION 'Só o frete de compra de animais se liga a uma compra.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO v_cp FROM public.lotes_compra WHERE id = v_compra AND tenant_id = v_t;
        IF NOT FOUND THEN RAISE EXCEPTION 'Compra de animais inválida para este cliente.' USING ERRCODE = '23503'; END IF;
        v_lote := COALESCE(v_lote, v_cp.lote_destino_id);
        v_cabecas := COALESCE(v_cabecas, v_cp.quantidade_cabecas);
        v_gta := COALESCE(v_gta, v_cp.gta_numero, v_cp.gta);
    END IF;
    IF v_rom IS NOT NULL THEN
        IF v_tipo <> 'VENDA' THEN
            RAISE EXCEPTION 'Só o frete de venda de animais se liga a um romaneio de embarque.' USING ERRCODE = '22023';
        END IF;
        SELECT * INTO v_rm FROM public.romaneios WHERE id = v_rom AND tenant_id = v_t;
        IF NOT FOUND THEN RAISE EXCEPTION 'Romaneio inválido para este cliente.' USING ERRCODE = '23503'; END IF;
        v_cabecas := COALESCE(v_cabecas, NULLIF(v_rm.animais_qtd, 0));
        v_gta := COALESCE(v_gta, v_rm.gta_numero);
    END IF;
    -- base de cobrança: o total da transportadora é calculado no servidor
    IF v_base NOT IN ('VIAGEM', 'KM', 'CABECA', 'ARROBA') THEN
        RAISE EXCEPTION 'Escolha como a transportadora cobra: por viagem, km, cabeça ou arroba.' USING ERRCODE = '22023';
    END IF;
    IF v_base = 'ARROBA' THEN
        v_esp := COALESCE(v_rm.especie_id,
                          (SELECT a.especie_id FROM public.animais a WHERE a.tenant_id = v_t AND a.lote_compra_id = v_compra LIMIT 1),
                          (SELECT l.especie_id FROM public.lotes l WHERE l.id = v_lote AND l.tenant_id = v_t), 'bovino');
        IF NOT public.fn_vende_por_arroba(v_esp) THEN
            RAISE EXCEPTION 'Frete por arroba só vale para animais vendidos por arroba. Cobre por viagem, km ou cabeça.' USING ERRCODE = '22023';
        END IF;
    END IF;
    IF v_base <> 'VIAGEM' THEN
        v_qtd := CASE v_base WHEN 'KM' THEN v_km WHEN 'CABECA' THEN v_cabecas
                      ELSE v_peso * public.fn_rendimento_carcaca(v_t, v_esp, NULL) / 100.0 / 15.0 END;
        IF COALESCE(v_unit, 0) <= 0 OR COALESCE(v_qtd, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor unitário e %.', CASE v_base WHEN 'KM' THEN 'os km rodados' WHEN 'CABECA' THEN 'as cabeças transportadas'
                ELSE 'o peso da carga (as arrobas saem do peso vivo pelo rendimento de carcaça)' END USING ERRCODE = '22023';
        END IF;
        v_terc := round(v_unit * v_qtd, 2);
    ELSE
        v_unit := NULL;
    END IF;
    -- INT-13: o frete FOB da compra já está no valor dos animais e já gerou a conta da transportadora
    IF v_tipo = 'COMPRA' AND v_terc > 0 THEN
        IF v_compra IS NOT NULL THEN
            IF upper(COALESCE(v_cp.frete_por_conta, '')) = 'FOB' AND COALESCE(v_cp.valor_frete, 0) > 0 THEN
                RAISE EXCEPTION 'FRETE_JA_NA_COMPRA: o frete desta compra (R$ %) já está no custo de aquisição dos animais. Registre aqui só o caminhão próprio, sem valor de transportadora, ou zere o frete na compra.',
                    replace(to_char(v_cp.valor_frete, 'FM9999999990.00'), '.', ',') USING ERRCODE = '22023';
            END IF;
        ELSIF v_id IS NULL AND v_lote IS NOT NULL AND NOT COALESCE((p->>'confirma_outro_frete')::boolean, false)
              AND EXISTS (SELECT 1 FROM public.lotes_compra lc
                           WHERE lc.tenant_id = v_t AND lc.lote_destino_id = v_lote AND upper(COALESCE(lc.frete_por_conta, '')) = 'FOB'
                             AND COALESCE(lc.valor_frete, 0) > 0 AND abs(COALESCE(lc.data_chegada, lc.data_compra) - v_data) <= 30) THEN
            RAISE EXCEPTION 'FRETE_POSSIVEL_DUPLICADO: este lote tem compra recente com frete já lançado na compra. Confirme que este é outro frete.'
                USING ERRCODE = '22023';
        END IF;
    END IF;

    -- fonte de custo / receita por tipo
    IF v_maq IS NULL AND v_terc <= 0 THEN
        RAISE EXCEPTION 'Informe o custo do frete: caminhão próprio (máquina e uso) ou valor da transportadora.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NOT NULL AND COALESCE(v_uso, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o uso do caminhão (km ou horas) neste frete.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NULL AND v_uso IS NOT NULL THEN
        RAISE EXCEPTION 'Selecione o caminhão do uso informado.' USING ERRCODE = '22023';
    END IF;
    IF v_banco IS NOT NULL AND v_terc > 0 THEN
        v_venc_pag := v_data;   -- pago na hora: o título nasce e é baixado na mesma operação
    END IF;
    IF v_terc > 0 AND v_transp IS NULL AND v_venc_pag IS NOT NULL THEN
        RAISE EXCEPTION 'Informe a transportadora para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    IF v_tipo = 'PRESTACAO' THEN
        IF v_maq IS NULL THEN
            RAISE EXCEPTION 'Prestação de serviço usa caminhão próprio: selecione a máquina.' USING ERRCODE = '22023';
        END IF;
        IF v_cobr <= 0 OR v_cli IS NULL THEN
            RAISE EXCEPTION 'Informe o cliente e o valor cobrado pelo frete.' USING ERRCODE = '22023';
        END IF;
        v_lote := NULL;
    ELSE
        IF v_cobr > 0 OR v_cli IS NOT NULL THEN
            RAISE EXCEPTION 'Só a prestação de serviço a terceiros tem valor cobrado e cliente.' USING ERRCODE = '22023';
        END IF;
    END IF;
    IF v_lote IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = v_lote AND l.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Lote inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros x WHERE x.id = v_transp AND x.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Transportadora inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_maq IS NOT NULL THEN
        SELECT m.fazenda_id INTO v_fazenda FROM public.maquinas m WHERE m.id = v_maq AND m.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Caminhão inválido para este cliente.' USING ERRCODE = '23503';
        END IF;
    END IF;
    IF v_fazenda IS NULL AND v_lote IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda FROM public.lotes l WHERE l.id = v_lote;
    END IF;
    v_fazenda := COALESCE(v_fazenda, v_rm.fazenda_id, v_cp.fazenda_destino_id, v_cp.fazenda_id);

    v_lote_apont := CASE WHEN v_tipo = 'VENDA' THEN NULL ELSE v_lote END;

    v_rotulo := CASE v_tipo WHEN 'COMPRA' THEN 'compra de animais' WHEN 'VENDA' THEN 'venda de animais'
                            WHEN 'INTERNO' THEN 'interno' ELSE 'prestação a terceiros' END;
    v_desc := 'Frete (' || v_rotulo || '): ' || v_origem || ' → ' || v_destino;
    v_centro := 'Frota: frete';

    -- apontamento do caminhão próprio (custo congelado no dia, rateado por cabeça-dia)
    IF v_maq IS NOT NULL THEN
        IF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.frota_apontamentos a WHERE a.id = v_old.apontamento_id) THEN
            IF v_old.maquina_id IS DISTINCT FROM v_maq THEN
                PERFORM set_config('frota.frete_apagando', 'on', true);
                DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
                v_apont := NULL;
            ELSE
                UPDATE public.frota_apontamentos
                   SET data = v_data, uso = v_uso, atividade = v_desc, lote_id = v_lote_apont, operador = v_oper,
                       horas_operador = CASE WHEN p ? 'horas_operador' THEN v_horas ELSE horas_operador END
                 WHERE id = v_old.apontamento_id;
                v_apont := v_old.apontamento_id;
            END IF;
        END IF;
        IF v_apont IS NULL THEN
            INSERT INTO public.frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador, horas_operador, observacao)
            VALUES (v_t, v_maq, v_data, v_uso, v_desc, v_lote_apont, v_oper, v_horas, 'Gerado pelo frete')
            RETURNING id INTO v_apont;
        END IF;
    ELSIF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL THEN
        PERFORM set_config('frota.frete_apagando', 'on', true);
        DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
    END IF;

    -- conta a pagar da transportadora
    v_conta_pag := CASE WHEN v_id IS NOT NULL THEN v_old.conta_pagar_id END;
    IF v_terc > 0 AND v_venc_pag IS NOT NULL THEN
        v_conta_pag := public.fn_frota_titulo_grava(v_conta_pag, v_t, v_fazenda, v_transp, v_desc, v_terc, v_venc_pag,
                                                    v_metodo, public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro, v_doc, v_data, v_lote);
    ELSIF v_conta_pag IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(v_conta_pag, v_t, 'tirar o valor de transportadora deste frete');
        v_conta_pag := NULL;
    END IF;

    -- conta a receber (prestação a terceiros)
    v_conta_rec := CASE WHEN v_id IS NOT NULL THEN v_old.conta_receber_id END;
    IF v_tipo = 'PRESTACAO' AND v_venc_rec IS NOT NULL THEN
        v_conta_rec := public.fn_frota_recebivel_grava(v_conta_rec, v_t, v_fazenda, v_cli, v_desc, v_cobr, v_venc_rec,
                                                       public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro, v_doc, v_data);
    ELSIF v_conta_rec IS NOT NULL THEN
        PERFORM public.fn_frota_recebivel_remove(v_conta_rec, v_t, 'tirar a cobrança deste frete');
        v_conta_rec := NULL;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.frota_fretes (tenant_id, fazenda_id, tipo, data, origem, destino, lote_id, cabecas, peso_kg,
                                         maquina_id, uso, operador, apontamento_id, transportadora_id, valor_terceiro,
                                         conta_pagar_id, cliente_id, valor_cobrado, conta_receber_id, observacao,
                                         compra_id, romaneio_id, gta_numero, documento, km, base_cobranca, valor_unitario)
        VALUES (v_t, v_fazenda, v_tipo, v_data, v_origem, v_destino, v_lote, v_cabecas, v_peso,
                v_maq, v_uso, v_oper, v_apont, v_transp, v_terc,
                v_conta_pag, v_cli, v_cobr, v_conta_rec, v_obs,
                v_compra, v_rom, v_gta, v_doc, v_km, v_base, v_unit)
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.frota_fretes
           SET fazenda_id = v_fazenda, data = v_data, origem = v_origem, destino = v_destino, lote_id = v_lote,
               cabecas = v_cabecas, peso_kg = v_peso, maquina_id = v_maq, uso = v_uso, operador = v_oper,
               apontamento_id = v_apont, transportadora_id = v_transp, valor_terceiro = v_terc,
               conta_pagar_id = v_conta_pag, cliente_id = v_cli, valor_cobrado = v_cobr,
               conta_receber_id = v_conta_rec, observacao = v_obs,
               compra_id = v_compra, romaneio_id = v_rom, gta_numero = v_gta, documento = v_doc, km = v_km,
               base_cobranca = v_base, valor_unitario = v_unit
         WHERE id = v_id AND tenant_id = v_t;
    END IF;
    IF v_banco IS NOT NULL AND v_conta_pag IS NOT NULL THEN
        PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[v_conta_pag], v_banco, v_data, 0, 0);
    END IF;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_pfixo NUMERIC;
    v_sem BOOLEAN;
    v_result JSONB;
    v_linhas public.custo_animal_linha[];
    v_rc_org NUMERIC;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_pfixo := public.fn_pecuaria_parametro(v_auth_tenant, 'custoFixoCabDia', 0, 1000, 0);
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), v_pfixo, 0);
    v_sem := public.fn_pecuaria_parametro(v_auth_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    v_rc_org := public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52);

    -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
    -- Roda uma vez só; o custeio e o resultado dos lotes usam as mesmas linhas.
    SELECT array_agg(r::public.custo_animal_linha) INTO v_linhas
      FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r;

    WITH custo AS (
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id FROM unnest(v_linhas) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               -- BOV-A-02: rendimento da fazenda do animal (senão o da organização, senão 52)
               CASE WHEN a.especie_id = 'bovino' THEN COALESCE(fz.rc, v_rc_org) ELSE sp.rendimento_padrao_pct END AS rc,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               COALESCE(l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365), false) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - COALESCE(a.data_entrada, a.data_nascimento, a.created_at::date)), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          -- quem não vende por arroba fica fora do custeio da @
          JOIN public.especies sp ON sp.id = a.especie_id AND sp.vende_por_arroba
          LEFT JOIN public.lotes l ON l.id = a.lote_id
          LEFT JOIN (SELECT f.id, public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52, f.id) AS rc
                       FROM public.fazendas f WHERE f.tenant_id = v_auth_tenant) fz ON fz.id = a.fazenda_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, rc, (peso * rc / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    eng AS (
        -- BOV-A-03: o custo da @ em estoque é só do gado de engorda
        SELECT * FROM base WHERE engorda
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL AND ac.engorda)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
          FROM public.fn_resultado_lotes_das_linhas(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   v_linhas) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM eng), 0),
        'base_engorda',      true,
        'custo_cabeca_cria', (SELECT round(AVG(custo), 2) FROM base WHERE NOT engorda),
        'animais_cria',      (SELECT COUNT(*) FROM base WHERE NOT engorda),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM eng), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM eng), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM eng),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(COALESCE(ap.custo_total, 0) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0 END)
                                                          FROM public.frota_apontamentos ap
                                                          LEFT JOIN public.vw_frota_folha_rateada fr ON fr.tenant_id = ap.tenant_id
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round((CASE WHEN v_sem THEN ps ELSE pc END + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round((pc + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round((ps + ex) / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'cabeca_dias',       (SELECT round(cd, 0) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round((pc + ex) / cd, 2) END FROM rl),
        'animais_engorda',   (SELECT COUNT(*) FROM base WHERE engorda),
        'custo_fixo_cab_dia', v_fixo,
        'custos_extra_lotes', (SELECT round(ex, 2) FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    COALESCE((SELECT round(SUM(peso * rc) / NULLIF(SUM(peso), 0), 1) FROM eng), v_rend),
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_dashboard_custo_arroba_produzida(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 90)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje  date := (timezone('America/Sao_Paulo', now()))::date;
    v_dias  int  := LEAST(GREATEST(COALESCE(p_dias, 90), 1), 730);
    v_rc    numeric;
    v_fixo  numeric;
    v_res   jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;
    v_rc   := public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);
    v_fixo := public.fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0);

    WITH pares AS (
        -- mesmos pares de pesagem do get_dashboard_gmd
        SELECT p.animal_id,
               p.data_pesagem,
               a.fazenda_id, a.especie_id, sp.rendimento_padrao_pct,
               p.peso - LAG(p.peso) OVER w AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
          -- quem não vende por arroba fica fora do ganho e do custo
          JOIN public.especies sp ON sp.id = a.especie_id AND sp.vende_por_arroba
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ), validos AS (
        SELECT animal_id, data_pesagem, fazenda_id, especie_id, rendimento_padrao_pct,
               ganho * least(dias, data_pesagem - (v_hoje - v_dias)) / dias::numeric AS ganho,
               least(dias, data_pesagem - (v_hoje - v_dias)) AS dias
          FROM pares
         WHERE dias > 0 AND data_pesagem > v_hoje - v_dias AND data_pesagem <= v_hoje
           AND (ganho / dias::numeric) BETWEEN -5 AND 5
    ), tot AS (
        -- BOV-A-02: o ganho de cada animal vira @ pelo rendimento da fazenda dele
        SELECT sum(ganho) AS ganho_kg, sum(dias) AS animal_dias, count(DISTINCT animal_id) AS animais,
               sum(ganho * CASE WHEN v.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, v.fazenda_id)
                                ELSE v.rendimento_padrao_pct END) / 100.0 / 15.0 AS arrobas
          FROM validos v
    ), custos AS (
        -- custos do período dos animais com pesagem na janela (a compra do animal não é custo de produção)
        SELECT COALESCE(sum(l.valor), 0) AS valor
          FROM public.vw_custo_animal_lancamentos l
         WHERE l.animal_id IN (SELECT animal_id FROM validos)
           AND l.componente <> 'AQUISICAO'
           AND l.data > v_hoje - v_dias AND l.data <= v_hoje
    )
    SELECT jsonb_build_object(
        'janela_dias', v_dias,
        'animais_com_pesagem', t.animais,
        'animal_dias', COALESCE(t.animal_dias, 0),
        'ganho_kg', round(COALESCE(t.ganho_kg, 0), 1),
        'arrobas_produzidas', round(COALESCE(t.arrobas, 0), 3),
        'custos_periodo', round(c.valor, 2),
        'custo_fixo_periodo', round(v_fixo * COALESCE(t.animal_dias, 0), 2),
        'custo_arroba_produzida',
            CASE WHEN COALESCE(t.ganho_kg, 0) > 0
                 THEN round((c.valor + v_fixo * COALESCE(t.animal_dias, 0)) / NULLIF(t.arrobas, 0), 2) END,
        'rendimento_pct', COALESCE(round(t.arrobas * 15.0 * 100.0 / NULLIF(t.ganho_kg, 0), 1), v_rc)
    ) INTO v_res
    FROM tot t, custos c;

    RETURN v_res;
END
$function$;

CREATE OR REPLACE FUNCTION public.get_nutricao_indicadores_lote(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rend   numeric;
    v_ini    date;
    v_fim    date := (timezone('America/Sao_Paulo', now()))::date;
    v_lotes  jsonb;
    v_custo  numeric;
    v_ad     numeric;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;
    p_dias := LEAST(GREATEST(COALESCE(p_dias, 30), 1), 365);
    v_ini := v_fim - (p_dias - 1);

    -- BOV-A-02: cada lote usa o rendimento da própria fazenda (senão o da organização, senão 52).
    v_rend := public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    WITH base AS (
        SELECT n.lote_id,
               sum(n.valor_total_consumido) AS custo,
               count(DISTINCT (n.animal_id, n.data_consumo)) AS animal_dias
          FROM public.nutricao_animais n
         WHERE n.tenant_id = p_tenant_id AND n.lote_id IS NOT NULL
           AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
           AND n.data_consumo BETWEEN v_ini AND v_fim
         GROUP BY n.lote_id
    ), gmd AS (
        SELECT g.lote_id, g.gmd FROM public.calculate_lotes_gmd(p_tenant_id, (SELECT array_agg(lote_id) FROM base)) g
    ), calc AS (
        SELECT b.lote_id, l.nome, b.custo, b.animal_dias,
               round(b.custo / NULLIF(b.animal_dias, 0), 4) AS diaria,
               g.gmd,
               CASE WHEN g.gmd > 0 AND sp.vende_por_arroba
                    THEN round(g.gmd * CASE WHEN l.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, l.fazenda_id)
                                            ELSE sp.rendimento_padrao_pct END / 100 / 15, 6) END AS arrobas_dia
          FROM base b
          JOIN public.lotes l ON l.id = b.lote_id
          JOIN public.especies sp ON sp.id = l.especie_id
          LEFT JOIN gmd g ON g.lote_id = b.lote_id
    )
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'lote_id', c.lote_id, 'nome', c.nome,
               'custo_nutricao', round(c.custo, 2), 'animal_dias', c.animal_dias, 'diaria', c.diaria,
               'gmd', c.gmd, 'arrobas_produzidas_dia', c.arrobas_dia,
               'custo_arroba_produzida', CASE WHEN c.arrobas_dia > 0 THEN round(c.diaria / c.arrobas_dia, 2) END)
               ORDER BY c.nome), '[]'::jsonb),
           COALESCE(sum(c.custo), 0), COALESCE(sum(c.animal_dias), 0)
      INTO v_lotes, v_custo, v_ad
      FROM calc c;

    RETURN jsonb_build_object(
        'dias', p_dias, 'data_ini', v_ini, 'data_fim', v_fim, 'rendimento_pct', v_rend,
        'lotes', v_lotes,
        'diaria_media', CASE WHEN v_ad > 0 THEN round(v_custo / v_ad, 4) END,
        'custo_total', round(v_custo, 2), 'animal_dias', v_ad);
END;
$function$;

CREATE OR REPLACE FUNCTION public.mercado_ponto_equilibrio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_lote_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_custo_fixo_dia numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rend   numeric := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_preco  jsonb; v_cust jsonb; v_res jsonb; v_pesos jsonb;
    v_oper   numeric := 0;
    v_desp   numeric; v_frete numeric; v_fazenda_lote uuid;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_gmd    numeric;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    IF p_lote_id IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda_lote FROM lotes l
         WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        p_fazenda_id := COALESCE(v_fazenda_lote, p_fazenda_id);      -- a praça é a da fazenda do lote
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_preco := fn_preco_boi_praca(p_tenant_id, p_fazenda_id);
    v_cust  := get_dashboard_custeio(p_tenant_id, p_fazenda_id, v_rend, (v_preco->>'valor')::numeric,
                                     GREATEST(COALESCE(p_custo_fixo_dia, 0), 0), p_lote_id);

    IF p_lote_id IS NOT NULL THEN
        v_res := resultado_lote(p_lote_id);
        -- diária do confinamento é custo do lote (fora dos animais): entra a parte de quem ainda está nele
        v_oper := COALESCE((v_res->>'custo_operacional_confinamento')::numeric, 0)
                  * COALESCE((v_res->>'cabecas_atuais')::numeric, 0)
                  / NULLIF(COALESCE((v_res->>'cabecas_atuais')::numeric, 0) + COALESCE((v_res->>'vendidas')::numeric, 0), 0);
    END IF;

    SELECT jsonb_build_object(
               'peso_medio', round(avg(p.peso), 1),
               'data_peso_mais_antiga', min(p.ultima),
               'data_peso_mais_recente', max(p.ultima),
               'animais_sem_pesagem', count(*) FILTER (WHERE p.ultima IS NULL))
      INTO v_pesos
      FROM (SELECT COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0)) AS peso,
                   (SELECT max(w.data_pesagem) FROM pesagens w WHERE w.animal_id = a.id AND w.deleted_at IS NULL) AS ultima
              FROM animais a
              JOIN especies sp ON sp.id = a.especie_id AND sp.vende_por_arroba
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
               AND lower(COALESCE(a.categoria, '')) !~ '^touro'
               AND NOT (lower(COALESCE(a.categoria, '')) ~ '^(vaca|matriz)' AND COALESCE(a.finalidade, '') !~* 'corte|engorda|descarte')
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)) p;

    -- ganho de peso dos últimos 30 dias: mesma conta de calculate_herd_gmd, com recorte por lote
    SELECT round(sum(x.ganho) / NULLIF(sum(x.dias), 0)::numeric, 3) INTO v_gmd
      FROM (SELECT w.data_pesagem, w.peso - lag(w.peso) OVER o AS ganho, w.data_pesagem - lag(w.data_pesagem) OVER o AS dias
              FROM pesagens w
              JOIN animais a ON a.id = w.animal_id AND a.tenant_id = w.tenant_id AND a.deleted_at IS NULL
                            AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
              JOIN especies sp ON sp.id = a.especie_id AND sp.vende_por_arroba
             WHERE w.tenant_id = p_tenant_id AND w.deleted_at IS NULL
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR w.fazenda_id = p_fazenda_id)
            WINDOW o AS (PARTITION BY w.animal_id ORDER BY w.data_pesagem, w.created_at)) x
     WHERE x.dias > 0 AND x.data_pesagem > v_hoje - 30 AND x.data_pesagem <= v_hoje
       AND x.ganho / x.dias::numeric BETWEEN -5 AND 5;

    -- despesa de venda (contribuição sobre a comercialização, comissão e outras): parâmetro do cliente, padrão 1,5%
    v_desp := public.fn_pecuaria_parametro(p_tenant_id, 'despesaVendaPct', 0, 100, 1.5);

    -- frete de venda por @: só fretes com peso informado; o peso do frete é vivo
    SELECT round(sum(v.custo_total) / NULLIF(sum(v.peso_kg * v_rend / 100 / 15), 0), 2) INTO v_frete
      FROM vw_frota_fretes v
     WHERE v.tenant_id = p_tenant_id AND v.tipo = 'VENDA' AND public.fn_vende_por_arroba(v.especie_id) AND v.peso_kg > 0 AND v.custo_total > 0
       AND v.data >= public.fn_hoje() - 365
       AND (p_fazenda_id IS NULL OR v.fazenda_id = p_fazenda_id);

    RETURN v_cust || v_pesos || jsonb_build_object(
        'lote_id', p_lote_id,
        'lote_nome', v_res->>'lote_nome',
        'preco', v_preco,
        'custo_confinamento', round(COALESCE(v_oper, 0), 2),
        'gmd_30d', v_gmd,
        'custo_fixo_parametro', fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0),
        'despesa_venda_pct', v_desp,
        'frete_venda_arroba', v_frete);
END $function$;

CREATE OR REPLACE FUNCTION public.rebanho_indicadores(p_fazenda_id uuid, p_ini date, p_fim date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_tenant_efetivo();
    v_evo      jsonb;
    v_tot      jsonb;
    v_rend     numeric;
    v_area     numeric;
    v_dias     int;
    v_saldo_i  numeric;
    v_saldo_f  numeric;
    v_entradas numeric;
    v_mortes   numeric;
    v_vendas   numeric;
    v_abates   numeric;
    v_medio    numeric;
    v_mort_cat jsonb;
    v_anim     jsonb;
    v_ua_media numeric;
    v_ua_conf  numeric;
    v_tem_conf boolean;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
    END IF;
    /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
         SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada nesta organização.' USING ERRCODE = '42501';
    END IF;

    -- contagens por sexo x era (valida o período: data final não pode ser anterior à inicial)
    v_evo := public.fn_rebanho_evolucao_calc(v_tenant, p_fazenda_id, p_ini, p_fim);
    v_tot := v_evo->'totais';
    v_dias := (p_fim - p_ini) + 1;
    v_tem_conf := EXISTS (SELECT 1 FROM public.confinamento c WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL
                             AND c.data_inicio <= p_fim AND (c.data_fim IS NULL OR c.data_fim >= p_ini));

    -- BOV-A-02: cada animal entra com o rendimento da fazenda dele; na visão consolidada o percentual
    -- informado é a média ponderada pelo peso.
    v_rend := public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);

    SELECT coalesce(sum(p.area), 0) INTO v_area
      FROM public.pastos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);

    v_saldo_i  := (v_tot->>'saldo_inicial')::numeric;
    v_saldo_f  := (v_tot->>'saldo_final')::numeric;
    v_entradas := (v_tot->>'implantacao')::numeric + (v_tot->>'nascimentos')::numeric + (v_tot->>'compras')::numeric
                  + (v_tot->>'transferencias_entrada')::numeric + (v_tot->>'outras_entradas')::numeric;
    v_mortes   := (v_tot->>'mortes')::numeric;
    v_vendas   := (v_tot->>'vendas')::numeric;
    v_abates   := (v_tot->>'abates')::numeric;
    v_medio    := (v_saldo_i + v_saldo_f) / 2;

    -- mortalidade por sexo x era
    SELECT coalesce(jsonb_agg(jsonb_build_object(
               'sexo', l->>'sexo', 'era', l->>'era',
               'mortes', (l->>'mortes')::int,
               'base', b.base,
               'taxa_pct', CASE WHEN b.base > 0 THEN round((l->>'mortes')::numeric / b.base * 100, 2) END)
             ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
      INTO v_mort_cat
      FROM jsonb_array_elements(v_evo->'linhas') l
      CROSS JOIN LATERAL (SELECT ((l->>'saldo_inicial')::int + (l->>'implantacao')::int + (l->>'nascimentos')::int + (l->>'compras')::int
                                  + (l->>'transferencias_entrada')::int + (l->>'outras_entradas')::int
                                  + (l->>'mudanca_entrada')::int) AS base) b
     WHERE (l->>'mortes')::int > 0 OR b.base > 0;

    -- por animal: pesos, lotação, causas, idade e peso de quem saiu por venda/abate
    WITH an0 AS (
        SELECT a.id, a.data_nascimento, a.baixa_tipo, a.baixa_causa, upper(coalesce(a.status, '')) AS st,
               a.peso_atual, a.peso_inicial, a.baixa_peso_kg, COALESCE(a.lote_id, a.lote_saida_id) AS lote_id, a.fazenda_id, false AS veio_transf,
               COALESCE(a.baixa_data,
                        CASE WHEN upper(coalesce(a.status, '')) IN ('MORTO', 'ABATIDO', 'VENDIDO', 'DESCARTADO', 'EXTRAVIADO', 'TRANSFERIDO')
                             THEN (a.updated_at AT TIME ZONE 'America/Sao_Paulo')::date END) AS saida,
               COALESCE(CASE WHEN a.implantacao THEN COALESCE(a.implantacao_em, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) END,
                        a.data_entrada, lc.data_chegada, lc.data_compra,
                        CASE WHEN a.origem ILIKE 'nasc%' THEN a.data_nascimento END,
                        (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS entrada
          FROM public.animais a
          LEFT JOIN public.lotes_compra lc ON lc.id = a.lote_compra_id
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) NOT IN ('EXCLUIDO', 'A_CHEGAR')
    ),
    -- Por fazenda, cada permanência é um trecho (igual à evolução): o ganho fica na fazenda em que aconteceu
    tr AS (
        SELECT h.animal_id, (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d,
               h.fazenda_origem_id AS fo, h.fazenda_id AS fd,
               row_number() OVER (PARTITION BY h.animal_id ORDER BY h.data_movimentacao, h.created_at) AS n
          FROM public.historico_movimentacao_animal h
         WHERE h.tenant_id = v_tenant AND p_fazenda_id IS NOT NULL
           AND h.fazenda_origem_id IS NOT NULL AND h.fazenda_id IS NOT NULL AND h.fazenda_origem_id <> h.fazenda_id
    ),
    seg AS (
        SELECT b.id, b.data_nascimento,
               CASE WHEN t1.d IS NOT NULL THEN 'TRANSFERENCIA' ELSE b.baixa_tipo END AS baixa_tipo,
               CASE WHEN t1.d IS NULL THEN b.baixa_causa END AS baixa_causa,
               CASE WHEN t1.d IS NOT NULL THEN 'TRANSFERIDO' ELSE b.st END AS st,
               b.peso_atual, b.peso_inicial, CASE WHEN t1.d IS NULL THEN b.baixa_peso_kg END AS baixa_peso_kg, b.lote_id,
               COALESCE(t1.fo, b.fazenda_id) AS fazenda_id, false AS veio_transf, COALESCE(t1.d, b.saida) AS saida, b.entrada
          FROM an0 b LEFT JOIN tr t1 ON t1.animal_id = b.id AND t1.n = 1
        UNION ALL
        SELECT b.id, b.data_nascimento,
               CASE WHEN t2.d IS NOT NULL THEN 'TRANSFERENCIA' ELSE b.baixa_tipo END,
               CASE WHEN t2.d IS NULL THEN b.baixa_causa END,
               CASE WHEN t2.d IS NOT NULL THEN 'TRANSFERIDO' ELSE b.st END,
               b.peso_atual, b.peso_inicial, CASE WHEN t2.d IS NULL THEN b.baixa_peso_kg END, b.lote_id,
               t.fd, true, COALESCE(t2.d, b.saida), t.d
          FROM an0 b JOIN tr t ON t.animal_id = b.id LEFT JOIN tr t2 ON t2.animal_id = b.id AND t2.n = t.n + 1
    ),
    an AS (
        -- quem não vende por arroba fica sem rendimento: conta em peso e lotação, nunca nas @
        SELECT g.*, CASE WHEN NOT sp.vende_por_arroba THEN NULL
                         WHEN sp.id = 'bovino' THEN public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52, g.fazenda_id)
                         ELSE sp.rendimento_padrao_pct END AS rc
          FROM seg g
          JOIN public.animais ae ON ae.id = g.id
          JOIN public.especies sp ON sp.id = ae.especie_id
         WHERE p_fazenda_id IS NULL OR g.fazenda_id = p_fazenda_id
    ),
    -- mesma proteção da evolução: entrada nunca depois da saída
    an2 AS (
        SELECT an.*, LEAST(an.entrada, COALESCE(an.saida, an.entrada)) AS ini_c FROM an
    ),
    fin AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_fim
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_fim AND (x.saida IS NULL OR x.saida > p_fim)
    ),
    ini AS (
        SELECT x.id, x.rc,
               COALESCE(nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= p_ini - 1
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_inicial, 0), nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c <= p_ini - 1 AND (x.saida IS NULL OR x.saida > p_ini - 1)
    ),
    ent AS (
        SELECT x.id, x.rc,
               COALESCE(CASE WHEN x.veio_transf THEN (SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.ini_c
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1) END,
                        nullif(x.peso_inicial, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0
                                 ORDER BY p.data_pesagem ASC, p.created_at ASC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), 0) AS w
          FROM an2 x
         WHERE x.ini_c BETWEEN p_ini AND p_fim
    ),
    sai AS (
        SELECT x.id, x.rc, x.baixa_tipo, x.baixa_causa, x.data_nascimento, x.saida,
               -- REB-01: só é produção o que saiu vendido, abatido ou transferido; morte, roubo e doação são perda
               CASE WHEN nullif(x.baixa_tipo, '') IS NULL THEN x.st IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO')
                    ELSE x.baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO', 'TRANSFERENCIA') END AS produz,
               COALESCE(nullif(x.baixa_peso_kg, 0),
                        nullif((SELECT p.peso FROM public.pesagens p
                                 WHERE p.animal_id = x.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= x.saida
                                 ORDER BY p.data_pesagem DESC, p.created_at DESC LIMIT 1), 0),
                        nullif(x.peso_atual, 0), nullif(x.peso_inicial, 0), 0) AS w
          FROM an2 x
         WHERE x.saida BETWEEN p_ini AND p_fim
    ),
    meses AS (
        SELECT LEAST((date_trunc('month', m) + interval '1 month - 1 day')::date, p_fim) AS d
          FROM generate_series(date_trunc('month', p_ini)::date, p_fim, interval '1 month') m
    ),
    -- REB-06: em mês passado vale o peso e o lote que o animal tinha naquele dia, não os de hoje.
    -- Quem está em confinamento não ocupa pasto: fica fora da lotação por hectare
    ua AS (
        SELECT ms.d,
               coalesce(sum(x.peso_no_dia) FILTER (WHERE NOT x.confinado), 0) / 450.0 AS ua,
               coalesce(sum(x.peso_no_dia) FILTER (WHERE x.confinado), 0) / 450.0 AS ua_conf
          FROM meses ms
          LEFT JOIN LATERAL (
              SELECT COALESCE((SELECT p.peso FROM public.pesagens p
                                WHERE p.tenant_id = v_tenant AND p.animal_id = a2.id AND p.deleted_at IS NULL AND p.peso > 0 AND p.data_pesagem <= ms.d
                                ORDER BY p.data_pesagem DESC LIMIT 1),
                              nullif(a2.peso_inicial, 0), nullif(a2.peso_atual, 0), 0) AS peso_no_dia,
                     v_tem_conf AND EXISTS (
                         SELECT 1 FROM public.confinamento c
                          WHERE c.tenant_id = v_tenant AND c.deleted_at IS NULL AND c.lote_id = COALESCE(
                                (SELECT h.lote_destino_id FROM public.historico_movimentacao_animal h
                                  WHERE h.tenant_id = v_tenant AND h.animal_id = a2.id
                                    AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date <= ms.d
                                  ORDER BY h.data_movimentacao DESC, h.created_at DESC LIMIT 1),
                                (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                  WHERE h.tenant_id = v_tenant AND h.animal_id = a2.id
                                    AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date > ms.d
                                  ORDER BY h.data_movimentacao, h.created_at LIMIT 1),
                                a2.lote_id)
                            AND c.data_inicio <= ms.d AND (c.data_fim IS NULL OR c.data_fim >= ms.d)) AS confinado
                FROM an2 a2
               WHERE a2.ini_c <= ms.d AND (a2.saida IS NULL OR a2.saida > ms.d)
          ) x ON true
         GROUP BY ms.d
    ),
    com AS (
        SELECT * FROM sai WHERE baixa_tipo IN ('VENDA', 'ABATE', 'ABATE_INTERNO')
    )
    SELECT jsonb_build_object(
        'peso_final_kg',   (SELECT coalesce(sum(w), 0) FROM fin),
        'peso_inicial_kg', (SELECT coalesce(sum(w), 0) FROM ini),
        'peso_entradas_kg',(SELECT coalesce(sum(w), 0) FROM ent),
        'peso_saidas_kg',  (SELECT coalesce(sum(w), 0) FROM sai WHERE produz),
        'perda_morte_carcaca_kg', (SELECT coalesce(sum(w * rc), 0) / 100.0 FROM sai WHERE baixa_tipo = 'MORTE'),
        'perda_outras_carcaca_kg', (SELECT coalesce(sum(w * rc), 0) / 100.0 FROM sai WHERE NOT produz AND coalesce(baixa_tipo, '') <> 'MORTE'),
        'carcaca_kg',      (SELECT coalesce(sum(w * rc), 0) FROM fin) / 100.0 + (SELECT coalesce(sum(w * rc), 0) FROM sai WHERE produz) / 100.0
                           - (SELECT coalesce(sum(w * rc), 0) FROM ini) / 100.0 - (SELECT coalesce(sum(w * rc), 0) FROM ent) / 100.0,
        'rend_medio',      (SELECT round(sum(w * rc) / NULLIF(sum(w), 0), 1)
                              FROM (SELECT w, rc FROM fin UNION ALL SELECT w, rc FROM sai) r WHERE rc IS NOT NULL),
        'ua_media',        (SELECT avg(ua) FROM ua),
        'ua_conf_media',   (SELECT avg(ua_conf) FROM ua),
        'ua_meses',        (SELECT coalesce(jsonb_agg(jsonb_build_object('data', d, 'ua', round(ua, 3)) ORDER BY d), '[]'::jsonb) FROM ua),
        'causas',          (SELECT coalesce(jsonb_agg(jsonb_build_object('causa', c.causa, 'cabecas', c.n) ORDER BY c.n DESC, c.causa), '[]'::jsonb)
                              FROM (SELECT coalesce(nullif(btrim(s.baixa_causa), ''), 'Não informada') AS causa, count(*) AS n
                                      FROM sai s WHERE s.baixa_tipo = 'MORTE' GROUP BY 1) c),
        'com_cabecas',     (SELECT count(*) FROM com),
        'com_com_idade',   (SELECT count(*) FROM com WHERE data_nascimento IS NOT NULL),
        'com_idade_meses', (SELECT round(avg((saida - data_nascimento) / 30.4375), 1) FROM com WHERE data_nascimento IS NOT NULL),
        'com_peso_kg',     (SELECT round(avg(w), 1) FROM com WHERE w > 0)
    ) INTO v_anim;

    v_ua_media := (v_anim->>'ua_media')::numeric;
    v_ua_conf := (v_anim->>'ua_conf_media')::numeric;
    v_rend := COALESCE((v_anim->>'rend_medio')::numeric, v_rend);

    RETURN jsonb_build_object(
        'fazenda_id', p_fazenda_id, 'ini', p_ini, 'fim', p_fim, 'dias', v_dias,
        'rendimento_carcaca_pct', v_rend,
        'area_pastos_ha', v_area,
        'sem_data_saida', (v_evo->>'sem_data_saida')::int,
        'estoque', jsonb_build_object(
            'linhas', (SELECT coalesce(jsonb_agg(jsonb_build_object('sexo', l->>'sexo', 'era', l->>'era',
                                                                    'cabecas', (l->>'saldo_final')::int)
                                                 ORDER BY l->>'sexo', l->>'era'), '[]'::jsonb)
                         FROM jsonb_array_elements(v_evo->'linhas') l
                        WHERE (l->>'saldo_final')::int > 0),
            'total', v_saldo_f),
        'mortalidade', jsonb_build_object(
            'mortes', v_mortes,
            'base', v_saldo_i + v_entradas,
            'taxa_pct', CASE WHEN v_saldo_i + v_entradas > 0 THEN round(v_mortes / (v_saldo_i + v_entradas) * 100, 2) END,
            'por_categoria', v_mort_cat,
            'por_causa', v_anim->'causas'),
        'desfrute', jsonb_build_object(
            'vendas', v_vendas, 'abates', v_abates,
            'saldo_inicial', v_saldo_i, 'saldo_final', v_saldo_f,
            'rebanho_medio', v_medio,
            'taxa_pct', CASE WHEN v_medio > 0 THEN round((v_vendas + v_abates) / v_medio * 100, 2) END),
        'lotacao', jsonb_build_object(
            'ua_media', round(v_ua_media, 3),
            'ua_confinada_media', round(v_ua_conf, 3),
            'area_ha', v_area,
            'ua_por_ha', CASE WHEN v_area > 0 THEN round(v_ua_media / v_area, 4) END,
            'meses', v_anim->'ua_meses'),
        'arrobas', jsonb_build_object(
            'peso_final_kg', round((v_anim->>'peso_final_kg')::numeric, 1),
            'peso_saidas_kg', round((v_anim->>'peso_saidas_kg')::numeric, 1),
            'peso_inicial_kg', round((v_anim->>'peso_inicial_kg')::numeric, 1),
            'peso_entradas_kg', round((v_anim->>'peso_entradas_kg')::numeric, 1),
            'ganho_kg', round((v_anim->>'peso_final_kg')::numeric + (v_anim->>'peso_saidas_kg')::numeric
                              - (v_anim->>'peso_inicial_kg')::numeric - (v_anim->>'peso_entradas_kg')::numeric, 1),
            'total', round((v_anim->>'carcaca_kg')::numeric / 15, 2),
            'perdidas_morte', round((v_anim->>'perda_morte_carcaca_kg')::numeric / 15, 2),
            'perdidas_outras', round((v_anim->>'perda_outras_carcaca_kg')::numeric / 15, 2),
            'por_ha', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area, 3) END,
            'por_ha_ano', CASE WHEN v_area > 0 THEN round((v_anim->>'carcaca_kg')::numeric / 15 / v_area * 365.0 / v_dias, 3) END),
        'saidas_comerciais', jsonb_build_object(
            'cabecas', (v_anim->>'com_cabecas')::int,
            'cabecas_com_idade', (v_anim->>'com_com_idade')::int,
            'idade_media_meses', v_anim->'com_idade_meses',
            'peso_medio_kg', v_anim->'com_peso_kg')
    );
END
$function$;

CREATE OR REPLACE FUNCTION public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_rom           record;
    v_status_final  text;
    v_vivos         integer;
    v_peso_emb      numeric;
    v_todos_peso    boolean;
    v_base          text;
    v_data          date;
    v_venc          date;
    v_preco         numeric;
    v_carcaca       numeric;
    v_peso_vivo     numeric;
    v_bruto         numeric;
    v_bonus         numeric;
    v_desc          numeric;
    v_funrural      numeric;
    v_funrural_pct  numeric;
    v_liquido       numeric;
    v_rend          numeric;
    v_arrobas       numeric;
    v_por_arroba    boolean;
    v_obs           text;
    v_titulo        record;
    v_cliente       uuid;
    v_categoria     uuid;
    v_descricao     text;
    v_dif           numeric;
    v_ajuste        uuid;
    v_titulo_novo   boolean := false;
    -- PCT-18 (ROM-04 / VIVO-09)
    v_ajustes       jsonb;
    v_g_bonus       numeric;
    v_g_desc        numeric;
    v_own_bonus     numeric := 0;
    v_own_desc      numeric := 0;
    v_calc          jsonb := '[]'::jsonb;
    v_cat           record;
    v_n_cat         int;
    v_cab_inf       int;
    v_motivo_div    text;
    v_funrural_base numeric;
    v_base_cfg      text;
    v_base_esperada numeric;
    v_n_ani         int;
    r               record;
    v_contrato      uuid;
    v_dif_nota      numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_acerto IS NULL OR jsonb_typeof(p_acerto) <> 'object' THEN
        RAISE EXCEPTION 'Informe os dados do acerto.';
    END IF;

    SELECT * INTO v_rom
      FROM romaneios
     WHERE id = p_id AND tenant_id = v_auth_tenant
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'O acerto só pode ser lançado depois da chegada (romaneio Concluído). Status atual: %.', coalesce(v_rom.status, '—');
    END IF;
    IF v_rom.tipo_destino IS NULL OR v_rom.tipo_destino NOT IN ('ABATE', 'VENDA') THEN
        RAISE EXCEPTION 'Só romaneios de abate ou venda têm acerto (transferência entre fazendas não gera receita).';
    END IF;
    v_status_final := CASE v_rom.tipo_destino WHEN 'VENDA' THEN 'VENDIDO' ELSE 'ABATIDO' END;

    -- Animais que chegaram vivos (os mortos no transporte ficaram como MORTO) e o peso de embarque.
    SELECT count(*), coalesce(sum(coalesce(ra.peso_embarque, 0)), 0), coalesce(bool_and(coalesce(ra.peso_embarque, 0) > 0), false)
      INTO v_vivos, v_peso_emb, v_todos_peso
      FROM animais a
      LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_vivos = 0 THEN
        RAISE EXCEPTION 'Este romaneio não tem animais % para acertar.', lower(v_status_final);
    END IF;

    -- ── Dados informados ─────────────────────────────────────────────────────
    v_base := upper(btrim(coalesce(p_acerto->>'base', '')));
    IF v_base NOT IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR', 'CATEGORIA', 'ANIMAL') THEN
        RAISE EXCEPTION 'Forma de apuração inválida. Use carcaça do lote, por categoria, por animal, peso vivo, por cabeça ou valor fechado.';
    END IF;
    v_por_arroba := public.fn_vende_por_arroba(v_rom.especie_id);
    IF v_base IN ('CARCACA', 'CATEGORIA', 'ANIMAL') AND NOT v_por_arroba THEN
        RAISE EXCEPTION 'Estes animais não são vendidos por arroba. Faça o acerto por peso vivo, por cabeça ou por valor fechado.';
    END IF;

    v_data := coalesce(nullif(p_acerto->>'data_acerto', '')::date, v_hoje);
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data do acerto não pode ser futura.';
    END IF;
    IF v_rom.data_chegada IS NOT NULL AND v_data < v_rom.data_chegada THEN
        RAISE EXCEPTION 'A data do acerto não pode ser anterior à chegada (%).', to_char(v_rom.data_chegada, 'DD/MM/YYYY');
    END IF;

    v_venc := nullif(p_acerto->>'data_vencimento', '')::date;
    IF v_venc IS NOT NULL AND v_rom.data IS NOT NULL AND v_venc < v_rom.data THEN
        RAISE EXCEPTION 'O vencimento não pode ser anterior ao embarque (%).', to_char(v_rom.data, 'DD/MM/YYYY');
    END IF;

    v_preco        := nullif(p_acerto->>'preco', '')::numeric;
    v_carcaca      := nullif(p_acerto->>'peso_carcaca_kg', '')::numeric;
    v_peso_vivo    := nullif(p_acerto->>'peso_vivo_kg', '')::numeric;
    v_bonus        := coalesce(nullif(p_acerto->>'bonificacoes', '')::numeric, 0);
    v_desc         := coalesce(nullif(p_acerto->>'descontos', '')::numeric, 0);
    v_funrural     := coalesce(nullif(p_acerto->>'funrural', '')::numeric, 0);
    v_funrural_pct := nullif(p_acerto->>'funrural_pct', '')::numeric;
    v_obs          := nullif(btrim(coalesce(p_acerto->>'observacao', '')), '');

    IF v_bonus < 0 OR v_desc < 0 OR v_funrural < 0 THEN
        RAISE EXCEPTION 'Bonificações, descontos e Funrural não podem ser negativos.';
    END IF;
    IF v_funrural_pct IS NOT NULL AND (v_funrural_pct < 0 OR v_funrural_pct > 10) THEN
        RAISE EXCEPTION 'Percentual de Funrural/Senar inválido (0 a 10%%).';
    END IF;
    IF v_obs IS NOT NULL AND char_length(v_obs) > 500 THEN
        RAISE EXCEPTION 'A observação do acerto deve ter no máximo 500 caracteres.';
    END IF;
    -- PCT-18 (ROM-04): bonificações e descontos em linhas nomeadas; quando vierem, a soma delas vale no lugar dos totais.
    v_ajustes := p_acerto->'ajustes';
    IF v_ajustes IS NOT NULL AND jsonb_typeof(v_ajustes) = 'array' AND jsonb_array_length(v_ajustes) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric)
                    WHERE upper(coalesce(j.tipo, '')) NOT IN ('BONIFICACAO', 'DESCONTO')
                       OR coalesce(j.valor, 0) <= 0 OR nullif(btrim(coalesce(j.descricao, '')), '') IS NULL) THEN
            RAISE EXCEPTION 'Cada bonificação ou desconto precisa de descrição e valor maior que zero.';
        END IF;
        SELECT coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'BONIFICACAO'), 0),
               coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'DESCONTO'), 0)
          INTO v_bonus, v_desc
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        v_ajustes := NULL;
    END IF;
    v_g_bonus := v_bonus;
    v_g_desc  := v_desc;
    v_funrural_base := nullif(p_acerto->>'funrural_base', '')::numeric;
    v_cab_inf := nullif(p_acerto->>'cabecas_abatidas', '')::int;
    v_motivo_div := nullif(btrim(coalesce(p_acerto->>'divergencia_motivo', '')), '');


    -- VEN-02: contrato a termo que este embarque cumpre (o preço fixado é sugerido na tela; a nota herda o contrato).
    v_contrato := CASE WHEN p_acerto ? 'contrato_id' THEN nullif(p_acerto->>'contrato_id', '')::uuid ELSE v_rom.contrato_id END;
    IF v_contrato IS NOT NULL AND v_contrato IS DISTINCT FROM v_rom.contrato_id
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = v_contrato AND k.tenant_id = v_auth_tenant
                          AND k.cliente_id IS NOT NULL AND k.aprovacao = 'APROVADO' AND k.status = 'active') THEN
        RAISE EXCEPTION 'O contrato escolhido não está ativo e aprovado para venda.' USING ERRCODE = 'P0001';
    END IF;

    -- ── Valor bruto conforme a forma de apuração ─────────────────────────────
    IF v_base = 'CARCACA' THEN
        IF coalesce(v_carcaca, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de carcaça total do lote (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço da arroba no acerto.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_bruto   := round(v_arrobas * v_preco, 2);
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'Rendimento de % %% fora do plausível (35 a 70%%): peso de carcaça % kg para % kg embarcados. Informe o peso de carcaça TOTAL do lote, em kg.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
    ELSIF v_base = 'PESO_VIVO' THEN
        IF coalesce(v_peso_vivo, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso vivo total de balança (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por kg vivo.';
        END IF;
        IF v_peso_vivo > 1500 * v_vivos THEN
            RAISE EXCEPTION 'Peso vivo de % kg é incompatível com % animal(is).', round(v_peso_vivo), v_vivos;
        END IF;
        v_arrobas := CASE WHEN v_por_arroba THEN v_peso_vivo / 30 END;
        v_bruto   := round(v_peso_vivo * v_preco, 2);
        v_carcaca := NULL;
    ELSIF v_base = 'CABECA' THEN
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por cabeça.';
        END IF;
        v_bruto     := round(v_preco * v_vivos, 2);
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    ELSIF v_base = 'CATEGORIA' THEN
        IF p_acerto->'categorias' IS NULL OR jsonb_typeof(p_acerto->'categorias') <> 'array'
           OR jsonb_array_length(p_acerto->'categorias') = 0 THEN
            RAISE EXCEPTION 'Informe ao menos uma categoria no acerto (cabeças, kg de carcaça e preço da arroba).';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_n_cat := 0; v_cab_inf := 0;
        FOR v_cat IN SELECT btrim(c.categoria) AS categoria, c.cabecas, c.peso_carcaca_kg, c.preco_arroba
                       FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric)
        LOOP
            IF coalesce(v_cat.categoria, '') = '' OR coalesce(v_cat.cabecas, 0) <= 0
               OR coalesce(v_cat.peso_carcaca_kg, 0) <= 0 OR coalesce(v_cat.preco_arroba, 0) <= 0 THEN
                RAISE EXCEPTION 'Cada categoria precisa de nome, cabeças, kg de carcaça e preço da arroba maiores que zero.';
            END IF;
            v_bruto   := v_bruto + round(v_cat.peso_carcaca_kg / 15 * v_cat.preco_arroba, 2);
            v_carcaca := v_carcaca + v_cat.peso_carcaca_kg;
            v_cab_inf := v_cab_inf + v_cat.cabecas;
            v_n_cat   := v_n_cat + 1;
        END LOOP;
        IF (SELECT count(DISTINCT lower(btrim(c.categoria))) FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)) <> v_n_cat THEN
            RAISE EXCEPTION 'Há categoria repetida no acerto.';
        END IF;
        -- toda categoria do acerto existe entre os animais do romaneio e vice-versa
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                                         AND a.status = v_status_final
                                         AND lower(btrim(coalesce(a.categoria, 'Sem categoria'))) = lower(btrim(c.categoria)))) THEN
            RAISE EXCEPTION 'Há categoria no acerto que não existe entre os animais deste romaneio.';
        END IF;
        IF EXISTS (SELECT 1 FROM animais a
                    WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                      AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                                       WHERE lower(btrim(c.categoria)) = lower(btrim(coalesce(a.categoria, 'Sem categoria'))))) THEN
            RAISE EXCEPTION 'Há animal de categoria que ficou fora do acerto. Inclua todas as categorias do romaneio.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);   -- preço médio da arroba
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: rendimento de % %% fora do plausível (35 a 70%%): % kg de carcaça para % kg embarcados.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
        -- valor de cada animal = parte do valor da sua categoria, pelo peso de embarque
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'bruto', x.bruto, 'preco', x.preco)), '[]'::jsonb) INTO v_calc
          FROM (
            SELECT an.id, cats.preco,
                   round(cats.valor * CASE WHEN tot.sp > 0 THEN an.peso / tot.sp ELSE 1.0 / tot.n END, 2) AS bruto
              FROM (SELECT a.id, lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, coalesce(ra.peso_embarque, 0) AS peso
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final) an
              JOIN (SELECT lower(btrim(c.categoria)) AS cat, c.preco_arroba AS preco,
                           round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2) AS valor
                      FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, peso_carcaca_kg numeric, preco_arroba numeric)) cats
                ON cats.cat = an.cat
              JOIN (SELECT lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, count(*) AS n, sum(coalesce(ra.peso_embarque, 0)) AS sp
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                     GROUP BY 1) tot
                ON tot.cat = an.cat
          ) x;
    ELSIF v_base = 'ANIMAL' THEN
        IF p_acerto->'animais' IS NULL OR jsonb_typeof(p_acerto->'animais') <> 'array' THEN
            RAISE EXCEPTION 'Informe o peso de carcaça de cada animal.';
        END IF;
        SELECT count(*), count(DISTINCT j.animal_id) INTO v_n_ani, v_n_cat
          FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid);
        IF v_n_ani <> v_n_cat THEN
            RAISE EXCEPTION 'Há animal repetido na lista do acerto.';
        END IF;
        IF v_n_ani <> v_vivos THEN
            RAISE EXCEPTION 'A lista do acerto tem % animal(is), mas o romaneio tem % para acertar. Informe todos.', v_n_ani, v_vivos;
        END IF;
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.id = j.animal_id AND a.romaneio_id = p_id
                                         AND a.tenant_id = v_auth_tenant AND a.status = v_status_final)) THEN
            RAISE EXCEPTION 'Há animal na lista do acerto que não pertence a este romaneio.';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_own_bonus := 0; v_own_desc := 0;
        FOR r IN SELECT j.animal_id, j.peso_carcaca_kg AS kg, j.preco_arroba AS preco, coalesce(j.bonificacao, 0) AS bon,
                        coalesce(j.desconto, 0) AS des, coalesce(ra.peso_embarque, 0) AS pe, a.brinco,
                        jsonb_strip_nulls(jsonb_build_object('acabamento', nullif(btrim(coalesce(j.acabamento, '')), ''),
                                'denticao', nullif(btrim(coalesce(j.denticao, '')), ''),
                                'conformacao', nullif(btrim(coalesce(j.conformacao, '')), ''),
                                'observacao', nullif(btrim(coalesce(j.observacao, '')), ''),
                                'condenado_kg', nullif(greatest(j.condenado_kg, 0), 0),
                                'condenado_motivo', nullif(btrim(coalesce(j.condenado_motivo, '')), ''))) AS classif
                   FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid, peso_carcaca_kg numeric, preco_arroba numeric,
                            acabamento text, denticao text, conformacao text, observacao text, bonificacao numeric, desconto numeric,
                            condenado_kg numeric, condenado_motivo text)
                   JOIN animais a ON a.id = j.animal_id
                   LEFT JOIN romaneios_animais ra ON ra.animal_id = j.animal_id AND ra.romaneio_id = p_id
        LOOP
            IF coalesce(r.kg, 0) <= 0 OR coalesce(r.preco, 0) <= 0 OR r.bon < 0 OR r.des < 0 THEN
                RAISE EXCEPTION 'O animal % precisa de peso de carcaça e preço da arroba maiores que zero (bonificação e desconto não podem ser negativos).', r.brinco;
            END IF;
            IF r.pe > 0 AND (r.kg / r.pe * 100 < 35 OR r.kg / r.pe * 100 > 70) THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: animal %: % kg de carcaça para % kg embarcados dá % %% (aceito de 35 a 70%%).',
                    r.brinco, r.kg, r.pe, replace(round(r.kg / r.pe * 100, 1)::text, '.', ',');
            END IF;
            v_bruto     := v_bruto + round(r.kg / 15 * r.preco, 2);
            v_carcaca   := v_carcaca + r.kg;
            v_own_bonus := v_own_bonus + r.bon;
            v_own_desc  := v_own_desc + r.des;
            v_calc := v_calc || jsonb_build_object('id', r.animal_id, 'bruto', round(r.kg / 15 * r.preco, 2), 'preco', r.preco,
                        'kg', r.kg, 'bon', r.bon, 'des', r.des,
                        'rend', CASE WHEN r.pe > 0 THEN round(r.kg / r.pe * 100, 2) END, 'classif', r.classif);
        END LOOP;
        IF nullif(p_acerto->>'peso_carcaca_kg', '') IS NOT NULL
           AND abs((p_acerto->>'peso_carcaca_kg')::numeric - v_carcaca) > 0.5 THEN
            RAISE EXCEPTION 'CARCACA_SOMA: a soma dos animais (% kg) não bate com o peso de carcaça total informado (% kg).',
                v_carcaca, (p_acerto->>'peso_carcaca_kg')::numeric;
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);
        v_bonus   := v_bonus + v_own_bonus;
        v_desc    := v_desc + v_own_desc;
        v_cab_inf := v_n_ani;
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
        END IF;
        v_peso_vivo := NULL;
    ELSE
        v_bruto := nullif(p_acerto->>'valor_bruto', '')::numeric;
        IF coalesce(v_bruto, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor bruto do acerto.';
        END IF;
        v_bruto     := round(v_bruto, 2);
        v_preco     := NULL;
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    END IF;

    v_bonus    := round(v_bonus, 2);
    v_desc     := round(v_desc, 2);
    v_funrural := round(v_funrural, 2);
    v_liquido  := v_bruto + v_bonus - v_desc - v_funrural;
    IF v_liquido <= 0 THEN
        RAISE EXCEPTION 'O valor líquido do acerto precisa ser maior que zero (bruto % + bonificações % - descontos % - Funrural %).',
            v_bruto, v_bonus, v_desc, v_funrural;
    END IF;

    -- PCT-18 (ROM-04): divergência entre cabeças que chegaram e cabeças abatidas/informadas pelo frigorífico
    IF v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN
        IF v_motivo_div IS NULL OR char_length(v_motivo_div) < 5 THEN
            RAISE EXCEPTION 'DIVERGENCIA_CABECAS: o frigorífico informou % cabeça(s), mas % chegaram vivas. Explique a diferença (mínimo 5 letras).',
                v_cab_inf, v_vivos;
        END IF;
    ELSE
        v_motivo_div := NULL;
    END IF;

    -- PCT-18 (VIVO-09): base do Funrural/Senar explícita e conforme a Configuração fiscal
    IF v_funrural_base IS NOT NULL THEN
        SELECT c.funrural_venda_base INTO v_base_cfg FROM public.tenant_config_fiscal c WHERE c.tenant_id = v_auth_tenant;
        v_base_cfg := coalesce(v_base_cfg, 'BRUTO_BONIF');
        v_base_esperada := v_bruto
            + CASE WHEN v_base_cfg IN ('BRUTO_BONIF', 'BRUTO_BONIF_DESC') THEN v_bonus ELSE 0 END
            - CASE WHEN v_base_cfg = 'BRUTO_BONIF_DESC' THEN v_desc ELSE 0 END;
        IF abs(v_funrural_base - v_base_esperada) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: a base do Funrural informada (R$ %) não é a da Configuração fiscal (R$ %).',
                v_funrural_base, round(v_base_esperada, 2);
        END IF;
        IF v_funrural_pct IS NOT NULL AND abs(v_funrural - round(v_funrural_base * v_funrural_pct / 100, 2)) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: o Funrural (R$ %) não confere com % %% sobre a base de R$ %.',
                v_funrural, v_funrural_pct, v_funrural_base;
        END IF;
    END IF;

    -- ── Conta a receber ──────────────────────────────────────────────────────
    v_descricao := 'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        || ' (' || CASE v_rom.tipo_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
        || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
        || ' - ' || v_vivos || ' cab. (acerto de ' || to_char(v_data, 'DD/MM/YYYY') || ')';

    SELECT * INTO v_titulo
      FROM contas_receber
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
     ORDER BY created_at
     LIMIT 1
       FOR UPDATE;

    IF FOUND THEN
        IF upper(coalesce(v_titulo.status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'A conta a receber deste romaneio já foi baixada (status %). Estorne o recebimento no Financeiro antes de lançar ou refazer o acerto.',
                coalesce(v_titulo.status, '—');
        END IF;
        -- FIN-08: refazer o acerto junta de novo as parcelas ainda abertas num só título (o parcelamento é reaplicado abaixo).
        IF EXISTS (SELECT 1 FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND id <> v_titulo.id) THEN
            IF EXISTS (SELECT 1 FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
                          AND (upper(coalesce(status, '')) <> 'PENDENTE' OR coalesce(valor_baixado, 0) > 0 OR coalesce(valor_pago, 0) > 0)) THEN
                RAISE EXCEPTION 'Uma parcela deste acerto já foi recebida. Estorne o recebimento no Financeiro antes de refazer o acerto.';
            END IF;
            PERFORM set_config('app.origem_titulo', '1', true);
            DELETE FROM contas_receber WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND id <> v_titulo.id;
            PERFORM set_config('app.origem_titulo', '', true);
        END IF;
        UPDATE contas_receber
           SET valor_total     = v_liquido,
               data_vencimento = coalesce(v_venc, data_vencimento),
               descricao       = v_descricao
         WHERE id = v_titulo.id;
        v_venc := coalesce(v_venc, v_titulo.data_vencimento);
    ELSE
        -- Romaneio concluído sem valor estimado (ou com o título apagado): o acerto cria o título.
        SELECT pa.id INTO v_cliente
          FROM parceiros pa
         WHERE pa.tenant_id = v_auth_tenant
           AND (
                 (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                  AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                      = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
              OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
           )
         ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
         LIMIT 1;

        SELECT c.id INTO v_categoria
          FROM categorias_sistema c
         WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
           AND lower(c.nome) IN ('venda de animais', 'receita operacional')
         ORDER BY (lower(c.nome) = 'venda de animais') DESC
         LIMIT 1;

        v_venc := coalesce(v_venc, v_data + 30);
        INSERT INTO contas_receber (
            tenant_id, fazenda_id, cliente_id, descricao, valor_total,
            data_vencimento, status, categoria_id, romaneio_id
        ) VALUES (
            v_auth_tenant, v_rom.fazenda_id, v_cliente, v_descricao, v_liquido,
            v_venc, 'PENDENTE', v_categoria, p_id
        );
        v_titulo_novo := true;
    END IF;

    -- PCT-15: lote, emissão, documento e parcela do título (também quando o acerto criou o título).
    PERFORM public.fn_romaneio_vincula_lote(p_id);
    -- FIN-08: entrada + N parcelas (opcional).
    PERFORM public.fn_romaneio_parcelar_titulo(p_id, v_auth_tenant, p_acerto->'parcelas', v_liquido, v_data);

    -- ── Valor de venda por animal ────────────────────────────────────────────
    -- Proporcional ao peso de embarque (animal mais pesado vale mais). Venda por cabeça, ou
    -- romaneio antigo sem peso por animal, divide igualmente.
IF v_base IN ('CATEGORIA', 'ANIMAL') THEN
        -- PCT-18 (ROM-04): cada animal vale o seu bruto (categoria ou carcaça individual) + a parte dos ajustes gerais.
        UPDATE animais a
           SET valor_venda = round(c.bruto * (v_bruto + v_g_bonus - v_g_desc - v_funrural) / v_bruto, 2)
                             + coalesce(c.bon, 0) - coalesce(c.des, 0)
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, bon numeric, des numeric)
         WHERE a.id = c.id AND a.tenant_id = v_auth_tenant;
    ELSE
    WITH base AS (
        SELECT a.id, coalesce(ra.peso_embarque, 0) AS peso
          FROM animais a
          LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
    )
    UPDATE animais a
       SET valor_venda = CASE
               WHEN v_base <> 'CABECA' AND v_todos_peso AND v_peso_emb > 0
                    THEN round(v_liquido * b.peso / v_peso_emb, 2)
               ELSE round(v_liquido / v_vivos, 2)
           END
      FROM base b
     WHERE a.id = b.id;
    END IF;

    -- Centavos do arredondamento vão para um animal (o de maior valor): a soma fecha com o título.
    SELECT v_liquido - coalesce(sum(a.valor_venda), 0) INTO v_dif
      FROM animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_dif <> 0 THEN
        SELECT a.id INTO v_ajuste
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
         ORDER BY a.valor_venda DESC, a.id
         LIMIT 1;
        UPDATE animais SET valor_venda = valor_venda + v_dif WHERE id = v_ajuste;
    END IF;

    -- PCT-18 (ROM-04): detalhe por animal, por categoria e as linhas de bonificação/desconto
    UPDATE romaneios_animais SET peso_carcaca_kg = NULL, rendimento_pct = NULL, preco_arroba = NULL, valor_bruto = NULL,
           bonificacao = NULL, desconto = NULL, classificacao = NULL
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        UPDATE romaneios_animais ra SET valor_bruto = c.bruto, preco_arroba = c.preco
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    ELSIF v_base = 'ANIMAL' THEN
        UPDATE romaneios_animais ra
           SET peso_carcaca_kg = c.kg, rendimento_pct = c.rend, preco_arroba = c.preco, valor_bruto = c.bruto,
               bonificacao = nullif(c.bon, 0), desconto = nullif(c.des, 0), classificacao = c.classif
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric, kg numeric, bon numeric, des numeric, rend numeric, classif jsonb)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    END IF;
    DELETE FROM romaneio_acerto_categorias WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    DELETE FROM romaneio_acerto_ajustes WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        INSERT INTO romaneio_acerto_categorias (tenant_id, romaneio_id, categoria, cabecas, peso_carcaca_kg, preco_arroba, valor)
        SELECT v_auth_tenant, p_id, btrim(c.categoria), c.cabecas, c.peso_carcaca_kg, c.preco_arroba,
               round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2)
          FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric);
    END IF;
    IF v_ajustes IS NOT NULL THEN
        INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor)
        SELECT v_auth_tenant, p_id, upper(j.tipo), btrim(j.descricao), round(j.valor, 2)
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        IF v_g_bonus > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'BONIFICACAO', 'Bonificações', v_g_bonus);
        END IF;
        IF v_g_desc > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'DESCONTO', 'Descontos', v_g_desc);
        END IF;
    END IF;

    -- ── Romaneio ─────────────────────────────────────────────────────────────
    UPDATE romaneios
       SET acerto_data         = v_data,
           acerto_base         = v_base,
           peso_carcaca_kg     = v_carcaca,
           peso_vivo_acerto_kg = v_peso_vivo,
           rendimento_real_pct = v_rend,
           preco_acerto        = v_preco,
           valor_bruto         = v_bruto,
           valor_bonificacoes  = v_bonus,
           valor_descontos     = v_desc,
           funrural_pct        = v_funrural_pct,
           valor_funrural      = v_funrural,
           valor_liquido       = v_liquido,
           funrural_base       = v_funrural_base,
           cabecas_abatidas    = v_cab_inf,
           divergencia_cabecas = CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END,
           divergencia_motivo  = v_motivo_div,
           acerto_vencimento   = v_venc,
           acerto_observacao   = v_obs,
           acerto_por          = auth.uid(),
           acerto_em           = now(),
           contrato_id         = v_contrato
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- A nota que saiu no embarque passa a cumprir o contrato; o volume entregue vem do acerto, não das cabeças da nota.
    IF v_contrato IS NOT NULL THEN
        UPDATE public.notas_saida SET contrato_id = v_contrato
         WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status IS DISTINCT FROM 'canceled' AND contrato_id IS DISTINCT FROM v_contrato;
        PERFORM public.fn_contrato_recalcular_entrega(v_contrato);
    END IF;
    IF v_rom.contrato_id IS NOT NULL AND v_rom.contrato_id IS DISTINCT FROM v_contrato THEN
        UPDATE public.notas_saida SET contrato_id = NULL
         WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND contrato_id = v_rom.contrato_id;
        PERFORM public.fn_contrato_recalcular_entrega(v_rom.contrato_id);
    END IF;

    -- ROM-05: nota emitida no embarque, pelo valor estimado: mostra quanto falta (ou sobra) para o acerto.
    v_dif_nota := public.fn_romaneio_nota_diferenca(p_id);

    RETURN jsonb_build_object(
        'valor_bruto', v_bruto,
        'valor_liquido', v_liquido,
        'valor_estimado', v_rom.valor_estimado,
        'arrobas', round(coalesce(v_arrobas, 0), 2),
        'rendimento_real_pct', v_rend,
        'animais', v_vivos,
        'vencimento', v_venc,
        'titulo_criado', v_titulo_novo,
        'base', v_base,
        'nota_diferenca', v_dif_nota,
        'divergencia_cabecas', CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.relatorio_vendas_por_comprador(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS TABLE(r_comprador text, r_romaneios bigint, r_cabecas bigint, r_kg_carcaca numeric, r_arrobas numeric, r_preco_medio_arroba numeric, r_rendimento_medio numeric, r_valor_bruto numeric, r_funrural numeric, r_valor_liquido numeric, r_prazo_medio_dias numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT (public.fn_pode_modulo('financeiro', 'read') OR public.fn_pode_modulo('comercial', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver vendas.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Informe o período.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT COALESCE(NULLIF(btrim(r.comprador), ''), 'Sem comprador'),
           count(*),
           COALESCE(sum(COALESCE(r.cabecas_abatidas, r.animais_qtd)), 0)::bigint,
           COALESCE(sum(r.peso_carcaca_kg), 0),
           round(COALESCE(sum(r.peso_carcaca_kg) FILTER (WHERE public.fn_vende_por_arroba(r.especie_id)), 0) / 15, 2),
           round(sum(r.valor_bruto) FILTER (WHERE public.fn_vende_por_arroba(r.especie_id))
                 / NULLIF(sum(r.peso_carcaca_kg) FILTER (WHERE public.fn_vende_por_arroba(r.especie_id)) / 15, 0), 2),
           round(sum(r.peso_carcaca_kg) / NULLIF(sum(r.peso_vivo_acerto_kg), 0) * 100, 2),
           COALESCE(sum(r.valor_bruto), 0),
           COALESCE(sum(r.valor_funrural), 0),
           COALESCE(sum(r.valor_liquido), 0),
           round(avg((r.acerto_vencimento - r.acerto_data)::numeric), 1)
      FROM public.romaneios r
     WHERE r.tenant_id = v_t AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
       AND r.acerto_data BETWEEN p_inicio AND p_fim AND COALESCE(r.status, '') NOT ILIKE 'cancel%'
     GROUP BY COALESCE(NULLIF(btrim(r.comprador), ''), 'Sem comprador')
     ORDER BY 8 DESC;
END
$function$;

CREATE OR REPLACE FUNCTION public.get_painel_executivo(p_tenant_id uuid, p_fazendas uuid[] DEFAULT NULL::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje    date := public.fn_hoje();
    v_minhas  uuid[] := auth_helpers.fazendas_do_usuario();
    v_todas   boolean;
    v_rebanho jsonb;
    v_serie   jsonb;
    v_lotes   jsonb;
    v_ecc     jsonb;
BEGIN
    IF auth.uid() IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;

    IF NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501';
    END IF;

    -- Fazendas: a lista pedida tem de caber na do usuário; sem lista, valem todas as que ele acessa.
    IF v_minhas IS NOT NULL THEN
        p_fazendas := coalesce(p_fazendas, v_minhas);
        IF NOT (p_fazendas <@ v_minhas) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
        END IF;
    END IF;
    v_todas := p_fazendas IS NULL;

    -- cabeças do mesmo jeito do cartão Rebanho (fn_no_rebanho); a expressão é a VACA_DE_CORTE de utils/valorRebanho.ts
    SELECT coalesce(jsonb_agg(to_jsonb(g)), '[]'::jsonb) INTO v_rebanho
      FROM (SELECT nullif(btrim(a.categoria), '') AS categoria,
                   coalesce(a.finalidade, '') ~* 'corte|engorda|descarte' AS corte,
                   a.especie_id,
                   count(*) AS cabecas,
                   count(*) FILTER (WHERE k.kg > 0) AS com_peso,
                   coalesce(sum(k.kg) FILTER (WHERE k.kg > 0), 0) AS peso_total
              FROM public.animais a
             CROSS JOIN LATERAL (SELECT coalesce(nullif(a.peso_atual, 0), a.peso_inicial, 0) AS kg) k
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status)
               AND (v_todas OR a.fazenda_id = ANY (p_fazendas))
             GROUP BY 1, 2, 3) g;

    WITH pes AS (
        SELECT p.id, p.animal_id, p.peso, p.data_pesagem AS dia, p.created_at, a.lote_id, a.sexo, a.categoria, a.especie_id
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND p.data_pesagem >= v_hoje - 150
           AND (v_todas OR p.fazenda_id = ANY (p_fazendas))
    ),
    ord AS (
        SELECT pes.*,
               pes.peso - lag(pes.peso) OVER w AS ganho,
               pes.dia - lag(pes.dia) OVER w AS dias,
               row_number() OVER (PARTITION BY pes.animal_id ORDER BY pes.dia DESC, pes.created_at DESC, pes.id DESC) AS ult
          FROM pes
        WINDOW w AS (PARTITION BY pes.animal_id ORDER BY pes.dia, pes.created_at, pes.id)
    ),
    validos AS (
        SELECT * FROM ord WHERE dias > 0 AND abs(ganho / dias::numeric) <= 5
    ),
    semanas AS (
        SELECT i, v_hoje - 7 * (11 - i) AS fim FROM generate_series(0, 11) i
    ),
    serie AS (
        SELECT s.i, s.fim,
               (SELECT round(sum(v.ganho) / sum(v.dias)::numeric, 3) FROM validos v WHERE v.dia BETWEEN s.fim - 6 AND s.fim) AS gmd,
               (SELECT count(DISTINCT v.animal_id) FROM validos v WHERE v.dia BETWEEN s.fim - 6 AND s.fim) AS animais,
               (SELECT avg(o.peso) FROM ord o WHERE o.peso > 0 AND o.dia BETWEEN s.fim - 6 AND s.fim) AS peso
          FROM semanas s
    ),
    ultimas AS (
        SELECT o.lote_id, count(*) AS pesados, sum(o.peso) AS soma_peso,
               count(*) FILTER (WHERE o.sexo = 'F') AS femeas,
               count(*) FILTER (WHERE EXISTS (SELECT 1 FROM public.especies_categorias ec
                                               WHERE ec.especie_id = o.especie_id AND ec.papel IN ('cria_macho', 'cria_femea', 'matriz', 'reprodutor')
                                                 AND o.categoria ~* ec.reconhece)) AS cria
          FROM ord o
         WHERE o.ult = 1 AND o.lote_id IS NOT NULL AND o.peso > 0 AND o.dia >= v_hoje - 90
         GROUP BY o.lote_id
    ),
    ganhos AS (
        SELECT v.lote_id, sum(v.ganho) AS ganho, sum(v.dias) AS dias
          FROM validos v
         WHERE v.dia > v_hoje - 30 AND v.dia <= v_hoje AND v.lote_id IS NOT NULL
         GROUP BY v.lote_id
    )
    SELECT (SELECT jsonb_agg(jsonb_build_object('fim', s.fim, 'gmd', s.gmd, 'peso', s.peso, 'animais', s.animais) ORDER BY s.i)
              FROM serie s),
           (SELECT coalesce(jsonb_agg(jsonb_build_object(
                      'lote_id', l.id, 'nome', l.nome, 'finalidade', l.finalidade, 'peso_alvo', l.peso_alvo,
                      'confinado', EXISTS (SELECT 1 FROM public.confinamento c
                                            WHERE c.lote_id = l.id AND c.tenant_id = p_tenant_id
                                              AND c.status = 'active' AND c.deleted_at IS NULL),
                      'pesados', u.pesados, 'soma_peso', u.soma_peso, 'femeas', u.femeas, 'cria', u.cria,
                      'ganho', coalesce(g.ganho, 0), 'dias_animal', coalesce(g.dias, 0))), '[]'::jsonb)
              FROM ultimas u
              JOIN public.lotes l ON l.id = u.lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
              LEFT JOIN ganhos g ON g.lote_id = u.lote_id)
      INTO v_serie, v_lotes;

    SELECT jsonb_build_object('avaliados', count(*), 'baixo', count(*) FILTER (WHERE x.ecc < 3)) INTO v_ecc
      FROM (SELECT DISTINCT ON (e.animal_id) e.ecc
              FROM public.eventos_reprodutivos e
              JOIN public.animais a ON a.id = e.animal_id AND a.deleted_at IS NULL
                                   AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
             WHERE e.tenant_id = p_tenant_id AND e.deleted_at IS NULL AND e.ecc IS NOT NULL
               AND (v_todas OR e.fazenda_id = ANY (p_fazendas))
             ORDER BY e.animal_id, e.data_evento DESC, e.id) x
     WHERE x.ecc > 0;

    RETURN jsonb_build_object('rebanho', v_rebanho, 'serie', v_serie, 'lotes', v_lotes, 'ecc', v_ecc);
END
$function$;

CREATE OR REPLACE FUNCTION public.trg_lotes_metas_possiveis()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_esp public.especies%ROWTYPE;
BEGIN
  -- faixas da espécie do lote (tabela especies; as mesmas de src/constants/especies.ts)
  SELECT * INTO v_esp FROM public.especies WHERE id = NEW.especie_id;
  IF TG_OP = 'INSERT' OR NEW.peso_alvo IS DISTINCT FROM OLD.peso_alvo OR NEW.peso_entrada IS DISTINCT FROM OLD.peso_entrada THEN
    IF COALESCE(NEW.peso_entrada, 0) < 0 OR COALESCE(NEW.peso_alvo, 0) < 0 THEN
      RAISE EXCEPTION 'O peso de entrada e o peso de saída do lote não podem ser negativos.' USING ERRCODE = '23514';
    END IF;
  END IF;
  -- Peso de saída abaixo do de entrada: vale para quem digita a meta. A compra que muda a média de entrada
  -- (função do servidor) não é recusada; a meta fica para a pessoa rever.
  IF (TG_OP = 'INSERT' OR NEW.peso_alvo IS DISTINCT FROM OLD.peso_alvo
      OR (NEW.peso_entrada IS DISTINCT FROM OLD.peso_entrada AND current_user IN ('authenticated', 'anon')))
     AND COALESCE(NEW.peso_entrada, 0) > 0 AND COALESCE(NEW.peso_alvo, 0) > 0 AND NEW.peso_alvo < NEW.peso_entrada THEN
    RAISE EXCEPTION 'O peso de saída do lote (% kg) não pode ser menor que o de entrada (% kg).',
      replace(NEW.peso_alvo::text, '.', ','), replace(NEW.peso_entrada::text, '.', ',') USING ERRCODE = '23514';
  END IF;
  IF (TG_OP = 'INSERT' OR NEW.gmd_alvo IS DISTINCT FROM OLD.gmd_alvo)
     AND COALESCE(NEW.gmd_alvo, 0) <> 0 AND NEW.gmd_alvo NOT BETWEEN v_esp.gmd_min_kg AND v_esp.gmd_max_kg THEN
    RAISE EXCEPTION 'A meta de ganho diário do lote precisa ficar entre % e % kg por dia.',
      replace(trim_scale(v_esp.gmd_min_kg)::text, '.', ','), replace(trim_scale(v_esp.gmd_max_kg)::text, '.', ',') USING ERRCODE = '23514';
  END IF;
  IF (TG_OP = 'INSERT' OR NEW.meta_rendimento_carcaca IS DISTINCT FROM OLD.meta_rendimento_carcaca)
     AND COALESCE(NEW.meta_rendimento_carcaca, 0) <> 0 AND NEW.meta_rendimento_carcaca NOT BETWEEN v_esp.rendimento_min_pct AND v_esp.rendimento_max_pct THEN
    RAISE EXCEPTION 'A meta de rendimento de carcaça precisa ficar entre % e %.',
      replace(trim_scale(v_esp.rendimento_min_pct)::text, '.', ',') || '%', replace(trim_scale(v_esp.rendimento_max_pct)::text, '.', ',') || '%' USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END
$function$;

-- Embarque: devolve também a espécie, para a tela saber quem é vendido por arroba. Coluna nova no retorno exige recriar.
drop function public.get_animais_embarque(uuid, uuid);
create function public.get_animais_embarque(p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS TABLE(id uuid, brinco text, raca text, sexo text, categoria text, status text, lote_id uuid, lote_nome text, peso_atual numeric, data_ultima_pesagem date, em_carencia boolean, liberacao date, especie_id text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
  PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
  END IF;
  IF NOT (public.fn_pode_modulo('bovinocultura_romaneios', 'read') OR public.fn_pode_modulo('bovinocultura_animais', 'read')) THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para ver os animais do embarque.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH car AS (
    SELECT c.animal_id, max(c.liberacao) AS liberacao
      FROM public.fn_animais_em_carencia_abate(p_tenant_id, (now() AT TIME ZONE 'America/Sao_Paulo')::date) c
     GROUP BY c.animal_id)
  SELECT a.id, a.brinco, a.raca, a.sexo::text, a.categoria::text, a.status, a.lote_id, l.nome::text,
         -- última pesagem; sem pesagem, o peso do cadastro; sem nenhum, 0 (o embarque pede para pesar)
         COALESCE(p.peso, NULLIF(a.peso_atual, 0), a.peso_inicial, 0)::numeric,
         p.data_pesagem, c.animal_id IS NOT NULL, c.liberacao, a.especie_id
    FROM public.animais a
    LEFT JOIN public.lotes l ON l.id = a.lote_id
    LEFT JOIN car c ON c.animal_id = a.id
    LEFT JOIN LATERAL (
      SELECT pe.peso, pe.data_pesagem FROM public.pesagens pe
       WHERE pe.tenant_id = a.tenant_id AND pe.animal_id = a.id AND pe.deleted_at IS NULL
       ORDER BY pe.data_pesagem DESC LIMIT 1) p ON true
   WHERE a.tenant_id = p_tenant_id AND a.fazenda_id = p_fazenda_id AND a.deleted_at IS NULL
     AND a.status = 'ATIVO' AND a.romaneio_id IS NULL
   ORDER BY a.brinco, a.id;
END $function$;
revoke all on function public.get_animais_embarque(uuid, uuid) from public, anon;
grant execute on function public.get_animais_embarque(uuid, uuid) to authenticated, service_role;

notify pgrst, 'reload schema';
