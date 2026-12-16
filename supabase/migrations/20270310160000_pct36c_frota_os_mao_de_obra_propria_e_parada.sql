-- PCT-36c (FRO-15): mao de obra da fazenda (horas x R$/h), mecanico e parada em horas na OS.
-- custo = estoque + pecas de fora + mao de obra de terceiros + mao de obra propria; o titulo a pagar continua
-- sendo pecas de fora + terceiros (a propria nao entra). Funcoes recriadas das definicoes vivas.
ALTER TABLE public.manutencao_frota
    ADD COLUMN IF NOT EXISTS mao_obra_propria_horas numeric,
    ADD COLUMN IF NOT EXISTS mao_obra_propria_valor_hora numeric,
    ADD COLUMN IF NOT EXISTS custo_mao_obra_propria numeric NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS mecanico text,
    ADD COLUMN IF NOT EXISTS parada_inicio timestamptz,
    ADD COLUMN IF NOT EXISTS parada_fim timestamptz;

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
           AND NEW.custo_mao_obra_propria IS NOT DISTINCT FROM OLD.custo_mao_obra_propria
           AND NEW.custo_pecas_estoque IS NOT DISTINCT FROM OLD.custo_pecas_estoque THEN
            NEW.custo_pecas_externas := GREATEST(
                COALESCE(NEW.custo, 0) - COALESCE(NEW.custo_mao_obra, 0) - COALESCE(NEW.custo_mao_obra_propria, 0) - COALESCE(NEW.custo_pecas_estoque, 0), 0);
        END IF;
    END IF;
    NEW.custo_pecas_externas := COALESCE(NEW.custo_pecas_externas, 0);
    NEW.custo_mao_obra := COALESCE(NEW.custo_mao_obra, 0);
    NEW.custo_pecas_estoque := COALESCE(NEW.custo_pecas_estoque, 0);
    -- PCT-36c (FRO-15): mao de obra da fazenda = horas x valor/hora; nao gera titulo a pagar
    IF COALESCE(NEW.mao_obra_propria_horas, 0) < 0 OR COALESCE(NEW.mao_obra_propria_valor_hora, 0) < 0 THEN
        RAISE EXCEPTION 'As horas e o valor/hora da mão de obra própria não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    IF NEW.mao_obra_propria_horas IS NOT NULL OR NEW.mao_obra_propria_valor_hora IS NOT NULL THEN
        NEW.custo_mao_obra_propria := round(COALESCE(NEW.mao_obra_propria_horas, 0) * COALESCE(NEW.mao_obra_propria_valor_hora, 0), 2);
    END IF;
    NEW.custo_mao_obra_propria := COALESCE(NEW.custo_mao_obra_propria, 0);
    IF NEW.parada_inicio IS NOT NULL AND NEW.parada_fim IS NOT NULL AND NEW.parada_fim < NEW.parada_inicio THEN
        RAISE EXCEPTION 'O fim da parada não pode ser antes do início.' USING ERRCODE = '22023';
    END IF;
    IF NEW.custo_pecas_externas < 0 OR NEW.custo_mao_obra < 0 OR COALESCE(NEW.custo, 0) < 0 THEN
        RAISE EXCEPTION 'O custo da ordem de serviço não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    NEW.custo := NEW.custo_pecas_estoque + NEW.custo_pecas_externas + NEW.custo_mao_obra + NEW.custo_mao_obra_propria;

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

CREATE OR REPLACE FUNCTION public.concluir_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_res jsonb := '{}'::jsonb;
BEGIN
    IF v_id IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Ordem de serviço não informada.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    UPDATE public.manutencao_frota o
       SET status = 'completed',
           custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
           custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
           mao_obra_propria_horas = CASE WHEN payload ? 'mao_obra_propria_horas' THEN NULLIF(payload->>'mao_obra_propria_horas', '')::numeric ELSE o.mao_obra_propria_horas END,
           mao_obra_propria_valor_hora = CASE WHEN payload ? 'mao_obra_propria_valor_hora' THEN NULLIF(payload->>'mao_obra_propria_valor_hora', '')::numeric ELSE o.mao_obra_propria_valor_hora END,
           mecanico = CASE WHEN payload ? 'mecanico' THEN NULLIF(btrim(COALESCE(payload->>'mecanico', '')), '') ELSE o.mecanico END,
           parada_inicio = CASE WHEN payload ? 'parada_inicio' THEN NULLIF(payload->>'parada_inicio', '')::timestamptz ELSE o.parada_inicio END,
           parada_fim = CASE WHEN payload ? 'parada_fim' THEN NULLIF(payload->>'parada_fim', '')::timestamptz ELSE o.parada_fim END,
           data_fim = COALESCE(NULLIF(payload->>'data_fim', '')::timestamptz, now()),
           valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
           responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END
     WHERE o.id = v_id AND o.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para concluí-la.' USING ERRCODE = '42501';
    END IF;

    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_res := public.gerar_conta_pagar_manutencao(
            v_id, v_tenant,
            NULLIF(payload->'conta_pagar'->>'fornecedor_id', '')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo',
            payload->'conta_pagar'->>'documento',
            NULLIF(payload->'conta_pagar'->>'conta_bancaria_id', '')::uuid);
    END IF;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'conta_pagar_id', v_res->'conta_pagar_id');
END;
$function$;

CREATE OR REPLACE FUNCTION public.salvar_manutencao_frota(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_item jsonb;
    v_manter uuid[] := ARRAY[]::uuid[];
    v_qtd numeric;
    v_com_itens boolean;
BEGIN
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Cliente (tenant) não informado.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.manutencao_frota (
            tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, responsavel, status,
            valor_medidor, custo_pecas_externas, custo_mao_obra
        ) VALUES (
            v_tenant, NULLIF(payload->>'fazenda_id', '')::uuid, NULLIF(payload->>'maquina_id', '')::uuid,
            payload->>'tipo', NULLIF(btrim(COALESCE(payload->>'descricao', '')), ''),
            COALESCE(NULLIF(payload->>'data_inicio', '')::date, (timezone('America/Sao_Paulo', now()))::date),
            NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), COALESCE(payload->>'status', 'open'),
            NULLIF(payload->>'valor_medidor', '')::numeric,
            COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0),
            COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0)
        ) RETURNING id INTO v_id;
    ELSIF NOT EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.id = v_id AND o.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;

    v_com_itens := payload ? 'itens' AND jsonb_typeof(payload->'itens') = 'array';

    -- 1º devolve as peças retiradas da lista
    IF v_com_itens THEN
        SELECT COALESCE(array_agg((e->>'id')::uuid), ARRAY[]::uuid[]) INTO v_manter
          FROM jsonb_array_elements(payload->'itens') e
         WHERE NULLIF(e->>'id', '') IS NOT NULL;

        DELETE FROM public.manutencao_frota_itens i
         WHERE i.manutencao_id = v_id AND i.tenant_id = v_tenant AND NOT (i.id = ANY (v_manter));
    END IF;

    -- 2º atualiza a OS (cancelar devolve o que ainda estiver lançado; reabrir libera novas peças)
    IF NULLIF(payload->>'id', '') IS NOT NULL THEN
        UPDATE public.manutencao_frota o
           SET maquina_id = COALESCE(NULLIF(payload->>'maquina_id', '')::uuid, o.maquina_id),
               tipo = COALESCE(payload->>'tipo', o.tipo),
               descricao = CASE WHEN payload ? 'descricao' THEN NULLIF(btrim(COALESCE(payload->>'descricao', '')), '') ELSE o.descricao END,
               data_inicio = COALESCE(NULLIF(payload->>'data_inicio', '')::date, o.data_inicio),
               responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END,
               status = COALESCE(payload->>'status', o.status),
               valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
               custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
               custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
               mao_obra_propria_horas = CASE WHEN payload ? 'mao_obra_propria_horas' THEN NULLIF(payload->>'mao_obra_propria_horas', '')::numeric ELSE o.mao_obra_propria_horas END,
               mao_obra_propria_valor_hora = CASE WHEN payload ? 'mao_obra_propria_valor_hora' THEN NULLIF(payload->>'mao_obra_propria_valor_hora', '')::numeric ELSE o.mao_obra_propria_valor_hora END,
               mecanico = CASE WHEN payload ? 'mecanico' THEN NULLIF(btrim(COALESCE(payload->>'mecanico', '')), '') ELSE o.mecanico END,
               parada_inicio = CASE WHEN payload ? 'parada_inicio' THEN NULLIF(payload->>'parada_inicio', '')::timestamptz ELSE o.parada_inicio END,
               parada_fim = CASE WHEN payload ? 'parada_fim' THEN NULLIF(payload->>'parada_fim', '')::timestamptz ELSE o.parada_fim END
         WHERE o.id = v_id AND o.tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para alterá-la.' USING ERRCODE = '42501';
        END IF;
    END IF;

    -- 3º baixa as peças novas (OS cancelada não recebe peça)
    IF v_com_itens
       AND (SELECT o.status FROM public.manutencao_frota o WHERE o.id = v_id) IS DISTINCT FROM 'cancelled' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
            CONTINUE WHEN NULLIF(v_item->>'id', '') IS NOT NULL;
            CONTINUE WHEN NULLIF(v_item->>'produto_id', '') IS NULL;
            v_qtd := NULLIF(v_item->>'quantidade', '')::numeric;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Informe a quantidade de cada peça (maior que zero).' USING ERRCODE = '22023';
            END IF;
            IF NULLIF(v_item->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde cada peça sai.' USING ERRCODE = '22023';
            END IF;
            INSERT INTO public.manutencao_frota_itens (tenant_id, manutencao_id, produto_id, deposito_id, quantidade)
            VALUES (v_tenant, v_id, (v_item->>'produto_id')::uuid, (v_item->>'deposito_id')::uuid, v_qtd);
        END LOOP;
    END IF;

    RETURN (SELECT jsonb_build_object('success', true, 'id', o.id, 'custo', o.custo,
                                      'custo_pecas_estoque', o.custo_pecas_estoque)
              FROM public.manutencao_frota o WHERE o.id = v_id);
END;
$function$;
