-- =============================================================================
-- PCT-31 / REB-45 — idempotência para os lançamentos de campo que ficam na fila offline do celular:
-- baixa de animal, associação de animais a lote e troca de pasto do lote inteiro.
-- (A troca de pasto por animais, `mover_animais_de_pasto`, e o remanejamento, `relocate_animals_idem`,
--  JÁ têm chave; só falta o executor de fila no app.)
--
-- Por que ENVOLTÓRIOS (`*_idem`) e não recriar as funções existentes: `assign_animals` e
-- `mover_lote_de_pasto` são recriadas por outros pacotes (PCT-19 lotes/pastos); `rpc_baixar_animal` é
-- SECURITY INVOKER e não pode escrever no livro de chaves (sem grant). Os envoltórios não mexem em
-- nenhuma regra: validação, permissão (fn_pode_modulo / fn_tenant_autorizado), exige_fazenda
-- (/*pct05-fazenda*/), custo e histórico continuam EXATAMENTE nas funções originais, que seguem
-- funcionando com as assinaturas antigas. Modelo: `relocate_animals_idem`.
--
-- Mesma chave duas vezes = devolve o resultado guardado com "duplicado": true, sem refazer nada.
-- Recusa sem exceção (success=false) NÃO guarda a chave (nada mudou; o usuário corrige e reenvia).
-- Exceção da função original desfaz tudo, inclusive a reserva da chave (mesma transação).
--
-- Reaproveita o livro `public.operacao_idempotencia` (migration 20261213430000; sem policy: só as
-- funções SECURITY DEFINER abaixo mexem nele).
-- Atenção: NUNCA aplicar com `supabase db push`. Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ─── Livro de chaves: três auxiliares SECURITY DEFINER ───────────────────────────
CREATE OR REPLACE FUNCTION public.idem_reservar_chave(p_tenant_id uuid, p_chave text, p_operacao text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_n   int;
    v_op  text;
    v_res jsonb;
BEGIN
    IF auth.uid() IS NULL OR auth_helpers.get_auth_tenant() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (p_tenant_id, p_chave, p_operacao)
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 1 THEN
        RETURN jsonb_build_object('nova', true);
    END IF;

    SELECT operacao, resultado INTO v_op, v_res FROM public.operacao_idempotencia
     WHERE tenant_id = p_tenant_id AND chave = p_chave;
    IF v_op IS DISTINCT FROM p_operacao THEN
        RAISE EXCEPTION 'Esta chave já foi usada em outra operação.';
    END IF;
    RETURN jsonb_build_object('nova', false, 'resultado', COALESCE(v_res, '{}'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.idem_concluir_chave(p_tenant_id uuid, p_chave text, p_resultado jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
    IF auth.uid() IS NULL OR p_tenant_id IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    UPDATE public.operacao_idempotencia SET resultado = p_resultado
     WHERE tenant_id = p_tenant_id AND chave = p_chave;
END $$;

CREATE OR REPLACE FUNCTION public.idem_liberar_chave(p_tenant_id uuid, p_chave text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
    IF auth.uid() IS NULL OR p_tenant_id IS NULL OR NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    DELETE FROM public.operacao_idempotencia
     WHERE tenant_id = p_tenant_id AND chave = p_chave AND resultado IS NULL;
END $$;

-- ─── Baixa de animal ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_baixar_animal_idem(
    p_chave text, p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date,
    p_motivo text DEFAULT NULL, p_causa text DEFAULT NULL, p_peso_kg numeric DEFAULT NULL,
    p_valor numeric DEFAULT NULL, p_documento text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE
    v_r   jsonb;
    v_out jsonb;
BEGIN
    v_r := public.idem_reservar_chave(p_tenant_id, p_chave, 'baixar_animal');
    IF NOT (v_r->>'nova')::boolean THEN
        RETURN (v_r->'resultado') || jsonb_build_object('duplicado', true);
    END IF;
    -- a função original recusa por EXCEPTION (desfaz também a reserva da chave)
    v_out := public.rpc_baixar_animal(p_tenant_id, p_animal_ids, p_tipo, p_data, p_motivo, p_causa,
                                      p_peso_kg, p_valor, p_documento);
    PERFORM public.idem_concluir_chave(p_tenant_id, p_chave, v_out);
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;

-- ─── Associar animais (sem lote) a um lote ───────────────────────────────────────
CREATE OR REPLACE FUNCTION public.assign_animals_idem(
    p_chave text, p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text,
    p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE
    v_r   jsonb;
    v_out jsonb;
BEGIN
    v_r := public.idem_reservar_chave(p_tenant_id, p_chave, 'assign_animals');
    IF NOT (v_r->>'nova')::boolean THEN
        RETURN (v_r->'resultado') || jsonb_build_object('duplicado', true);
    END IF;
    v_out := public.assign_animals(p_animal_ids, p_target_lot_id, p_date, p_motivo, p_tenant_id, p_user_id,
                                   p_manter_pasto);
    IF COALESCE((v_out->>'success')::boolean, false) IS NOT TRUE THEN
        PERFORM public.idem_liberar_chave(p_tenant_id, p_chave);
        RETURN v_out;
    END IF;
    PERFORM public.idem_concluir_chave(p_tenant_id, p_chave, v_out);
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;

-- ─── Trocar o lote inteiro de pasto ──────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.mover_lote_de_pasto_idem(
    p_chave text, p_lote_id uuid, p_pasto_destino uuid, p_data date, p_motivo text,
    p_altura_saida_cm numeric DEFAULT NULL, p_altura_entrada_cm numeric DEFAULT NULL,
    p_origem_descanso boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid;
    v_r      jsonb;
    v_out    jsonb;
BEGIN
    SELECT tenant_id INTO v_tenant FROM public.lotes WHERE id = p_lote_id AND deleted_at IS NULL;
    IF v_tenant IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Lote não encontrado ou sem permissão.');
    END IF;
    v_r := public.idem_reservar_chave(v_tenant, p_chave, 'mover_lote_de_pasto');
    IF NOT (v_r->>'nova')::boolean THEN
        RETURN (v_r->'resultado') || jsonb_build_object('duplicado', true);
    END IF;
    v_out := public.mover_lote_de_pasto(p_lote_id, p_pasto_destino, p_data, p_motivo, p_altura_saida_cm,
                                        p_altura_entrada_cm, p_origem_descanso);
    IF COALESCE((v_out->>'success')::boolean, false) IS NOT TRUE THEN
        PERFORM public.idem_liberar_chave(v_tenant, p_chave);
        RETURN v_out;
    END IF;
    PERFORM public.idem_concluir_chave(v_tenant, p_chave, v_out);
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;

-- ─── Acesso: só usuário logado (nada para anon / PUBLIC) ─────────────────────────
REVOKE ALL ON FUNCTION public.idem_reservar_chave(uuid, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.idem_concluir_chave(uuid, text, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.idem_liberar_chave(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_baixar_animal_idem(text, uuid, uuid[], text, date, text, text, numeric, numeric, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assign_animals_idem(text, uuid[], uuid, date, text, uuid, uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mover_lote_de_pasto_idem(text, uuid, uuid, date, text, numeric, numeric, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.idem_reservar_chave(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.idem_concluir_chave(uuid, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.idem_liberar_chave(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rpc_baixar_animal_idem(text, uuid, uuid[], text, date, text, text, numeric, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_animals_idem(text, uuid[], uuid, date, text, uuid, uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mover_lote_de_pasto_idem(text, uuid, uuid, date, text, numeric, numeric, boolean) TO authenticated;
