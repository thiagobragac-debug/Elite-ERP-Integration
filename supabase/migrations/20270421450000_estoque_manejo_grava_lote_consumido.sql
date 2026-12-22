-- EST-21: o manejo sanitário passa a gravar o lote que a baixa de estoque realmente consumiu, quando
-- quem lançou não escolheu o lote; a rastreabilidade considera o mesmo critério nas demais saídas.
CREATE OR REPLACE FUNCTION public.trg_manejo_grava_lote_consumido()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
    v_ref text := substring(NEW.origem_destino from '\[REF:([0-9a-fA-F-]{36})\]');
    v_lotes text;
    v_validade date;
BEGIN
    IF v_ref IS NULL OR NULLIF(btrim(COALESCE(NEW.lote, '')), '') IS NOT NULL THEN
        RETURN NULL;
    END IF;
    SELECT string_agg(c.lote, ', ' ORDER BY c.validade NULLS LAST, c.lote), min(c.validade)
      INTO v_lotes, v_validade
      FROM public.fn_consumo_por_lote(NEW.tenant_id, NEW.id) c WHERE c.lote IS NOT NULL;
    IF v_lotes IS NOT NULL THEN
        UPDATE public.sanidade SET lote_produto = v_lotes, validade_produto = v_validade
         WHERE id = v_ref::uuid AND tenant_id = NEW.tenant_id;
    END IF;
    RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION public.trg_manejo_grava_lote_consumido() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS z60_manejo_lote_consumido ON public.movimentacoes_estoque;
CREATE TRIGGER z60_manejo_lote_consumido AFTER INSERT ON public.movimentacoes_estoque
    FOR EACH ROW WHEN (NEW.tipo = 'SAIDA' AND NEW.origem_destino LIKE 'Manejo Sanit%')
    EXECUTE FUNCTION public.trg_manejo_grava_lote_consumido();

CREATE OR REPLACE FUNCTION public.get_rastreabilidade_lote(p_tenant_id uuid, p_produto_id uuid, p_lote text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data_manejo date, fazenda_id uuid, animal_id uuid, brinco text, lote_pecuario text, titulo text, status text, aplicador text)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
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
        SELECT s.data_manejo::date, s.fazenda_id, s.animal_id, a.brinco::text, l.nome::text,
               s.titulo::text, s.status::text, s.aplicador::text
          FROM sanidade s
          LEFT JOIN animais a ON a.id = s.animal_id
          LEFT JOIN lotes l ON l.id = s.lote_id
         WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
           AND s.produto_id = p_produto_id
           AND lower(btrim(COALESCE(p_lote, ''))) = ANY (string_to_array(lower(btrim(COALESCE(s.lote_produto, ''))), ', '))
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
                              AND lower(btrim(COALESCE(p_lote, ''))) = ANY (string_to_array(lower(btrim(COALESCE(s.lote_produto, ''))), ', ')))
    ) t(data_manejo, fazenda_id, animal_id, brinco, lote_pecuario, titulo, status, aplicador)
    ORDER BY 1 DESC, 4;
END;
$function$;
