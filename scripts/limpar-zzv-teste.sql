-- Limpeza FÍSICA dos dados de teste "ZZV" da validação ao vivo de 2026-12-08
-- (seca configurável, projeção de abate, lote e validade do frasco). Tenant Elite Agro.
--
-- O que remove: pasto "ZZV Pasto Teste", animais ZZV-1..3 (com pesagens, manejos sanitários e
-- movimentações), o produto "ZZV Vacina Teste" e a chave 'pecuaria' que o teste gravou em
-- fazendas.configuracoes (a fazenda não tinha essa chave antes).
--
-- COMO USAR: termina em ROLLBACK (simulação). Confira a contagem e troque por COMMIT.
--   npx supabase db query --linked -f scripts/limpar-zzv-teste.sql

BEGIN;

DO $$
DECLARE
    v_tenant CONSTANT uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_faz    CONSTANT uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
    v_pasto  CONSTANT uuid := '7eb41edb-82ad-4cdd-8ae1-cfda49bcacca';
    v_prod   CONSTANT uuid := '4a1da2ef-8b2b-4fd4-a662-301392cc5a87';
    v_ids    uuid[];
    v_n      int;
    v_msg    text := '';
BEGIN
    SELECT array_agg(id) INTO v_ids
      FROM public.animais
     WHERE tenant_id = v_tenant AND brinco IN ('ZZV-1', 'ZZV-2', 'ZZV-3');
    IF v_ids IS NULL OR array_length(v_ids, 1) <> 3 THEN
        RAISE EXCEPTION 'Esperava 3 animais ZZV, achei %. Abortando.', coalesce(array_length(v_ids, 1), 0);
    END IF;

    DELETE FROM public.sanidade_animais WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'sanidade_animais=' || v_n || ' ';

    DELETE FROM public.sanidade WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'sanidade=' || v_n || ' ';

    DELETE FROM public.pasto_movimentacoes WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'pasto_mov=' || v_n || ' ';

    DELETE FROM public.pesagens WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'pesagens=' || v_n || ' ';
    IF v_n > 12 THEN RAISE EXCEPTION 'Pesagens demais (%). Abortando.', v_n; END IF;

    DELETE FROM public.historico_movimentacao_animal WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'hist_mov=' || v_n || ' ';

    DELETE FROM public.animais WHERE tenant_id = v_tenant AND id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'animais=' || v_n || ' ';

    DELETE FROM public.pastos WHERE tenant_id = v_tenant AND id = v_pasto AND nome = 'ZZV Pasto Teste';
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'pastos=' || v_n || ' ';

    DELETE FROM public.produtos WHERE tenant_id = v_tenant AND id = v_prod AND nome = 'ZZV Vacina Teste';
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'produtos=' || v_n || ' ';

    UPDATE public.fazendas
       SET configuracoes = configuracoes - 'pecuaria'
     WHERE id = v_faz AND tenant_id = v_tenant
       AND configuracoes->'pecuaria' = '{"mesSecaInicio": 11, "mesSecaFim": 2, "capacidadeSecaPct": 50}'::jsonb;
    GET DIAGNOSTICS v_n = ROW_COUNT; v_msg := v_msg || 'config_restaurada=' || v_n;

    -- Esperado: sanidade_animais=1 sanidade=1 pasto_mov=3 pesagens=6 animais=3 pastos=1 produtos=1 config=1
    RAISE NOTICE '%', v_msg;
    IF current_setting('app.zzv_dry', true) = 'on' THEN
        RAISE EXCEPTION 'SIMULACAO: %', v_msg;
    END IF;
END $$;

-- Simulação por padrão. Troque por COMMIT depois de conferir a contagem.
ROLLBACK;
