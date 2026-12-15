-- PCT-36 (FRO-13 + FRO-14) — OS da frota.
-- FRO-13: concluir OS passa a exigir responsável e, na preventiva, a leitura do medidor, também no
--   servidor (antes era só a tela; o quadro de arrastar concluía sem nada disso).
-- FRO-14: checklist reprovado agora (a) considera também a OS "aguardando peças" como OS aberta,
--   (b) acrescenta os itens críticos novos à descrição da OS existente (o comentário já prometia isso).
-- Partiu da definição viva (pg_get_functiondef de 15/12/2026). Idempotente.

CREATE OR REPLACE FUNCTION public.fn_manutencao_frota_normaliza()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
BEGIN
    v_status := public.fn_os_status_canonico(NEW.status);
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Status de ordem de serviço desconhecido: "%". Use: aberta, na oficina, aguardando peças, concluída ou cancelada.', NEW.status
            USING ERRCODE = '22023';
    END IF;
    NEW.status := v_status;

    NEW.tipo := public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(NEW.tipo), ''), NEW.tipo_manutencao));
    NEW.tipo_manutencao := NEW.tipo;

    IF NEW.maquina_id IS NULL THEN
        RAISE EXCEPTION 'Selecione a máquina ou veículo da ordem de serviço.' USING ERRCODE = '23502';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'A máquina da ordem de serviço não pertence a este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.valor_medidor IS NOT NULL AND NEW.valor_medidor < 0 THEN
        RAISE EXCEPTION 'A leitura do medidor não pode ser negativa.' USING ERRCODE = '22023';
    END IF;

    -- ── custo: três parcelas; o total é sempre a soma ──
    IF TG_OP = 'INSERT' THEN
        NEW.custo_pecas_estoque := 0;   -- nasce sem peças; quem soma é o gatilho dos itens
        IF NEW.custo_pecas_externas IS NULL AND NEW.custo_mao_obra IS NULL THEN
            NEW.custo_pecas_externas := COALESCE(NEW.custo, 0);   -- quem informa só o total
        END IF;
    ELSE
        -- a parcela do estoque só muda pelo gatilho dos itens (comando interno)
        IF pg_trigger_depth() = 1 THEN
            NEW.custo_pecas_estoque := OLD.custo_pecas_estoque;
        END IF;
        -- quem altera só o total: a diferença vai para a parcela de fora
        IF NEW.custo IS DISTINCT FROM OLD.custo
           AND NEW.custo_pecas_externas IS NOT DISTINCT FROM OLD.custo_pecas_externas
           AND NEW.custo_mao_obra IS NOT DISTINCT FROM OLD.custo_mao_obra
           AND NEW.custo_pecas_estoque IS NOT DISTINCT FROM OLD.custo_pecas_estoque THEN
            NEW.custo_pecas_externas := GREATEST(
                COALESCE(NEW.custo, 0) - COALESCE(NEW.custo_mao_obra, 0) - COALESCE(NEW.custo_pecas_estoque, 0), 0);
        END IF;
    END IF;
    NEW.custo_pecas_externas := COALESCE(NEW.custo_pecas_externas, 0);
    NEW.custo_mao_obra := COALESCE(NEW.custo_mao_obra, 0);
    NEW.custo_pecas_estoque := COALESCE(NEW.custo_pecas_estoque, 0);
    IF NEW.custo_pecas_externas < 0 OR NEW.custo_mao_obra < 0 OR COALESCE(NEW.custo, 0) < 0 THEN
        RAISE EXCEPTION 'O custo da ordem de serviço não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    NEW.custo := NEW.custo_pecas_estoque + NEW.custo_pecas_externas + NEW.custo_mao_obra;

    IF NEW.status = 'completed' THEN
        -- PCT-36 (FRO-13): quem conclui informa o responsável; preventiva concluída zera a contagem
        -- do plano com a leitura do medidor, então a leitura é obrigatória. Só na passagem para
        -- "concluída" (OS já concluída continua editável).
        IF TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM 'completed' THEN
            IF NULLIF(btrim(COALESCE(NEW.responsavel, '')), '') IS NULL THEN
                RAISE EXCEPTION 'Informe o responsável pela conclusão da ordem de serviço.' USING ERRCODE = '22023';
            END IF;
            IF NEW.tipo = 'preventiva' AND NEW.valor_medidor IS NULL THEN
                RAISE EXCEPTION 'Informe a leitura do horímetro/hodômetro para concluir a manutenção preventiva.' USING ERRCODE = '22023';
            END IF;
        END IF;
        NEW.data_fim := COALESCE(NEW.data_fim, now());
        IF NEW.data_fim::date < NEW.data_inicio THEN
            RAISE EXCEPTION 'A data de conclusão (%) não pode ser anterior à data de início (%).',
                to_char(NEW.data_fim, 'DD/MM/YYYY'), to_char(NEW.data_inicio, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    ELSE
        NEW.data_fim := NULL;   -- OS reaberta ou cancelada não tem data de conclusão
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_abre_os()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_descricao text;
    v_itens text;
    v_os uuid;
    v_linha text;
BEGIN
    IF NEW.status <> 'BLOQUEIO' THEN
        RETURN NEW;
    END IF;

    SELECT m.status INTO v_status FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF v_status = 'inactive' THEN
        RETURN NEW;
    END IF;

    SELECT string_agg(i->>'item', ', ')
      INTO v_itens
      FROM jsonb_array_elements(NEW.itens) i
     WHERE (i->>'ok')::boolean = false AND COALESCE((i->>'critico')::boolean, false);

    -- já existe OS corretiva da máquina vinda de checklist (inclusive aguardando peças): a falha
    -- nova entra nela, sem repetir texto idêntico, em vez de abrir uma segunda OS
    SELECT o.id INTO v_os
      FROM public.manutencao_frota o
     WHERE o.maquina_id = NEW.maquina_id AND o.checklist_id IS NOT NULL
       AND o.tipo = 'corretiva' AND o.status IN ('open', 'in_progress', 'waiting_parts')
     ORDER BY o.data_inicio DESC, o.created_at DESC LIMIT 1;
    IF v_os IS NOT NULL THEN
        v_linha := to_char(NEW.data, 'DD/MM') || ': ' || COALESCE(v_itens, 'item crítico reprovado');
        UPDATE public.manutencao_frota o
           SET descricao = COALESCE(o.descricao, '') || E'\n' || v_linha
         WHERE o.id = v_os
           AND position(v_linha in COALESCE(o.descricao, '')) = 0;
        RETURN NEW;
    END IF;

    v_descricao := 'Checklist reprovado: ' || v_itens
                   || COALESCE(' — ' || NULLIF(btrim(NEW.observacao), ''), '');

    INSERT INTO public.manutencao_frota (
        tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, checklist_id
    ) VALUES (
        NEW.tenant_id, NEW.fazenda_id, NEW.maquina_id, 'corretiva', v_descricao, NEW.data, 'open',
        NEW.leitura_medidor, NEW.id
    );
    RETURN NEW;
END;
$function$;
