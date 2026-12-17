-- EST-29/PCT-21: o estorno da exclusão de manejo (rpc_delete_health_event) passa a gravar observacao = 'estorno_de:<id da saída>'.
-- Achado do PCT-09: sem a marca, a saída original não ficava como estornada (dava para estornar de novo e devolver em dobro),
-- o kardex/lote não ligava a entrada à saída e o gatilho de saldo retroativo não tratava a linha como estorno.
-- Partiu da definição vigente (migration 20261231150000); só muda a coluna observacao do INSERT do estorno.
-- Estornos já gravados sem a marca não são alterados (movimentacoes_estoque é imutável).

CREATE OR REPLACE FUNCTION public.rpc_delete_health_event(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE sanidade
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    -- a marca estorno_de só é aceita pela guarda do estoque (PCT-09) quando o estorno vem pelo documento
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at, lote, data_validade, observacao
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, CURRENT_DATE,
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW(),
        m.lote, CASE WHEN m.data_validade >= CURRENT_DATE THEN m.data_validade END,
        'estorno_de:' || m.id::text
    FROM movimentacoes_estoque m
    WHERE m.tenant_id = v_auth_tenant
      AND m.tipo = 'SAIDA'
      AND m.origem_destino LIKE '%[REF:' || p_id || ']%'
      AND m.origem_destino NOT LIKE '[ESTORNO%'
      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                       WHERE x.tenant_id = v_auth_tenant AND x.observacao = 'estorno_de:' || m.id::text)
      AND NOT EXISTS (
          SELECT 1 FROM movimentacoes_estoque e
          WHERE e.tenant_id = v_auth_tenant
            AND e.tipo = 'ENTRADA'
            AND e.origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:' || p_id || ']%'
      );
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);

    PERFORM public.fn_sanidade_saida_estornar(v_auth_tenant, p_id);

    DELETE FROM sanidade_animais
    WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

NOTIFY pgrst, 'reload schema';
