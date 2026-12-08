-- Limpeza FÍSICA dos dados de teste "ZZD" da validação ao vivo de 2026-12-07 (compra com forma de
-- negociação "por kg", chegada com pasto e morte no transporte). Tenant Elite Agro.
--
-- O que ficou no banco e a aplicação não remove sozinha:
--   * compra #AC28B209 (concluída) e seus 4 animais (3 ATIVO + 1 MORTO no transporte); a tela de
--     Compras recusa desfazer porque um animal já saiu (MORTO)
--   * pasto "ZZD PASTO" e as 3 movimentações de pasto da chegada
--   * a compra somou quantidade/custo/peso no "Lote Engorda 2026-B": este script zera esses números
--     (o lote estava vazio antes do teste)
-- A categoria financeira "Compra de Animais" NÃO é apagada: é criada pela migration 20261210150000
-- e é a categoria que as compras reais passam a usar.
--
-- COMO USAR: roda em transação e termina em ROLLBACK (simulação). Confira os NOTICE e, se as
-- contagens estiverem certas, troque o ROLLBACK final por COMMIT.
--   npx supabase db query --linked -f scripts/limpar-zzd-teste.sql

BEGIN;

DO $$
DECLARE
    v_tenant CONSTANT uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_compra CONSTANT uuid := 'ac28b209-96e3-4f89-8984-fe14ce01b486';
    v_pasto  CONSTANT uuid := '208b5340-9e50-4d09-9f77-a4a55496db66';
    v_ids    uuid[];
    v_lote   uuid;
    v_n      int;
BEGIN
    SELECT array_agg(id) INTO v_ids
      FROM public.animais
     WHERE tenant_id = v_tenant AND lote_compra_id = v_compra;
    IF v_ids IS NULL OR array_length(v_ids, 1) <> 4 THEN
        RAISE EXCEPTION 'Esperava 4 animais da compra ZZD, achei %. Abortando.', coalesce(array_length(v_ids, 1), 0);
    END IF;

    SELECT lote_destino_id INTO v_lote FROM public.lotes_compra WHERE id = v_compra AND tenant_id = v_tenant;

    DELETE FROM public.pasto_movimentacoes WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'pasto_movimentacoes removidas: % (esperado 3)', v_n;

    DELETE FROM public.pesagens WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'pesagens removidas: % (esperado ~7)', v_n;
    IF v_n > 20 THEN RAISE EXCEPTION 'Pesagens demais (%). Abortando.', v_n; END IF;

    DELETE FROM public.historico_movimentacao_animal WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);

    DELETE FROM public.animais WHERE tenant_id = v_tenant AND id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'animais removidos: % (esperado 4)', v_n;

    DELETE FROM public.lotes_compra WHERE tenant_id = v_tenant AND id = v_compra;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'compras removidas: % (esperado 1)', v_n;

    DELETE FROM public.pastos WHERE tenant_id = v_tenant AND id = v_pasto AND nome = 'ZZD PASTO';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'pastos removidos: % (esperado 1)', v_n;

    IF v_lote IS NOT NULL THEN
        UPDATE public.lotes
           SET quantidade_recebida = 0, custo_total_aquisicao = 0, custo_por_cabeca = NULL,
               peso_entrada = 0, fornecedor = NULL
         WHERE id = v_lote AND tenant_id = v_tenant
           AND NOT EXISTS (SELECT 1 FROM public.animais a WHERE a.lote_id = v_lote AND a.deleted_at IS NULL);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        RAISE NOTICE 'lote zerado: % (esperado 1)', v_n;
    END IF;
END $$;

-- Simulação por padrão. Troque por COMMIT depois de conferir os NOTICE acima.
ROLLBACK;
