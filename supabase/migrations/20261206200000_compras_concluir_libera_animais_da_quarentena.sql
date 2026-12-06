-- =============================================================================
-- Compras de animais: animais ficam em QUARENTENA até a chegada (2026-12-06)
--
-- Decisão do usuário: enquanto a compra está PENDENTE ou EM_TRANSITO os animais ainda
-- não chegaram na fazenda; por isso nascem com status QUARENTENA (e não ATIVO), fora
-- dos números do rebanho ativo. Ao registrar a chegada (CONCLUIDO) eles são liberados:
--   - compra SEM exigência sanitária (exige_quarentena = false) -> animais viram ATIVO
--   - compra COM exigência sanitária (exige_quarentena = true)  -> continuam QUARENTENA
--     (a quarentena sanitária segue o fluxo normal de Sanidade)
--
-- rpc_concluir_compra_animais faz tudo numa transação: libera os animais, grava
-- data_chegada (mantém a já informada) e marca a compra como CONCLUIDO.
--
-- SECURITY INVOKER; exige 'write' em 'bovinocultura' (só com usuário logado) e tenant
-- igual ao do usuário. Idempotente. Aplicar com:
--   npx supabase db query --linked -f <este arquivo>      (NUNCA db push)
-- =============================================================================

CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(
    p_tenant_id    uuid,
    p_lote_id      uuid,
    p_data_chegada date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_status    text;
    v_exige     boolean;
    v_chegada   date;
    v_liberados int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status, coalesce(l.exige_quarentena, false), l.data_chegada
      INTO v_status, v_exige, v_chegada
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) NOT IN ('PENDENTE', 'EM_TRANSITO') THEN
        RAISE EXCEPTION 'Só é possível registrar a chegada de compras Pendentes ou Em Trânsito (status atual: %).', v_status
            USING ERRCODE = 'P0001';
    END IF;

    IF NOT v_exige THEN
        UPDATE public.animais a
           SET status = 'ATIVO'
         WHERE a.tenant_id = p_tenant_id
           AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL
           AND a.status = 'QUARENTENA';
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    UPDATE public.lotes_compra
       SET status = 'CONCLUIDO',
           data_chegada = coalesce(v_chegada, p_data_chegada, current_date)
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('animais_liberados', v_liberados, 'mantidos_em_quarentena', v_exige);
END;
$$;

REVOKE ALL ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_concluir_compra_animais(uuid, uuid, date) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
