-- PNL-05: o Painel baixava todas as pesagens de 150 dias, todos os animais e todos os escores corporais para somar no
-- navegador, a cada 5 minutos. Esta função devolve os números já somados, numa chamada.
-- Quem decide o que mostrar (peso-alvo, lote que fecha, valor de mercado) continua sendo a tela: aqui só entram fatos.
-- Não devolve dinheiro: o valor a mercado é calculado na tela, só para quem lê o Financeiro.
CREATE OR REPLACE FUNCTION public.get_painel_executivo(p_tenant_id uuid, p_fazendas uuid[] DEFAULT NULL)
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
                   count(*) AS cabecas,
                   count(*) FILTER (WHERE k.kg > 0) AS com_peso,
                   coalesce(sum(k.kg) FILTER (WHERE k.kg > 0), 0) AS peso_total
              FROM public.animais a
             CROSS JOIN LATERAL (SELECT coalesce(nullif(a.peso_atual, 0), a.peso_inicial, 0) AS kg) k
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status)
               AND (v_todas OR a.fazenda_id = ANY (p_fazendas))
             GROUP BY 1, 2) g;

    WITH pes AS (
        SELECT p.id, p.animal_id, p.peso, p.data_pesagem AS dia, p.created_at, a.lote_id, a.sexo, a.categoria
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
               count(*) FILTER (WHERE o.categoria ~* '^(vaca|matriz|touro|bezerr)') AS cria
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

REVOKE ALL ON FUNCTION public.get_painel_executivo(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_painel_executivo(uuid, uuid[]) TO authenticated;
