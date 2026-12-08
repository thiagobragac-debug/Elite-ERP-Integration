-- Limpeza FÍSICA dos dados de teste "ZZB"/"ZZC" criados na revisão ao vivo do módulo
-- Bovinocultura em 2026-12-07 (tenant Elite Agro, Fazenda Santa Clara).
--
-- O que já foi limpo pela própria aplicação (não precisa deste script):
--   * 3 compras (#0BB55EB2, #2253FC81, #B6345F83) e as parcelas do Contas a Pagar -> botão "Excluir" de Compras
--   * 18 animais (ZZB-001..005, ZZB-V01, COMPRA-0BB55EB2-001..010, ZZC-001..002)  -> exclusão lógica (deleted_at)
--   * pasto "ZZB PASTO RECRIA"                                                    -> exclusão lógica (deleted_at)
--
-- O que sobrou e a aplicação NÃO deixa remover (por desenho):
--   * romaneios RM-2026-0032 e RM-2026-0033 (Concluídos: não cancelam nem excluem)
--   * as contas a receber deles (R$ 13.544,82 estimada e R$ 13.846,35 do acerto de teste)
--   * cliente "ZZB Frigorifico Teste" e fornecedor "ZZB Fazenda Vendedora"
--   * as linhas físicas dos 18 animais, das pesagens deles e do pasto
--
-- COMO USAR: roda em transação e termina em ROLLBACK (simulação). Confira os NOTICE
-- e, se as contagens estiverem certas, troque o ROLLBACK final por COMMIT.
--   npx supabase db query --linked -f scripts/limpar-zzb-teste.sql
--
-- Não toca em dados ZZ*/ZZR*/ZZS*/ZZT*/COMPRA-* de outras sessões.

BEGIN;

DO $$
DECLARE
    v_tenant    CONSTANT uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_romaneios CONSTANT uuid[] := ARRAY[
        '84b3c1ff-5e62-4cf4-b035-99df6ce0118d',   -- RM-2026-0032
        'c46d2fbd-672a-43d2-891e-c2d7434dbc2a'    -- RM-2026-0033
    ]::uuid[];
    v_pasto     CONSTANT uuid := '03bff941-c3dd-415d-81a6-70d2120d3475';
    v_ids       uuid[];
    v_n         int;
BEGIN
    -- 1. Animais de teste: só os que já estão em exclusão lógica.
    SELECT array_agg(id) INTO v_ids
      FROM public.animais
     WHERE tenant_id = v_tenant
       AND deleted_at IS NOT NULL
       AND (brinco LIKE 'ZZB-%' OR brinco LIKE 'ZZC-%' OR brinco LIKE 'COMPRA-0BB55EB2-%');

    IF v_ids IS NULL OR array_length(v_ids, 1) <> 18 THEN
        RAISE EXCEPTION 'Esperava 18 animais ZZB/ZZC em exclusão lógica, achei %. Abortando.',
            coalesce(array_length(v_ids, 1), 0);
    END IF;

    -- 2. Contas a receber dos romaneios de teste (precisam estar PENDENTES).
    DELETE FROM public.contas_receber
     WHERE tenant_id = v_tenant AND romaneio_id = ANY (v_romaneios) AND status = 'PENDENTE';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'contas_receber removidas: % (esperado 2)', v_n;
    IF v_n <> 2 THEN
        RAISE EXCEPTION 'Contas a receber dos romaneios de teste não estão como esperado. Abortando.';
    END IF;

    -- 3. Romaneios de teste (romaneio_historico e romaneios_animais saem em cascata).
    DELETE FROM public.romaneios
     WHERE tenant_id = v_tenant AND id = ANY (v_romaneios)
       AND codigo IN ('RM-2026-0032', 'RM-2026-0033');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'romaneios removidos: % (esperado 2)', v_n;
    IF v_n <> 2 THEN
        RAISE EXCEPTION 'Romaneios de teste não encontrados. Abortando.';
    END IF;

    -- 4. Pesagens e animais de teste.
    DELETE FROM public.pesagens WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'pesagens removidas: % (esperado ~25)', v_n;
    IF v_n > 45 THEN
        RAISE EXCEPTION 'Pesagens demais (%). Abortando.', v_n;
    END IF;

    DELETE FROM public.animais WHERE tenant_id = v_tenant AND id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'animais removidos: % (esperado 18)', v_n;

    -- 5. Pasto de teste (já em exclusão lógica).
    DELETE FROM public.pastos
     WHERE tenant_id = v_tenant AND id = v_pasto AND deleted_at IS NOT NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'pastos removidos: % (esperado 1)', v_n;

    -- 6. Parceiros de teste (cliente dos romaneios e fornecedor das compras).
    DELETE FROM public.parceiros
     WHERE tenant_id = v_tenant
       AND id IN ('b6020fa9-a8d1-49ee-aafa-405df1a8840e', '7e3e1c50-62bb-4d6c-b936-c73620347065');
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'parceiros removidos: % (esperado 2)', v_n;
    IF v_n > 2 THEN
        RAISE EXCEPTION 'Parceiros demais (%). Abortando.', v_n;
    END IF;
END $$;

-- Simulação por padrão. Troque por COMMIT depois de conferir os NOTICE acima.
ROLLBACK;
