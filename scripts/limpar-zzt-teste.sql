-- Limpeza FÍSICA dos dados de teste "ZZT" (somente os animais que já estão em soft-delete).
-- Executada em 2026-12-06 (autorizada): 17 animais, 1 pesagem e 2 registros de sanidade.
-- Não toca em dados ZZ*/ZZR*/ZZS* de outras sessões.
--
-- Atomicidade: tudo numa transação (o bloco DO aborta se as contagens fugirem do esperado).
--
-- O que NÃO dá para apagar:
--  * movimentacoes_estoque é imutável (trg_block_movimentacoes_delete). O produto
--    "ZZT VERMIFUGO TESTE" e os depósitos "ZZT-DEPOSITO" / "ZZT-DEPOSITO-2" têm
--    movimentações, então ficam SOFT-DELETADOS (deleted_at preenchido) para sempre.
--    Isso é o comportamento correto do razão; não precisa fazer nada.

DO $$
DECLARE
    v_tenant CONSTANT UUID := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_ids    UUID[];
    v_pes    INT;
    v_san    INT;
    v_ani    INT;
BEGIN
    SELECT array_agg(id) INTO v_ids
      FROM public.animais
     WHERE tenant_id = v_tenant AND deleted_at IS NOT NULL AND brinco LIKE 'ZZT-%';

    IF v_ids IS NULL OR array_length(v_ids, 1) <> 17 THEN
        RAISE EXCEPTION 'Esperava 17 animais ZZT soft-deletados, achei %. Abortando.',
            coalesce(array_length(v_ids, 1), 0);
    END IF;

    DELETE FROM public.pesagens WHERE animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_pes = ROW_COUNT;

    DELETE FROM public.sanidade WHERE animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_san = ROW_COUNT;

    DELETE FROM public.animais WHERE id = ANY (v_ids);
    GET DIAGNOSTICS v_ani = ROW_COUNT;

    IF v_pes > 5 OR v_san > 5 OR v_ani <> 17 THEN
        RAISE EXCEPTION 'Contagens inesperadas (pesagens=%, sanidade=%, animais=%). Abortando.',
            v_pes, v_san, v_ani;
    END IF;

    RAISE NOTICE 'OK: pesagens=%, sanidade=%, animais=%', v_pes, v_san, v_ani;
END $$;
