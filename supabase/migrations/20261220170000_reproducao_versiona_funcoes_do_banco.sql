-- PCT-10 · REP-10 — Versiona funções de Reprodução/Protocolos que existiam só no banco vivo.
-- Definições copiadas do banco vivo em 09/12/2026 (pg_get_functiondef), sem mudança de comportamento:
--   * register_reproduction_events_batch: usada pelo botão "Lançar em lote" (BatchReproModal);
--     SECURITY INVOKER — as travas de perfil/tenant ficam em register_reproduction_event.
--   * rpc_execute_protocol_step: versão antiga de execução de etapa de protocolo; o app hoje chama
--     executar_etapa_protocolo (sem uso no código). Mantida aqui só para o ambiente novo ser igual ao
--     vivo; avaliar remoção depois.
-- Permissões: sem PUBLIC/anon; só usuário logado (e service_role).

CREATE OR REPLACE FUNCTION public.register_reproduction_events_batch(p_eventos jsonb, p_insert_payload jsonb)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_total INT := 0;
BEGIN
    IF p_eventos IS NULL OR jsonb_typeof(p_eventos) <> 'array' OR jsonb_array_length(p_eventos) = 0 THEN
        RAISE EXCEPTION 'Nenhum evento informado para o lote.';
    END IF;
    IF jsonb_array_length(p_eventos) > 500 THEN
        RAISE EXCEPTION 'Lote muito grande (máximo 500 matrizes por lançamento).';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_eventos)
    LOOP
        PERFORM public.register_reproduction_event(
            v_item - 'animal_id',
            (v_item->>'animal_id')::UUID,
            v_item->>'resultado',
            '[]'::jsonb,
            p_insert_payload,
            NULL
        );
        v_total := v_total + 1;
    END LOOP;

    RETURN v_total;
END;
$function$
;

CREATE OR REPLACE FUNCTION public.rpc_execute_protocol_step(p_etapa_id uuid, p_tenant_id uuid, p_fazenda_id uuid, p_data_realizada date, p_notas text, p_tipo_evento text, p_observacoes_evento text, p_animais_aplicados uuid[], p_pulados jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
    v_animal_id UUID;
    v_pulado jsonb;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE protocolo_etapas
    SET status = 'realizada', data_realizada = p_data_realizada, notas = p_notas
    WHERE id = p_etapa_id AND status <> 'realizada'
      AND EXISTS (SELECT 1 FROM protocolos_reprodutivos pr
                  WHERE pr.id = protocolo_etapas.protocolo_id AND pr.tenant_id = v_auth_tenant);
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Etapa não encontrada ou já foi executada por outro usuário.';
    END IF;

    IF p_animais_aplicados IS NOT NULL THEN
        FOREACH v_animal_id IN ARRAY p_animais_aplicados
        LOOP
            IF NOT EXISTS (SELECT 1 FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
            END IF;
            INSERT INTO eventos_reprodutivos (
                animal_id, tipo_evento, data_evento, status, observacoes, protocolo_etapa_id, tenant_id, fazenda_id
            ) VALUES (
                v_animal_id, p_tipo_evento, p_data_realizada, 'completed', p_observacoes_evento, p_etapa_id, v_auth_tenant, p_fazenda_id
            );
        END LOOP;
    END IF;

    IF p_pulados IS NOT NULL THEN
        FOR v_pulado IN SELECT * FROM jsonb_array_elements(p_pulados)
        LOOP
            UPDATE protocolo_animais
            SET observacoes = v_pulado->>'motivo'
            WHERE id = (v_pulado->>'protocolo_animal_id')::UUID
              AND EXISTS (SELECT 1 FROM protocolos_reprodutivos pr
                          WHERE pr.id = protocolo_animais.protocolo_id AND pr.tenant_id = v_auth_tenant);
        END LOOP;
    END IF;
END;
$function$
;

REVOKE ALL ON FUNCTION public.register_reproduction_events_batch(jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_reproduction_events_batch(jsonb, jsonb) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.rpc_execute_protocol_step(uuid, uuid, uuid, date, text, text, text, uuid[], jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_execute_protocol_step(uuid, uuid, uuid, date, text, text, text, uuid[], jsonb) TO authenticated, service_role;
