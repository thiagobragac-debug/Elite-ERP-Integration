-- =============================================================================
-- Romaneios: dados da chegada (data, peso, mortes no transporte)
--
-- Antes, concluir só marcava data_chegada = hoje e mudava o status dos animais.
-- Não havia como registrar a pesagem na chegada (quebra de peso) nem os animais
-- que morreram no transporte (que entravam como ABATIDO/VENDIDO/TRANSFERIDO).
--
-- conclude_romaneio ganha o 4º parâmetro opcional p_chegada (jsonb), então quem
-- ainda chama com 3 argumentos continua funcionando:
--   { "data_chegada": "YYYY-MM-DD",       -- entre a data do embarque e hoje
--     "peso_chegada_kg": 12345.5,          -- peso total na chegada (opcional)
--     "animais_mortos": ["<uuid>", ...],   -- animais DESTE romaneio mortos no transporte
--     "observacao": "texto" }              -- opcional, até 300 caracteres
-- Animais mortos viram MORTO (não vendidos/abatidos/transferidos).
--
-- Mantém a guarda de permissão (fn_pode_modulo, 'write') da migration 170000.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

ALTER TABLE public.romaneios
    ADD COLUMN IF NOT EXISTS peso_chegada_kg    numeric,
    ADD COLUMN IF NOT EXISTS mortos_qtd         integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS observacao_chegada text;

ALTER TABLE public.romaneios DROP CONSTRAINT IF EXISTS romaneios_chegada_chk;
ALTER TABLE public.romaneios
    ADD CONSTRAINT romaneios_chegada_chk
    CHECK ((peso_chegada_kg IS NULL OR peso_chegada_kg > 0) AND mortos_qtd >= 0) NOT VALID;

-- Histórico: a conclusão passa a dizer quantos animais morreram no transporte.
CREATE OR REPLACE FUNCTION public.log_romaneio_status_change()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (NEW.id, NEW.tenant_id, NULL, NEW.status, auth.uid(), 'Criação de romaneio');
    ELSIF TG_OP = 'UPDATE' AND OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (
            NEW.id, NEW.tenant_id, OLD.status, NEW.status, auth.uid(),
            CASE
                WHEN NEW.status = 'Cancelado' AND NEW.motivo_cancelamento IS NOT NULL
                    THEN 'Cancelado: ' || NEW.motivo_cancelamento
                WHEN NEW.status = 'Em Trânsito' THEN 'Saída da fazenda confirmada'
                WHEN NEW.status = 'Concluído' AND coalesce(NEW.mortos_qtd, 0) > 0
                    THEN 'Chegada ao destino confirmada — ' || NEW.mortos_qtd || ' animal(is) morto(s) no transporte'
                WHEN NEW.status = 'Concluído'   THEN 'Chegada ao destino confirmada'
                ELSE 'Alteração de status'
            END
        );
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP FUNCTION IF EXISTS public.conclude_romaneio(uuid, text, uuid);

CREATE OR REPLACE FUNCTION public.conclude_romaneio(
    p_id uuid,
    p_tipo_destino text,
    p_tenant_id uuid,
    p_chegada jsonb DEFAULT NULL
) RETURNS void AS $$
DECLARE
    v_auth_tenant uuid;
    v_destino     text;
    v_data_emb    date;
    v_qtd         integer;
    novo_status   text;
    v_chegada     date;
    v_peso        numeric;
    v_obs         text;
    v_mortos      uuid[] := '{}';
    v_mortos_ok   integer := 0;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir romaneios.';
    END IF;

    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT tipo_destino, data, animais_qtd INTO v_destino, v_data_emb, v_qtd
    FROM romaneios
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Em Trânsito'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Em Trânsito.';
    END IF;

    -- p_tipo_destino (vindo do navegador) é ignorado: vale o que foi gravado no embarque.
    IF v_destino IS NULL THEN
        RAISE EXCEPTION 'Este romaneio é anterior ao campo "Tipo de destino". Edite o romaneio e informe o destino (Abate, Venda ou Transferência) antes de concluir.';
    END IF;

    -- Dados da chegada (todos opcionais; sem eles vale o comportamento antigo).
    v_chegada := coalesce(nullif(p_chegada->>'data_chegada', '')::date, CURRENT_DATE);
    IF v_chegada > CURRENT_DATE THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.';
    END IF;
    IF v_data_emb IS NOT NULL AND v_chegada < v_data_emb THEN
        RAISE EXCEPTION 'A data de chegada não pode ser anterior à data do embarque (%).', to_char(v_data_emb, 'DD/MM/YYYY');
    END IF;

    v_peso := nullif(p_chegada->>'peso_chegada_kg', '')::numeric;
    IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > 1500 * greatest(coalesce(v_qtd, 1), 1)) THEN
        RAISE EXCEPTION 'Peso na chegada inválido: informe o peso total do lote em kg (maior que zero).';
    END IF;

    v_obs := nullif(btrim(coalesce(p_chegada->>'observacao', '')), '');
    IF v_obs IS NOT NULL AND char_length(v_obs) > 300 THEN
        RAISE EXCEPTION 'A observação da chegada deve ter no máximo 300 caracteres.';
    END IF;

    IF jsonb_typeof(p_chegada->'animais_mortos') = 'array' THEN
        SELECT coalesce(array_agg(DISTINCT e::uuid), '{}') INTO v_mortos
        FROM jsonb_array_elements_text(p_chegada->'animais_mortos') AS t(e);
    END IF;

    IF coalesce(array_length(v_mortos, 1), 0) > 0 THEN
        SELECT count(*) INTO v_mortos_ok
        FROM animais
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
        IF v_mortos_ok <> array_length(v_mortos, 1) THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a este romaneio (ou já foi baixado).';
        END IF;
        IF v_mortos_ok >= coalesce(v_qtd, 0) AND coalesce(v_qtd, 0) > 0 THEN
            RAISE NOTICE 'Todos os animais do romaneio foram informados como mortos.';
        END IF;
    END IF;

    novo_status := CASE v_destino
        WHEN 'TRANSFERENCIA' THEN 'TRANSFERIDO'
        WHEN 'VENDA'         THEN 'VENDIDO'
        ELSE 'ABATIDO'
    END;

    UPDATE romaneios
    SET status = 'Concluído',
        data_chegada = v_chegada,
        peso_chegada_kg = v_peso,
        mortos_qtd = v_mortos_ok,
        observacao_chegada = v_obs
    WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- Primeiro os mortos; depois os demais recebem o status final do destino.
    IF v_mortos_ok > 0 THEN
        UPDATE animais SET status = 'MORTO'
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    UPDATE animais
    SET status = novo_status
    WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

GRANT EXECUTE ON FUNCTION public.conclude_romaneio(uuid, text, uuid, jsonb) TO authenticated;

NOTIFY pgrst, 'reload schema';
