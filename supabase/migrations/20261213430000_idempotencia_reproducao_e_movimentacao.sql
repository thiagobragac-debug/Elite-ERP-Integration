-- =============================================================================
-- Fila offline para Reprodução e Movimentação: idempotência no servidor (2026-12-13)
--
-- O trato de nutrição já aceita uma chave (nutricao_idempotencia). Reprodução e remanejamento não:
-- reenviar um evento que chegou ao servidor sem resposta duplicava o evento (e o consumo de
-- fármaco) ou a movimentação. Aqui entra uma tabela genérica de chaves e duas funções que
--   1) reservam a chave (INSERT ... ON CONFLICT DO NOTHING; a 2ª chamada concorrente espera a 1ª);
--   2) chamam a função original NA MESMA TRANSAÇÃO;
--   3) guardam o resultado. Se a original recusar (exceção ou success=false), a reserva some junto
--      e o usuário pode corrigir e reenviar com a mesma chave.
-- Chamar com a mesma chave devolve o resultado guardado, com "duplicado": true, sem refazer nada.
--
-- As funções originais NÃO mudam. Sem policy na tabela: só as funções (SECURITY DEFINER) acessam.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.operacao_idempotencia (
    tenant_id  uuid        NOT NULL,
    chave      text        NOT NULL,
    operacao   text        NOT NULL,
    resultado  jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, chave)
);
ALTER TABLE public.operacao_idempotencia ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.operacao_idempotencia FROM PUBLIC, anon, authenticated;

-- ─── Reprodução: um evento ───────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.register_reproduction_event_idem(
    p_chave          text,
    p_repro_payload  jsonb,
    p_animal_id      uuid,
    p_resultado      text,
    p_produtos       jsonb,
    p_insert_payload jsonb
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_n      int;
    v_id     uuid;
    v_res    jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (v_tenant, p_chave, 'reproducao_evento')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia
         WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    v_id := public.register_reproduction_event(p_repro_payload, p_animal_id, p_resultado, p_produtos, p_insert_payload, NULL);
    v_res := jsonb_build_object('event_id', v_id, 'duplicado', false);
    UPDATE public.operacao_idempotencia SET resultado = v_res WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_res;
END $$;

-- ─── Movimentação: remanejar animais entre lotes ─────────────────────────────────
CREATE OR REPLACE FUNCTION public.relocate_animals_idem(
    p_chave          text,
    p_animal_ids     uuid[],
    p_source_lot_id  uuid,
    p_target_lot_id  uuid,
    p_date           date,
    p_motivo         text,
    p_tenant_id      uuid,
    p_user_id        uuid,
    p_gta_confirmada boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_n      int;
    v_res    jsonb;
    v_out    jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS DISTINCT FROM v_tenant THEN
        RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (v_tenant, p_chave, 'remanejar_animais')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;

    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia
         WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    v_out := public.relocate_animals(p_animal_ids, p_source_lot_id, p_target_lot_id, p_date, p_motivo,
                                     p_tenant_id, p_user_id, p_gta_confirmada);

    IF COALESCE((v_out->>'success')::boolean, false) IS NOT TRUE THEN
        -- recusado sem exceção: não guarda a chave (nada mudou; o usuário corrige e reenvia)
        DELETE FROM public.operacao_idempotencia WHERE tenant_id = v_tenant AND chave = p_chave;
        RETURN v_out;
    END IF;

    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;

REVOKE ALL ON FUNCTION public.register_reproduction_event_idem(text, jsonb, uuid, text, jsonb, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relocate_animals_idem(text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reproduction_event_idem(text, jsonb, uuid, text, jsonb, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.relocate_animals_idem(text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean) TO authenticated;

NOTIFY pgrst, 'reload schema';
