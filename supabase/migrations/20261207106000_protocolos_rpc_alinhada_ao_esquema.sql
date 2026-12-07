-- ============================================================================
-- Protocolos reprodutivos: a RPC de criação nunca funcionou no banco real
-- ----------------------------------------------------------------------------
-- Achado na validação ao vivo (2026-12-06): "Iniciar protocolo" falhava com
-- `column "updated_at" of relation "protocolos_reprodutivos" does not exist`.
-- A RPC `iniciar_protocolo_reprodutivo` usava colunas que não existem:
--   protocolos_reprodutivos.farm_id/updated_at   (o real é fazenda_id, sem updated_at)
--   protocolo_etapas.tipo_acao/instrucao/obrigatorio (não existiam na tabela)
--   eventos_reprodutivos.farm_id/protocolo_id    (o real é fazenda_id + protocolo_etapa_id)
--   sanidade.farm_id                             (o real é fazenda_id)
-- Além disso era SECURITY DEFINER e confiava no p_tenant_id vindo do cliente
-- (criava protocolo/eventos em QUALQUER tenant). Agora valida tenant, fazenda e animais.
--
-- Convenções mantidas: etapa 'ia' -> evento 'IATF'; 'diagnostico' -> 'Palpação'; evento nasce
-- com status 'pending' (= "Agendado" na tela) e só entra na análise do ciclo quando concluído.
-- Etapa 'farmaco' gera sanidade PENDENTE com a referência [PROTOCOLO:<id>].
-- ============================================================================

ALTER TABLE protocolo_etapas
    ADD COLUMN IF NOT EXISTS tipo_acao   text,
    ADD COLUMN IF NOT EXISTS instrucao   text,
    ADD COLUMN IF NOT EXISTS obrigatorio boolean NOT NULL DEFAULT true;

CREATE OR REPLACE FUNCTION iniciar_protocolo_reprodutivo(
    p_tenant_id uuid,
    p_farm_id uuid,
    p_template_id uuid,
    p_nome text,
    p_tipo text,
    p_data_inicio date,
    p_tecnico_resp text,
    p_touro_id uuid,
    p_data_fim_monta date,
    p_observacoes text,
    p_etapas jsonb,
    p_animais uuid[]
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant uuid := auth_helpers.get_auth_tenant();
    v_protocolo_id uuid;
    v_etapa jsonb;
    v_animal_id uuid;
    v_etapa_id uuid;
    v_tipo_evento text;
    v_ref_label text;
    v_qtd int;
BEGIN
    IF v_auth_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;

    IF p_farm_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_farm_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não pertence ao seu tenant.';
    END IF;

    p_animais := COALESCE(p_animais, ARRAY[]::uuid[]);
    p_etapas  := COALESCE(p_etapas, '[]'::jsonb);

    SELECT count(*) INTO v_qtd
      FROM animais
     WHERE id = ANY(p_animais) AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    IF v_qtd <> COALESCE(array_length(p_animais, 1), 0) THEN
        RAISE EXCEPTION 'Há animais inexistentes, excluídos ou de outro tenant na seleção.';
    END IF;

    INSERT INTO protocolos_reprodutivos (
        tenant_id, fazenda_id, template_id, nome, tipo, data_inicio, tecnico_resp,
        touro_id, data_fim_monta, observacoes, status
    ) VALUES (
        v_auth_tenant, p_farm_id, p_template_id, btrim(p_nome), COALESCE(p_tipo, 'IATF'),
        COALESCE(p_data_inicio, CURRENT_DATE), NULLIF(btrim(COALESCE(p_tecnico_resp, '')), ''),
        p_touro_id::text, p_data_fim_monta, NULLIF(btrim(COALESCE(p_observacoes, '')), ''), 'ativo'
    ) RETURNING id INTO v_protocolo_id;

    v_ref_label := '[PROTOCOLO:' || v_protocolo_id || ']';

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        INSERT INTO protocolo_etapas (
            protocolo_id, nome_etapa, dia_relativo, data_prevista, tipo_acao,
            instrucao, obrigatorio, ordem, status
        ) VALUES (
            v_protocolo_id,
            v_etapa->>'nome_etapa',
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            (v_etapa->>'data_prevista')::date,
            v_etapa->>'tipo_acao',
            v_etapa->>'instrucao',
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            COALESCE((v_etapa->>'ordem')::int, 0),
            'pendente'
        ) RETURNING id INTO v_etapa_id;

        v_tipo_evento := CASE v_etapa->>'tipo_acao'
            WHEN 'ia' THEN 'IATF'
            WHEN 'diagnostico' THEN 'Palpação'
            ELSE NULL
        END;

        FOREACH v_animal_id IN ARRAY p_animais
        LOOP
            IF v_tipo_evento IS NOT NULL THEN
                INSERT INTO eventos_reprodutivos (
                    tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento,
                    data_evento, status, observacoes, tecnico
                ) VALUES (
                    v_auth_tenant, p_farm_id, v_animal_id, v_etapa_id, v_tipo_evento,
                    (v_etapa->>'data_prevista')::date, 'pending',
                    (v_etapa->>'nome_etapa') || ' — ' || v_ref_label,
                    NULLIF(btrim(COALESCE(p_tecnico_resp, '')), '')
                );
            END IF;

            IF v_etapa->>'tipo_acao' = 'farmaco' THEN
                INSERT INTO sanidade (
                    tenant_id, fazenda_id, animal_id, titulo, tipo, produto, data_manejo,
                    status, observacao, veterinario
                ) VALUES (
                    v_auth_tenant, p_farm_id, v_animal_id, v_etapa->>'nome_etapa', 'medicamento',
                    NULLIF(SPLIT_PART(COALESCE(v_etapa->>'instrucao', ''), E'\n', 1), ''),
                    (v_etapa->>'data_prevista')::date, 'PENDENTE',
                    'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label,
                    NULLIF(btrim(COALESCE(p_tecnico_resp, '')), '')
                );
            END IF;
        END LOOP;
    END LOOP;

    INSERT INTO protocolo_animais (protocolo_id, animal_id, lote_id)
    SELECT v_protocolo_id, a.id, a.lote_id
      FROM animais a
     WHERE a.id = ANY(p_animais) AND a.tenant_id = v_auth_tenant;

    RETURN jsonb_build_object('success', true, 'protocolo_id', v_protocolo_id);
END;
$$;

REVOKE ALL ON FUNCTION iniciar_protocolo_reprodutivo(uuid, uuid, uuid, text, text, date, text, uuid, date, text, jsonb, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION iniciar_protocolo_reprodutivo(uuid, uuid, uuid, text, text, date, text, uuid, date, text, jsonb, uuid[]) TO authenticated;
