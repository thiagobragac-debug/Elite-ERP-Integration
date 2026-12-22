-- Rastreabilidade: manejo em grupo lista os animais; manejo sem lote gravado vale o lote que a baixa consumiu.

CREATE OR REPLACE FUNCTION public.get_rastreabilidade_lote(p_tenant_id uuid, p_produto_id uuid, p_lote text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data_manejo date, fazenda_id uuid, animal_id uuid, brinco text, lote_pecuario text, titulo text, status text, aplicador text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a rastreabilidade de lotes.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT * FROM (
        SELECT s.data_manejo::date, s.fazenda_id, COALESCE(s.animal_id, sa.animal_id), a.brinco::text, l.nome::text,
               s.titulo::text, s.status::text, s.aplicador::text
          FROM sanidade s
          LEFT JOIN sanidade_animais sa ON sa.sanidade_id = s.id AND s.animal_id IS NULL
          LEFT JOIN animais a ON a.id = COALESCE(s.animal_id, sa.animal_id)
          LEFT JOIN lotes l ON l.id = COALESCE(s.lote_id, a.lote_id)
         WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
           AND s.produto_id = p_produto_id
           AND (lower(btrim(COALESCE(p_lote, ''))) = ANY (string_to_array(lower(btrim(COALESCE(s.lote_produto, ''))), ', '))
                OR (NULLIF(btrim(COALESCE(s.lote_produto, '')), '') IS NULL
                    AND EXISTS (SELECT 1 FROM movimentacoes_estoque mv
                                 CROSS JOIN LATERAL public.fn_consumo_por_lote(p_tenant_id, mv.id) c
                                 WHERE mv.tenant_id = p_tenant_id AND mv.produto_id = p_produto_id AND mv.deleted_at IS NULL
                                   AND mv.origem_destino LIKE '%[REF:' || s.id::text || ']%'
                                   AND COALESCE(mv.observacao, '') NOT LIKE 'estorno_de:%'
                                   AND lower(c.lote) = lower(btrim(COALESCE(p_lote, ''))))))
           AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT m.data_movimentacao::date, m.fazenda_id, m.animal_id, a.brinco::text, l.nome::text,
               ('Estoque: ' || COALESCE(nullif(btrim(m.origem_destino), ''), nullif(btrim(m.motivo), ''), 'saída')
                  || ' (' || m.quantidade::float8::text || ')')::text,
               m.tipo::text, m.responsavel::text
          FROM movimentacoes_estoque m
          LEFT JOIN animais a ON a.id = m.animal_id
          LEFT JOIN lotes l ON l.id = m.lote_pecuario_id
         WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
           AND m.produto_id = p_produto_id
           AND upper(m.tipo::text) <> 'ENTRADA'
           -- movimento estornado (e o próprio estorno) não é consumo
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.deleted_at IS NULL AND e.observacao = 'estorno_de:' || m.id::text)
           -- saída sem lote informado (trato, baixa comum): vale o lote que o FEFO consumiu
           AND (lower(btrim(COALESCE(m.lote, ''))) = lower(btrim(COALESCE(p_lote, '')))
                OR (NULLIF(btrim(COALESCE(m.lote, '')), '') IS NULL
                    AND EXISTS (SELECT 1 FROM public.fn_consumo_por_lote(p_tenant_id, m.id) c
                                 WHERE lower(c.lote) = lower(btrim(COALESCE(p_lote, ''))))))
           AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
           -- a saída do manejo que já aparece acima não se repete
           AND NOT EXISTS (SELECT 1 FROM sanidade s
                            WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
                              AND m.origem_destino LIKE '%[REF:' || s.id::text || ']%'
                              AND (NULLIF(btrim(COALESCE(s.lote_produto, '')), '') IS NULL
                                   OR lower(btrim(COALESCE(p_lote, ''))) = ANY (string_to_array(lower(btrim(COALESCE(s.lote_produto, ''))), ', '))))
    ) t(data_manejo, fazenda_id, animal_id, brinco, lote_pecuario, titulo, status, aplicador)
    ORDER BY 1 DESC, 4;
END;
$function$;
