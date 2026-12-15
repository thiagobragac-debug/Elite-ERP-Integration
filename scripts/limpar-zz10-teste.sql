-- Limpeza dos dados de teste "ZZ10" (PCT-10) no tenant Elite Agro, Fazenda Santa Clara.
-- Revisto em 15/12/2026 contra o banco vivo (a versão de 09/12 dava DELETE no razão de estoque, que é imutável).
--
-- O QUE SAI:
--   * manejos sanitários ZZ10 (5, contando o reforço): pelo caminho do app, rpc_delete_health_event, que ESTORNA a saída de estoque
--     (cria uma ENTRADA de estorno) e apaga o manejo e os animais do manejo;
--   * eventos reprodutivos dos animais ZZ10-* (1.107), estacao_monta_matrizes e as 2 estações "ZZ10 Estação 2025/2026";
--   * os 3 animais ZZ10-1..3;
--   * o lote "ZZ10 Lote", SÓ se nenhum frete da Frota (frota_fretes) ainda apontar para ele (hoje há 1, do PCT-11:
--     então o lote fica e o script avisa);
--   * o saldo de "ZZ10 Vacina A/B" no "ZZ-TESTE Depósito" é zerado por UMA saída de ajuste por produto.
-- O QUE NÃO SAI (de propósito):
--   * movimentacoes_estoque (razão imutável: os lançamentos ficam; a saída de ajuste zera o saldo, sem apagar nada);
--   * os produtos "ZZ10 Vacina A/B" e o "ZZ-TESTE Depósito": são inativados/excluídos pela própria tela de Estoque
--     (o depósito é usado por produtos de outras sessões: ZZ14, ZZ22, ZZ-TESTE Milho; não excluir sem combinar);
--   * qualquer coisa ZZ09/ZZ14/ZZ29 etc.
--
-- COMO USAR: roda em transação e termina em ROLLBACK (simulação). Confira os NOTICE e, se as contagens estiverem certas,
-- troque o ROLLBACK final por COMMIT (só com a autorização do dono):
--   npx supabase db query --linked -f scripts/limpar-zz10-teste.sql

BEGIN;

DO $$
DECLARE
    v_t CONSTANT uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_u CONSTANT uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
    v_animais uuid[];
    v_lotes uuid[];
    v_estacoes uuid[];
    v_n int;
    v_id uuid;
    r record;
BEGIN
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

    SELECT array_agg(id) INTO v_animais FROM public.animais WHERE tenant_id = v_t AND brinco LIKE 'ZZ10-%';
    SELECT array_agg(id) INTO v_lotes FROM public.lotes WHERE tenant_id = v_t AND nome = 'ZZ10 Lote';
    SELECT array_agg(id) INTO v_estacoes FROM public.estacoes_monta WHERE tenant_id = v_t AND nome LIKE 'ZZ10 %';
    RAISE NOTICE 'animais ZZ10: % (esperado 3); estações: % (esperado 2); lote: % (esperado 1)',
        coalesce(array_length(v_animais, 1), 0), coalesce(array_length(v_estacoes, 1), 0), coalesce(array_length(v_lotes, 1), 0);

    -- 1) manejos: pelo app (estorna a saída de estoque e apaga os filhos)
    v_n := 0;
    FOR v_id IN SELECT id FROM public.sanidade WHERE tenant_id = v_t AND (titulo LIKE '%ZZ10%' OR produto LIKE 'ZZ10 %') ORDER BY created_at DESC LOOP
        PERFORM public.rpc_delete_health_event(v_id, v_t);
        v_n := v_n + 1;
    END LOOP;
    RAISE NOTICE 'manejos ZZ10 excluídos pelo app: % (esperado 5, já contando o reforço)', v_n;

    -- 2) reprodução
    DELETE FROM public.eventos_reprodutivos WHERE tenant_id = v_t AND animal_id = ANY (v_animais);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'eventos_reprodutivos removidos: % (esperado 1107)', v_n;

    DELETE FROM public.estacao_monta_matrizes WHERE estacao_id = ANY (v_estacoes) OR animal_id = ANY (v_animais);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'estacao_monta_matrizes removidas: % (esperado 3)', v_n;

    DELETE FROM public.estacoes_monta WHERE id = ANY (v_estacoes);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'estacoes_monta removidas: % (esperado 2)', v_n;

    -- 3) animais e lote
    DELETE FROM public.animais WHERE tenant_id = v_t AND id = ANY (v_animais);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'animais removidos: % (esperado 3)', v_n;

    IF EXISTS (SELECT 1 FROM public.frota_fretes WHERE lote_id = ANY (v_lotes)) THEN
        RAISE NOTICE 'lote "ZZ10 Lote" MANTIDO: há frete(s) da Frota apontando para ele (dado de teste do PCT-11).';
    ELSE
        DELETE FROM public.lotes WHERE tenant_id = v_t AND id = ANY (v_lotes);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        RAISE NOTICE 'lotes removidos: % (esperado 1)', v_n;
    END IF;

    -- 4) estoque: zera o saldo por saída de ajuste (o razão nunca é apagado)
    FOR r IN
        SELECT s.produto_id, s.deposito_id, s.quantidade, p.nome
          FROM public.saldos_estoque s
          JOIN public.produtos p ON p.id = s.produto_id
         WHERE p.tenant_id = v_t AND p.nome IN ('ZZ10 Vacina A', 'ZZ10 Vacina B') AND s.quantidade > 0
    LOOP
        INSERT INTO public.movimentacoes_estoque
            (tenant_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao, origem_destino, responsavel)
        VALUES (v_t, r.produto_id, r.deposito_id, 'SAIDA', r.quantidade, 0,
                (now() AT TIME ZONE 'America/Sao_Paulo')::date, 'Ajuste: limpeza do teste ZZ10', 'ZZ10');
        RAISE NOTICE 'saída de ajuste de % un de "%" para zerar o saldo', r.quantidade, r.nome;
    END LOOP;

    FOR r IN
        SELECT p.nome, s.quantidade FROM public.saldos_estoque s JOIN public.produtos p ON p.id = s.produto_id
         WHERE p.tenant_id = v_t AND p.nome IN ('ZZ10 Vacina A', 'ZZ10 Vacina B') AND s.quantidade <> 0
    LOOP
        RAISE NOTICE 'ATENÇÃO: saldo restante de "%": % (esperado 0)', r.nome, r.quantidade;
    END LOOP;
END $$;

ROLLBACK;
