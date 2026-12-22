-- EST-21: a rastreabilidade passa a mostrar também as saídas do lote no estoque (nutrição, venda,
-- transferência, máquina, pasto), sem repetir as que já aparecem como manejo sanitário.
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
           AND lower(btrim(COALESCE(s.lote_produto, ''))) = lower(btrim(COALESCE(p_lote, '')))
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
           AND lower(btrim(COALESCE(m.lote, ''))) = lower(btrim(COALESCE(p_lote, '')))
           AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
           AND NOT EXISTS (SELECT 1 FROM sanidade s
                            WHERE s.tenant_id = p_tenant_id AND s.deleted_at IS NULL
                              AND s.produto_id = m.produto_id
                              AND s.data_manejo::date = m.data_movimentacao::date
                              AND lower(btrim(COALESCE(s.lote_produto, ''))) = lower(btrim(COALESCE(m.lote, ''))))
    ) t(data_manejo, fazenda_id, animal_id, brinco, lote_pecuario, titulo, status, aplicador)
    ORDER BY 1 DESC, 4;
END;
$function$;

-- EST-27: divergência acima do limite da fazenda só é aprovada depois de recontada por outra pessoa.
ALTER TABLE public.auditorias_estoque ADD COLUMN IF NOT EXISTS primeira_contagem_por uuid;

CREATE OR REPLACE FUNCTION public.trg_inventario_segunda_contagem()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
    v_pct numeric;
    v_txt text;
BEGIN
    IF OLD.status = 'counted' AND NEW.status = 'in_progress' THEN
        NEW.primeira_contagem_por := COALESCE(OLD.primeira_contagem_por, OLD.contado_por);
    ELSIF OLD.status = 'counted' AND NEW.status = 'completed' THEN
        SELECT f.configuracoes->'estoque'->>'inventarioSegundaContagemPct' INTO v_txt
          FROM public.fazendas f WHERE f.id = OLD.fazenda_id;
        v_pct := CASE WHEN v_txt ~ '^[0-9]+([.][0-9]+)?$' THEN v_txt::numeric ELSE 0 END;
        IF v_pct > 0
           AND (OLD.primeira_contagem_por IS NULL OR OLD.primeira_contagem_por IS NOT DISTINCT FROM OLD.contado_por)
           AND (SELECT count(*) FROM public.profiles p WHERE p.tenant_id = OLD.tenant_id) > 1
           AND EXISTS (SELECT 1 FROM public.auditoria_itens i
                        WHERE i.auditoria_id = OLD.id
                          AND abs(COALESCE(i.quantidade_encontrada, 0) - COALESCE(i.quantidade_sistema, 0))
                              > abs(COALESCE(i.quantidade_sistema, 0)) * v_pct / 100) THEN
            RAISE EXCEPTION 'SEGUNDA_CONTAGEM: há item com divergência acima de %. Devolva para recontagem por outro usuário.', v_pct || '%'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.trg_inventario_segunda_contagem() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS a05_segunda_contagem ON public.auditorias_estoque;
CREATE TRIGGER a05_segunda_contagem BEFORE UPDATE OF status ON public.auditorias_estoque
    FOR EACH ROW EXECUTE FUNCTION public.trg_inventario_segunda_contagem();

CREATE OR REPLACE FUNCTION public.salvar_limite_segunda_contagem(p_fazenda_id uuid, p_pct numeric)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('logistica', 'approve') THEN
        RAISE EXCEPTION 'Acesso Negado: só quem aprova inventários pode mudar este limite.' USING ERRCODE = '42501';
    END IF;
    IF p_pct IS NULL OR p_pct < 0 OR p_pct > 100 THEN
        RAISE EXCEPTION 'Informe um percentual entre 0 e 100.';
    END IF;
    UPDATE public.fazendas
       SET configuracoes = COALESCE(configuracoes, '{}'::jsonb) || jsonb_build_object('estoque',
             COALESCE(configuracoes->'estoque', '{}'::jsonb) || jsonb_build_object('inventarioSegundaContagemPct', p_pct))
     WHERE id = p_fazenda_id AND tenant_id = auth_helpers.get_auth_tenant();
    IF NOT FOUND THEN RAISE EXCEPTION 'Fazenda não encontrada.'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.salvar_limite_segunda_contagem(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_limite_segunda_contagem(uuid, numeric) TO authenticated;
