-- DRE econômico calcula cada animal uma vez, e sai um índice repetido da auditoria.
-- Aplicada em 25/12/2026 com o ok do dono, depois de 20270509150000 e ANTES de 20270509160000 (por isso o número entre
-- as duas). A 20270509160000 reescreve esta mesma função e confere a impressão digital dela: precisa ser refeita em cima
-- desta versão, levando junto os três MATERIALIZED (preco, base, val).
--
-- 1) DRE econômico (financeiro_dre_economico): a variação do valor do rebanho era calculada três vezes por animal e mês.
--    O plano de execução tinha 163 subconsultas por linha. Com as três etapas marcadas como MATERIALIZED cada conta é
--    feita uma vez. A regra não muda: só a ordem em que o banco executa.
--    Medido em 25/12/2026 no tenant de teste (508 animais), dentro de transação, com a função devolvida ao original no fim:
--      ano inteiro, uma fazenda ......... 848 ms -> 268 ms
--      ano inteiro, todas as fazendas ... 799 ms -> 229 ms
--      só bovinocultura ................. 826 ms -> 260 ms
--      dois meses ....................... 461 ms -> 123 ms
--    Resultado conferido linha a linha em cinco casos (17 linhas, soma 2.513.597,26): nenhuma diferença.
--
-- 2) Auditoria (audit_logs): idx_audit_logs_tenant_id é cópia exata de idx_audit_logs_tenant (os dois em tenant_id).
--    Índice repetido só custa: cada gravação auditada atualiza os dois. A listagem da auditoria já responde em 2 ms
--    (empresa pequena) a 62 ms (empresa com 18 mil registros, com as regras de acesso), então nenhum índice novo é criado.
--
-- O que NÃO entra aqui: get_dashboard_custeio. Medido, leva 69 ms com a conexão aquecida e 388 ms na primeira chamada de
-- cada conexão; a demora vista na tela era o banco sem memória, não a consulta.

do $guarda$
begin
  if md5(pg_get_functiondef('public.financeiro_dre_economico(date,date,uuid,text)'::regprocedure)) <> 'c749d09c62fce7547105216df7827364' then
    raise exception 'financeiro_dre_economico mudou desde a leitura de 25/12/2026; refaça esta migration em cima da definição viva';
  end if;
end $guarda$;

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

    -- variação do valor do rebanho (bovinocultura)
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
              JOIN public.animais a ON a.tenant_id = v_t AND a.deleted_at IS NULL AND a.status <> 'EXCLUIDO'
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

DROP INDEX IF EXISTS public.idx_audit_logs_tenant_id;
