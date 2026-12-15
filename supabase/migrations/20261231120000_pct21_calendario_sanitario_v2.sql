-- PCT-21 (parte 3/4) — Calendário sanitário v2 (SAN-06, D-08).
-- O sistema continua SEM calendário oficial: a obrigatoriedade varia por estado. Cada fazenda/veterinário cadastra o que vale
-- (a tela oferece 3 modelos de sugestão, inativos, para o veterinário revisar e ativar).
--  * "Feito" vale pelo animal: manejo do animal OU linha em sanidade_animais OU, só no legado sem linhas por animal, o lote.
--    O animal que mudou de lote continua como vacinado; o que entrou depois no lote não é dado como vacinado.
--  * O manejo casa com o item por: calendario_item_id → produto_id → texto (sem acento/caixa) no título ou no produto.
--  * Situações: FORA_DO_PRAZO (passou da idade máxima sem registro; sempre no topo), NUNCA, VENCIDA, A_VENCER.
--  * Mês de campanha sem intervalo: o vencimento é o dia 1 do próximo mês de campanha em que o animal ainda está na faixa.
--  * Inclui QUARENTENA; devolve lote (para agrupar) e a data de um manejo PENDENTE já agendado para o item.
-- Aplicar com: npx supabase db query --linked -f supabase/migrations/20261231120000_pct21_calendario_sanitario_v2.sql

CREATE OR REPLACE FUNCTION public.fn_sanidade_norm(p_texto text)
RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE SET search_path TO 'public' AS $$
    SELECT translate(lower(btrim(COALESCE(p_texto, ''))),
                     'áàâãäéèêëíìîïóòôõöúùûüç', 'aaaaaeeeeiiiiooooouuuuc');
$$;

DROP FUNCTION IF EXISTS public.sanidade_calendario_pendencias(integer);
CREATE OR REPLACE FUNCTION public.sanidade_calendario_pendencias(p_dias_aviso integer DEFAULT 30)
RETURNS TABLE (item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid,
               lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer,
               agendado_para date, bloqueia_embarque boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    p_dias_aviso := GREATEST(0, LEAST(COALESCE(p_dias_aviso, 30), 365));

    RETURN QUERY
    WITH base AS (
        SELECT c.id AS cid, c.nome, c.obrigatoria AS obrig, c.intervalo_dias, c.idade_min_meses, c.idade_max_meses,
               c.mes_campanha, c.bloqueia_embarque AS bloq,
               a.id AS aid, a.brinco AS br, a.lote_id AS lid, l.nome AS lnome, a.data_nascimento,
               CASE WHEN a.data_nascimento IS NULL THEN NULL
                    ELSE (extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                          + extract(month FROM age(v_hoje, a.data_nascimento)))::int END AS idade_m,
               (SELECT max(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
                   AND (s.animal_id = a.id
                        OR EXISTS (SELECT 1 FROM sanidade_animais sa WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                        OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                            AND NOT EXISTS (SELECT 1 FROM sanidade_animais sb WHERE sb.sanidade_id = s.id)))
                   AND (s.calendario_item_id = c.id
                        OR (c.produto_id IS NOT NULL AND s.produto_id = c.produto_id)
                        OR public.fn_sanidade_norm(s.titulo) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%'
                        OR public.fn_sanidade_norm(s.produto) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%')
               ) AS ultima,
               (SELECT min(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'PENDENTE'
                   AND s.calendario_item_id = c.id
                   AND (s.animal_id = a.id OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id))
               ) AS agendado
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
                        AND upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA')
                        AND auth_helpers.pode_fazenda(a.fazenda_id)
          LEFT JOIN lotes l ON l.id = a.lote_id
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
    ), calc AS (
        SELECT b.*,
               (b.idade_min_meses = 0 AND b.idade_max_meses IS NULL) AS sem_faixa,
               CASE
                 WHEN b.ultima IS NULL THEN NULL
                 WHEN b.intervalo_dias IS NOT NULL THEN b.ultima + b.intervalo_dias
                 WHEN b.mes_campanha IS NOT NULL THEN (
                     SELECT (m.d)::date
                       FROM generate_series(date_trunc('month', b.ultima)::date + interval '1 month',
                                            date_trunc('month', b.ultima)::date + interval '25 months',
                                            interval '1 month') AS m(d)
                      WHERE extract(month FROM m.d)::int = ANY (b.mes_campanha)
                        AND (b.idade_max_meses IS NULL
                             OR (b.data_nascimento IS NOT NULL
                                 AND (extract(year FROM age(m.d::date, b.data_nascimento)) * 12
                                      + extract(month FROM age(m.d::date, b.data_nascimento))) <= b.idade_max_meses))
                      ORDER BY m.d LIMIT 1)
               END AS venc
          FROM base b
    ), sit AS (
        SELECT k.*,
               CASE
                 WHEN k.ultima IS NULL THEN
                      CASE WHEN k.idade_max_meses IS NOT NULL AND k.idade_m IS NOT NULL AND k.idade_m > k.idade_max_meses
                                THEN 'FORA_DO_PRAZO'
                           WHEN k.sem_faixa OR (k.idade_m IS NOT NULL AND k.idade_m >= k.idade_min_meses) THEN 'NUNCA'
                           ELSE NULL END
                 WHEN k.venc IS NULL THEN NULL                 -- dose única já feita (ou sem campanha futura na faixa)
                 WHEN k.venc < v_hoje THEN 'VENCIDA'
                 WHEN k.venc <= v_hoje + p_dias_aviso THEN 'A_VENCER'
                 ELSE NULL END AS sit
          FROM calc k
    )
    SELECT s.cid, s.nome, s.obrig, s.aid, s.br, s.lid, s.lnome, s.ultima,
           CASE WHEN s.ultima IS NULL AND s.data_nascimento IS NOT NULL
                THEN (s.data_nascimento + make_interval(months => s.idade_min_meses))::date
                ELSE s.venc END,
           s.sit, s.idade_m, s.agendado, s.bloq
      FROM sit s
     WHERE s.sit IS NOT NULL
     ORDER BY (s.sit = 'FORA_DO_PRAZO') DESC, s.obrig DESC, s.sit, 9 NULLS LAST, s.br;
END $function$;

REVOKE ALL ON FUNCTION public.sanidade_calendario_pendencias(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_calendario_pendencias(integer) TO authenticated;

NOTIFY pgrst, 'reload schema';
