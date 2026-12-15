-- PCT-32 (SAN-20 / SAN-15 item 4): a lista da Sanidade oculta CANCELADO por padrão e os lembretes PENDENTES de protocolo reprodutivo
-- (eles aparecem na aba "De protocolos"). Partiu da definição viva de 15/12/2026; só acrescenta dois filtros.
CREATE OR REPLACE FUNCTION public.sanidade_listar_filtrado(p_tenant_id uuid, p_fazenda_id uuid, p_termo text, p_apenas_bloqueados boolean, p_status text, p_tipos text[], p_aba_protocolos boolean, p_data_ini date, p_data_fim date, p_min_carencia integer, p_hoje date, p_limit integer, p_offset integer)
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
