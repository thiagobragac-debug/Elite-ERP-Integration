-- PCT-38 / INT-30 (restante): rpc_delete_health_event zera sanidade.custo ao excluir/cancelar o manejo.
-- Conferido no banco vivo: o custo DO ANIMAL já não conta manejo excluído (vw_custo_animal_lancamentos filtra
-- deleted_at IS NULL e status REALIZADO), então só sobrava o campo sanidade.custo da linha excluída (e dos reforços
-- pendentes cancelados junto), que continuava preenchido e podia ser somado por relatório que não filtra a exclusão.
-- Também zera as linhas já canceladas/excluídas que ficaram com custo (limpeza única).
-- Função recriada por inteiro da definição viva (md5 guardado); ACL preservada (CREATE OR REPLACE).
BEGIN;

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.rpc_delete_health_event(uuid,uuid)'::regprocedure)) <> 'f26f2547542c7fa9d610a8a01fd4b32a' THEN
    RAISE EXCEPTION 'INT30: o corpo vivo de rpc_delete_health_event mudou desde a leitura; releia a definição viva.';
  END IF;
END $g$;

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
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW(),
        custo = 0 -- PCT-38/INT-30: manejo excluído não carrega custo (o estoque é devolvido logo abaixo)
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    -- PCT-32 (SAN-18): os reforços ainda pendentes deste manejo saem junto (o reforço realizado fica, é fato).
    UPDATE sanidade SET status = 'CANCELADO', deleted_at = NOW(), updated_at = NOW(), custo = 0
     WHERE tenant_id = v_auth_tenant AND manejo_origem_id = p_id AND status = 'PENDENTE' AND deleted_at IS NULL;

    -- a marca estorno_de só é aceita pela guarda do estoque (PCT-09) quando o estorno vem pelo documento
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at, lote, data_validade, observacao
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, public.fn_hoje_tenant(),
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW(),
        m.lote, CASE WHEN m.data_validade >= public.fn_hoje_tenant() THEN m.data_validade END,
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

UPDATE public.sanidade
   SET custo = 0
 WHERE (status = 'CANCELADO' OR deleted_at IS NOT NULL) AND COALESCE(custo, 0) <> 0;

COMMIT;
