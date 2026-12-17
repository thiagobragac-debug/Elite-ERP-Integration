-- PCT-31 / REB-45 — castração e desmama na fila offline: envoltórios idempotentes (mesmo modelo de
-- 20270323180000: rpc_baixar_animal_idem / assign_animals_idem). As funções originais
-- (rpc_registrar_castracao, registrar_desmama) NÃO são recriadas: validação, permissão e custo ficam nelas.
-- Mesma chave duas vezes = devolve o resultado guardado com "duplicado": true. Exceção da original
-- (inclui DESMAMA_CONFIRMAR) desfaz também a reserva da chave.
-- Rollback: DROP FUNCTION public.rpc_registrar_castracao_idem(text, uuid, uuid[], date, text, text);
--           DROP FUNCTION public.registrar_desmama_idem(text, uuid, uuid, date, jsonb, uuid, boolean);
-- Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).

CREATE OR REPLACE FUNCTION public.rpc_registrar_castracao_idem(
    p_chave text, p_tenant_id uuid, p_animal_ids uuid[], p_data date, p_metodo text, p_observacao text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE
    v_r   jsonb;
    v_out jsonb;
BEGIN
    v_r := public.idem_reservar_chave(p_tenant_id, p_chave, 'registrar_castracao');
    IF NOT (v_r->>'nova')::boolean THEN
        RETURN (v_r->'resultado') || jsonb_build_object('duplicado', true);
    END IF;
    v_out := public.rpc_registrar_castracao(p_tenant_id, p_animal_ids, p_data, p_metodo, p_observacao);
    PERFORM public.idem_concluir_chave(p_tenant_id, p_chave, COALESCE(v_out, '{}'::jsonb));
    RETURN COALESCE(v_out, '{}'::jsonb) || jsonb_build_object('duplicado', false);
END $$;

CREATE OR REPLACE FUNCTION public.registrar_desmama_idem(
    p_chave text, p_tenant_id uuid, p_fazenda_id uuid, p_data date, p_itens jsonb,
    p_lote_destino_id uuid DEFAULT NULL, p_forcar boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE
    v_r   jsonb;
    v_out jsonb;
BEGIN
    v_r := public.idem_reservar_chave(p_tenant_id, p_chave, 'registrar_desmama');
    IF NOT (v_r->>'nova')::boolean THEN
        RETURN (v_r->'resultado') || jsonb_build_object('duplicado', true);
    END IF;
    v_out := public.registrar_desmama(p_tenant_id, p_fazenda_id, p_data, p_itens, p_lote_destino_id, p_forcar);
    PERFORM public.idem_concluir_chave(p_tenant_id, p_chave, COALESCE(v_out, '{}'::jsonb));
    RETURN COALESCE(v_out, '{}'::jsonb) || jsonb_build_object('duplicado', false);
END $$;

REVOKE ALL ON FUNCTION public.rpc_registrar_castracao_idem(text, uuid, uuid[], date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_castracao_idem(text, uuid, uuid[], date, text, text) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.registrar_desmama_idem(text, uuid, uuid, date, jsonb, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_desmama_idem(text, uuid, uuid, date, jsonb, uuid, boolean) TO authenticated, service_role;
