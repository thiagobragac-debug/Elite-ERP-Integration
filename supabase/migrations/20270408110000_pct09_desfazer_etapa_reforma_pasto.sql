-- PCT-09 (INT-19 / reforma de pasto): caminho para DESFAZER uma etapa de reforma de pasto.
--
-- A saída de insumo da etapa (origem_destino 'REFORMA_PASTO') é lançamento de documento (migration 20270404100000) e não se
-- estorna linha a linha. Esta função desfaz PELA ETAPA: devolve ao estoque cada insumo que a etapa baixou (estorno com
-- observacao 'estorno_de:<saída>', na data da baixa), apaga a etapa e recalcula o custo da reforma.
-- Regras: só reforma em andamento (reforma concluída já virou custo de formação do pasto); etapa com serviço de terceiros
-- (conta a pagar lançada) é recusada até a conta ser cancelada no Financeiro; mês fechado recusa (PERIOD_CLOSED); permissão
-- de exclusão em Pastos; tudo ou nada (qualquer recusa desfaz a operação inteira).

CREATE OR REPLACE FUNCTION public.desfazer_etapa_reforma_pasto(p_etapa_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_etapa      RECORD;
    v_reforma    RECORD;
    v_item       JSONB;
    v_qtd        NUMERIC;
    v_prod       UUID;
    v_dep        UUID;
    v_mov        UUID;
    v_insumos    NUMERIC := 0;
    v_maquina    NUMERIC;
    v_servico    NUMERIC;
    v_r          JSONB;
    v_n          INT := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para desfazer etapas de reforma de pasto.' USING ERRCODE = '42501';
    END IF;

    SELECT e.* INTO v_etapa FROM reforma_etapas e WHERE e.id = p_etapa_id AND e.tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa de reforma não encontrada.' USING ERRCODE = 'P0001';
    END IF;
    SELECT r.* INTO v_reforma FROM reformas_pasto r WHERE r.id = v_etapa.reforma_id AND r.tenant_id = p_tenant_id;
    PERFORM auth_helpers.exige_fazenda(v_reforma.fazenda_id);

    IF v_reforma.status IS DISTINCT FROM 'em_andamento' THEN
        RAISE EXCEPTION 'REFORMA_CONCLUIDA: só dá para desfazer etapa de uma reforma em andamento (a reforma concluída já virou custo de formação do pasto).'
            USING ERRCODE = 'P0001';
    END IF;

    SELECT COALESCE(SUM((i->>'quantidade')::NUMERIC * COALESCE(NULLIF(i->>'valor_unitario', '')::NUMERIC, 0)), 0) INTO v_insumos
      FROM jsonb_array_elements(COALESCE(v_etapa.itens_consumidos, '[]'::jsonb)) i
     WHERE NULLIF(i->>'quantidade', '') IS NOT NULL;
    v_maquina := COALESCE(v_etapa.horas_trabalhadas, 0) * COALESCE(v_etapa.custo_hora, 0);
    v_servico := round(COALESCE(v_etapa.custo_etapa, 0) - v_insumos - v_maquina, 2);
    IF v_servico > 0.01 THEN
        RAISE EXCEPTION 'SERVICO_TERCEIROS: esta etapa tem serviço de terceiros (R$ %) lançado em Contas a pagar. Cancele essa conta no Financeiro e depois desfaça a etapa.', v_servico
            USING ERRCODE = 'P0001';
    END IF;

    -- devolve ao estoque cada insumo baixado pela etapa (a guarda de documento do razão aceita porque vem pelo documento)
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(v_etapa.itens_consumidos, '[]'::jsonb)) LOOP
        v_prod := NULLIF(v_item->>'produto_id', '')::UUID;
        v_dep  := NULLIF(v_item->>'deposito_id', '')::UUID;
        v_qtd  := NULLIF(v_item->>'quantidade', '')::NUMERIC;
        IF v_prod IS NULL OR v_qtd IS NULL OR v_qtd <= 0 THEN
            CONTINUE;
        END IF;
        SELECT m.id INTO v_mov
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.tipo = 'SAIDA' AND m.origem_destino = 'REFORMA_PASTO'
           AND m.produto_id = v_prod AND m.deposito_id IS NOT DISTINCT FROM v_dep AND m.quantidade = v_qtd
           AND m.data_movimentacao::date = v_etapa.data_registro
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                            WHERE x.tenant_id = p_tenant_id AND x.observacao = 'estorno_de:' || m.id::text)
         ORDER BY m.created_at DESC
         LIMIT 1;
        IF v_mov IS NULL THEN
            RAISE EXCEPTION 'SAIDA_NAO_ENCONTRADA: não achei a baixa de estoque desta etapa (produto, quantidade e data) para devolver. Nada foi alterado.'
                USING ERRCODE = 'P0001';
        END IF;
        v_r := public.estornar_movimentacao(v_mov, p_tenant_id);
        IF NOT COALESCE((v_r->>'success')::boolean, false) THEN
            RAISE EXCEPTION '%', COALESCE(v_r->>'error', 'Não foi possível devolver o insumo ao estoque.') USING ERRCODE = 'P0001';
        END IF;
        v_n := v_n + 1;
    END LOOP;
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);

    DELETE FROM reforma_etapas WHERE id = p_etapa_id AND tenant_id = p_tenant_id;

    UPDATE reformas_pasto SET
        custo_insumos = COALESCE((SELECT SUM(COALESCE((SELECT SUM((i->>'quantidade')::NUMERIC * (i->>'valor_unitario')::NUMERIC)
                                                         FROM jsonb_array_elements(e.itens_consumidos) i
                                                        WHERE NULLIF(i->>'quantidade', '') IS NOT NULL
                                                          AND NULLIF(i->>'valor_unitario', '') IS NOT NULL), 0))
                                    FROM reforma_etapas e WHERE e.reforma_id = v_reforma.id), 0),
        custo_total = COALESCE((SELECT SUM(custo_etapa) FROM reforma_etapas WHERE reforma_id = v_reforma.id), 0)
     WHERE id = v_reforma.id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'insumos_devolvidos', v_n);
END;
$function$;

REVOKE ALL ON FUNCTION public.desfazer_etapa_reforma_pasto(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desfazer_etapa_reforma_pasto(uuid, uuid) TO authenticated, service_role;
