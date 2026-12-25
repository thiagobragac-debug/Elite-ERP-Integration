-- Etapa 3, parte 4 das criações: as listas que o banco monta passam a aceitar a criação aberta na tela.
-- Sem p_especie a resposta é a mesma de antes. As definições são as vivas de 25/12/2026, com o filtro a mais.
do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.get_tratos_resumo(uuid,uuid,uuid,integer,text,date,date,uuid,integer)', '2946cb4c8fa90b6e73971975eeb6888c'),
    ('public.protocolos_resumo(uuid)', '2dcb7a334115d379850f4d2f04e9bcee'),
    ('public.sanidade_calendario_pendencias(integer)', '84e86c44d03b535e907ca19c17ea08da'),
    ('public.sanidade_listar_filtrado(uuid,uuid,text,boolean,text,text[],boolean,date,date,integer,date,integer,integer)', '14c6e8a86e1948216a9259ad79b10b0b')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

drop function public.get_tratos_resumo(uuid,uuid,uuid,integer,text,date,date,uuid,integer);
CREATE FUNCTION public.get_tratos_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dieta_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 200, p_busca text DEFAULT NULL::text, p_data_ini date DEFAULT NULL::date, p_data_fim date DEFAULT NULL::date, p_lote_id uuid DEFAULT NULL::uuid, p_offset integer DEFAULT 0, p_especie text DEFAULT NULL::text)
 RETURNS TABLE(trato_id uuid, created_at timestamp with time zone, data_consumo date, dieta_id uuid, dieta_nome text, lote_id uuid, lote_nome text, animal_id uuid, brinco text, raca text, deposito_id uuid, deposito_nome text, animais bigint, quantidade_kg numeric, valor_total numeric, numero_trato smallint, tratos_no_dia smallint, horario time without time zone, previsto_kg numeric, sobra_kg numeric, total_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_busca TEXT;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;
    v_busca := NULLIF(btrim(COALESCE(p_busca, '')), '');

    RETURN QUERY
    SELECT
        n.trato_id,
        n.created_at,
        n.data_consumo,
        n.dieta_id,
        d.nome,
        n.lote_id,
        l.nome,
        CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
        CASE WHEN n.lote_id IS NULL THEN a.brinco END,
        CASE WHEN n.lote_id IS NULL THEN a.raca END,
        n.deposito_id,
        dp.nome,
        COUNT(*)::BIGINT,
        COALESCE(SUM(n.quantidade_kg), 0),
        COALESCE(SUM(n.valor_total_consumido), 0),
        t.numero_trato,
        t.tratos_no_dia,
        t.horario,
        t.previsto_kg,
        t.sobra_kg,
        COUNT(*) OVER ()                       -- total de tratos do filtro (a janela roda depois do agrupamento)
    FROM nutricao_animais n
    LEFT JOIN tratos t     ON t.id = n.trato_id
    LEFT JOIN dietas d     ON d.id = n.dieta_id
    LEFT JOIN lotes l      ON l.id = n.lote_id
    LEFT JOIN animais a    ON a.id = n.animal_id
    LEFT JOIN depositos dp ON dp.id = n.deposito_id
    WHERE n.tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
      AND (p_especie IS NULL OR p_especie = COALESCE(a.especie_id, l.especie_id, n.especie_id, p_especie))
      AND (p_dieta_id IS NULL OR n.dieta_id = p_dieta_id)
      AND (p_lote_id IS NULL OR n.lote_id = p_lote_id)
      AND (p_data_ini IS NULL OR n.data_consumo >= p_data_ini)
      AND (p_data_fim IS NULL OR n.data_consumo <= p_data_fim)
      AND (v_busca IS NULL
           OR d.nome   ILIKE '%' || v_busca || '%'
           OR l.nome   ILIKE '%' || v_busca || '%'
           OR a.brinco ILIKE '%' || v_busca || '%')
    GROUP BY n.trato_id, n.created_at, n.data_consumo, n.dieta_id, d.nome, n.lote_id, l.nome,
             CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
             CASE WHEN n.lote_id IS NULL THEN a.brinco END,
             CASE WHEN n.lote_id IS NULL THEN a.raca END,
             n.deposito_id, dp.nome, t.id
    ORDER BY n.data_consumo DESC, n.created_at DESC, n.trato_id
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000)
    OFFSET GREATEST(COALESCE(p_offset, 0), 0);
END;
$function$;
revoke all on function public.get_tratos_resumo(uuid,uuid,uuid,integer,text,date,date,uuid,integer,text) from public, anon, authenticated;
grant execute on function public.get_tratos_resumo(uuid,uuid,uuid,integer,text,date,date,uuid,integer,text) to authenticated, service_role;

drop function public.protocolos_resumo(uuid);
CREATE FUNCTION public.protocolos_resumo(p_fazenda_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_por jsonb;
    v_insem int;
    v_prenhas int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH p AS (
        SELECT pr.id, pr.status
          FROM protocolos_reprodutivos pr
         WHERE pr.tenant_id = v_tenant AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id)
           AND auth_helpers.pode_fazenda(pr.fazenda_id)
           -- o protocolo é de uma espécie só; sem matriz ainda, aparece em todas as criações
           AND (p_especie IS NULL OR NOT EXISTS (SELECT 1 FROM protocolo_animais o WHERE o.protocolo_id = pr.id AND o.especie_id <> p_especie))
    ),
    cont AS (
        SELECT p.id,
               count(*) FILTER (WHERE COALESCE(pa.status, 'ativo') = 'ativo') AS ativos,
               count(pa.id) AS total
          FROM p LEFT JOIN protocolo_animais pa ON pa.protocolo_id = p.id
         GROUP BY p.id
    )
    SELECT COALESCE(jsonb_object_agg(cont.id::text, jsonb_build_object('ativos', cont.ativos, 'total', cont.total)), '{}'::jsonb)
      INTO v_por FROM cont;

    WITH ia AS (
        SELECT pe.protocolo_id, min(pe.ordem) AS ordem_ia
          FROM protocolo_etapas pe
          JOIN protocolos_reprodutivos pr ON pr.id = pe.protocolo_id
         WHERE pr.tenant_id = v_tenant AND pr.status <> 'cancelado'
           AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(pr.fazenda_id)
           AND (p_especie IS NULL OR NOT EXISTS (SELECT 1 FROM protocolo_animais o WHERE o.protocolo_id = pr.id AND o.especie_id <> p_especie))
           AND pe.tipo_acao = 'ia' AND pe.status = 'realizada'
         GROUP BY pe.protocolo_id
    ),
    ins AS (
        SELECT pa.id, pa.resultado_final
          FROM ia
          JOIN protocolo_animais pa ON pa.protocolo_id = ia.protocolo_id
          LEFT JOIN protocolo_etapas es ON es.id = pa.etapa_saida_id
         WHERE pa.status IS DISTINCT FROM 'excluido' OR (es.ordem IS NOT NULL AND es.ordem > ia.ordem_ia)
    )
    SELECT count(*), count(*) FILTER (WHERE resultado_final = 'Prenha') INTO v_insem, v_prenhas FROM ins;

    RETURN jsonb_build_object('por_protocolo', v_por, 'inseminadas', v_insem, 'prenhas', v_prenhas);
END;
$function$;
revoke all on function public.protocolos_resumo(uuid,text) from public, anon, authenticated;
grant execute on function public.protocolos_resumo(uuid,text) to authenticated, service_role;

drop function public.sanidade_calendario_pendencias(integer);
CREATE FUNCTION public.sanidade_calendario_pendencias(p_dias_aviso integer DEFAULT 30, p_especie text DEFAULT NULL::text)
 RETURNS TABLE(item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid, lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer, agendado_para date, bloqueia_embarque boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT k.item_id, k.item_nome, k.obrigatoria, k.animal_id, k.brinco, k.lote_id, k.lote_nome, k.ultima_aplicacao,
           k.vencimento, k.situacao, k.idade_meses, k.agendado_para, k.bloqueia_embarque
      FROM public.fn_sanidade_pendencias_core(v_tenant, p_dias_aviso, NULL) k
     WHERE auth_helpers.pode_fazenda(k.fazenda_id)
       AND (p_especie IS NULL OR EXISTS (SELECT 1 FROM public.animais e WHERE e.id = k.animal_id AND e.especie_id = p_especie));
END $function$;
revoke all on function public.sanidade_calendario_pendencias(integer,text) from public, anon, authenticated;
grant execute on function public.sanidade_calendario_pendencias(integer,text) to authenticated, service_role;

drop function public.sanidade_listar_filtrado(uuid,uuid,text,boolean,text,text[],boolean,date,date,integer,date,integer,integer);
CREATE FUNCTION public.sanidade_listar_filtrado(p_tenant_id uuid, p_fazenda_id uuid, p_termo text, p_apenas_bloqueados boolean, p_status text, p_tipos text[], p_aba_protocolos boolean, p_data_ini date, p_data_fim date, p_min_carencia integer, p_hoje date, p_limit integer, p_offset integer, p_especie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    WITH par AS (
        SELECT CASE
                 WHEN btrim(COALESCE(p_termo, '')) = '' THEN NULL
                 ELSE '%' || replace(replace(replace(btrim(p_termo), '\', '\\'), '%', '\%'), '_', '\_') || '%'
               END AS termo
    ),
    base AS (
        SELECT s.*
          FROM sanidade s
          CROSS JOIN par
          LEFT JOIN animais  a  ON a.id  = s.animal_id
          LEFT JOIN lotes    l  ON l.id  = s.lote_id
          LEFT JOIN produtos pr ON pr.id = s.produto_id
         WHERE s.tenant_id = p_tenant_id
           AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)
           AND s.deleted_at IS NULL
           -- evento sem animal nem lote vale para a fazenda inteira: aparece em todas as criações
           AND (p_especie IS NULL OR p_especie = COALESCE(a.especie_id, l.especie_id,
                 (SELECT sa.especie_id FROM sanidade_animais sa WHERE sa.sanidade_id = s.id LIMIT 1),
                 (SELECT e.especie_id FROM animais e WHERE e.id = s.alvo_animais[1]), s.especie_id, p_especie))
           AND (p_status IS NULL OR s.status = p_status)
           -- PCT-32 (SAN-20): cancelado só aparece quando o filtro de status pede CANCELADO.
           AND (p_status IS NOT NULL OR s.status <> 'CANCELADO')
           -- PCT-32 (SAN-15): o lembrete pendente de protocolo reprodutivo pertence ao protocolo; só aparece na aba de protocolos.
           AND (COALESCE(p_aba_protocolos, FALSE) OR NOT (s.origem = 'PROTOCOLO_REPRODUTIVO' AND s.status = 'PENDENTE'))
           AND (p_tipos IS NULL OR lower(s.tipo) = ANY (p_tipos))
           AND (NOT COALESCE(p_aba_protocolos, FALSE) OR s.origem LIKE 'PROTOCOLO%' OR lower(s.tipo) = 'protocolo')
           AND (p_data_ini IS NULL OR s.data_manejo >= p_data_ini)
           AND (p_data_fim IS NULL OR s.data_manejo <= p_data_fim)
           AND (COALESCE(p_min_carencia, 0) <= 0
                OR GREATEST(COALESCE(s.carencia_abate_dias, 0), COALESCE(s.carencia_dias, 0)) >= p_min_carencia)
           AND (NOT COALESCE(p_apenas_bloqueados, FALSE)
                OR (s.status = 'REALIZADO'
                    AND GREATEST(COALESCE(s.carencia_abate_dias, 0), COALESCE(s.carencia_dias, 0)) > 0
                    -- bloqueado até manejo + carência INCLUSIVE; liberado no dia seguinte
                    AND p_hoje <= s.data_manejo + GREATEST(COALESCE(s.carencia_abate_dias, 0), COALESCE(s.carencia_dias, 0))))
           AND (par.termo IS NULL
                OR s.titulo  ILIKE par.termo
                OR s.produto ILIKE par.termo
                OR a.brinco  ILIKE par.termo
                OR a.nome    ILIKE par.termo
                OR l.nome    ILIKE par.termo
                OR pr.nome   ILIKE par.termo)
    )
    SELECT jsonb_build_object(
        'total', (SELECT count(*) FROM base),
        'rows', COALESCE((
            SELECT jsonb_agg(x.j ORDER BY x.data_manejo DESC, x.id)
              FROM (
                    SELECT b.id, b.data_manejo,
                           to_jsonb(b)
                           || jsonb_build_object(
                                'animais', CASE WHEN a.id IS NULL THEN NULL
                                                ELSE jsonb_build_object('brinco', a.brinco, 'nome', a.nome) END,
                                'lotes',   CASE WHEN l.id IS NULL THEN NULL
                                                ELSE jsonb_build_object('nome', l.nome) END
                              ) AS j
                      FROM base b
                      LEFT JOIN animais a ON a.id = b.animal_id
                      LEFT JOIN lotes   l ON l.id = b.lote_id
                     ORDER BY b.data_manejo DESC, b.id
                     LIMIT GREATEST(COALESCE(p_limit, 20), 1)
                    OFFSET GREATEST(COALESCE(p_offset, 0), 0)
                   ) x
        ), '[]'::jsonb)
    );
$function$;
revoke all on function public.sanidade_listar_filtrado(uuid,uuid,text,boolean,text,text[],boolean,date,date,integer,date,integer,integer,text) from public, anon, authenticated;
grant execute on function public.sanidade_listar_filtrado(uuid,uuid,text,boolean,text,text[],boolean,date,date,integer,date,integer,integer,text) to authenticated, service_role;

notify pgrst, 'reload schema';
