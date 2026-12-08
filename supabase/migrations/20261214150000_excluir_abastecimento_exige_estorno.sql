-- excluir_abastecimento ignorava o retorno de estornar_movimentacao, que devolve
-- {success:false} em vez de levantar erro. Se o estorno falhasse (lote consumido, tipo
-- não estornável...), o abastecimento era apagado e o diesel não voltava ao estoque.
-- Agora a falha do estorno aborta tudo (nada é apagado) e a mensagem chega à tela.
CREATE OR REPLACE FUNCTION public.excluir_abastecimento(p_id uuid, p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_mov record;
    v_res jsonb;
    v_n int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir abastecimentos.';
    END IF;
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM abastecimentos a WHERE a.id = p_id AND a.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.';
    END IF;

    FOR v_mov IN
        SELECT m.id FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.observacao = 'abastecimento_id:' || p_id::text
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    LOOP
        v_res := public.estornar_movimentacao(v_mov.id, p_tenant_id);
        IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'Não foi possível devolver o combustível ao estoque: %. O abastecimento não foi excluído.',
                COALESCE(v_res->>'error', 'estorno recusado');
        END IF;
        v_n := v_n + 1;
    END LOOP;

    DELETE FROM abastecimentos WHERE id = p_id AND tenant_id = p_tenant_id;
    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
END;
$function$;

REVOKE ALL ON FUNCTION public.excluir_abastecimento(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.excluir_abastecimento(uuid, uuid) TO authenticated, service_role;
