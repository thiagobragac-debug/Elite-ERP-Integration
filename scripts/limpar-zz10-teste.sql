-- Limpeza FÍSICA dos dados de teste "ZZ10" da validação ao vivo do PCT-10 (09/12/2026), tenant Elite Agro,
-- Fazenda Santa Clara: produtos "ZZ10 Vacina A/B" com a entrada de estoque, lote "ZZ10 Lote" com 3 animais
-- (ZZ10-1..3), manejos sanitários ZZ10 (e os reforços), estações de monta "ZZ10 Estação 2025/2026" e os
-- eventos reprodutivos dos animais ZZ10 (inclui 1.100 eventos de preenchimento).
--
-- COMO USAR: roda em transação e termina em ROLLBACK (simulação). Confira os NOTICE e, se as contagens
-- estiverem certas, troque o ROLLBACK final por COMMIT.
--   npx supabase db query --linked -f scripts/limpar-zz10-teste.sql
-- Não foi executado. ATENÇÃO: o razão de estoque (movimentacoes_estoque) é imutável (gatilhos bloqueiam UPDATE/DELETE),
-- então o DELETE das movimentações ZZ10 deve falhar; sem poder desligar os gatilhos, deixe esses lançamentos (estoque
-- de produtos ZZ10, a R$ 2 e R$ 5/8) e apague só o resto, ou peça ao dono para rodar com gatilhos desativados.

BEGIN;

DO $$
DECLARE
    v_t CONSTANT uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_animais uuid[];
    v_sanidade uuid[];
    v_n int;
BEGIN
    SELECT array_agg(id) INTO v_animais FROM public.animais WHERE tenant_id = v_t AND brinco LIKE 'ZZ10-%';
    SELECT array_agg(id) INTO v_sanidade FROM public.sanidade WHERE tenant_id = v_t AND titulo LIKE '%ZZ10%';
    RAISE NOTICE 'animais ZZ10: % (esperado 3); manejos ZZ10: % (esperado 4)',
        coalesce(array_length(v_animais, 1), 0), coalesce(array_length(v_sanidade, 1), 0);

    DELETE FROM public.eventos_reprodutivos WHERE tenant_id = v_t AND animal_id = ANY (v_animais);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'eventos_reprodutivos removidos: % (esperado 1106)', v_n;

    DELETE FROM public.estacoes_monta WHERE tenant_id = v_t AND nome LIKE 'ZZ10 %';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'estacoes_monta removidas: % (esperado 2)', v_n;

    DELETE FROM public.sanidade_animais WHERE tenant_id = v_t AND sanidade_id = ANY (v_sanidade);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'sanidade_animais removidas: %', v_n;

    DELETE FROM public.movimentacoes_estoque
     WHERE tenant_id = v_t
       AND (origem_destino LIKE 'ZZ10 entrada%'
            OR produto_id IN (SELECT id FROM public.produtos WHERE tenant_id = v_t AND nome LIKE 'ZZ10 %'));
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'movimentacoes_estoque removidas: %', v_n;

    DELETE FROM public.sanidade WHERE tenant_id = v_t AND id = ANY (v_sanidade);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'sanidade removidas: % (esperado 4)', v_n;

    DELETE FROM public.animais WHERE tenant_id = v_t AND id = ANY (v_animais);
    DELETE FROM public.lotes WHERE tenant_id = v_t AND nome = 'ZZ10 Lote';
    DELETE FROM public.produtos WHERE tenant_id = v_t AND nome LIKE 'ZZ10 %';
END $$;

ROLLBACK;
