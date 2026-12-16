-- PCT-31 / REB-33 e REB-41
-- REB-33: carência de adubação padrão cai de 30 para 3 dias (adubo de cobertura não tem carência de bula;
-- carência de verdade é a do herbicida/defensivo, já tratada em pastos.carencia_ate). O alerta de
-- "adubação vencida" passa a valer só para pasto com pastos.intervalo_adubacao_dias definido (tela).
-- REB-41: register_pasture_renovation_step passa a (a) recusar insumo sem quantidade ou sem depósito,
-- (b) usar o custo médio decidido pelo razão (o custo digitado no navegador deixa de valer),
-- (c) recalcular o custo da etapa no servidor (insumos + horas x custo/hora da máquina em
-- vw_frota_custo_maquina + serviço de terceiros), (d) ao concluir, gravar pastos.custo_formacao_ha
-- (custo total / área) e data_formacao, e (e) gerar a conta a pagar do serviço de terceiros.
-- Trechos trocados na definição VIVA (15/12/2026).
CREATE OR REPLACE FUNCTION public.fn_carencia_adubacao_dias(p_tenant_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(
    (SELECT CASE
              WHEN (f.configuracoes->'pecuaria'->>'carenciaAdubacaoDias') ~ '^[0-9]+([.][0-9]+)?$'
               AND (f.configuracoes->'pecuaria'->>'carenciaAdubacaoDias')::numeric BETWEEN 0 AND 180
              THEN round((f.configuracoes->'pecuaria'->>'carenciaAdubacaoDias')::numeric)::int
            END
       FROM public.fazendas f
      WHERE f.tenant_id = p_tenant_id
      ORDER BY f.created_at ASC, f.id ASC
      LIMIT 1),
    3);
$function$;

CREATE OR REPLACE FUNCTION public.register_pasture_renovation_step(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_reforma     JSON := p_payload->'reforma';
    v_etapa       JSON := p_payload->'nova_etapa';
    v_reforma_id  UUID;
    v_item        JSON;
    v_pasto_id    UUID := NULLIF(v_reforma->>'pasto_id', '')::UUID;
    v_fazenda_id  UUID;
    v_data_etapa  DATE := COALESCE(NULLIF(v_etapa->>'data_registro', '')::DATE, CURRENT_DATE);
    v_concluida   BOOLEAN := (v_reforma->>'status') = 'concluida';
    v_qtd         NUMERIC;
    v_custo_un    NUMERIC;
    v_insumos     NUMERIC := 0;
    v_itens       JSONB := '[]'::JSONB;
    v_horas       NUMERIC := NULLIF(v_etapa->>'horas_trabalhadas', '')::NUMERIC;
    v_maquina     UUID := NULLIF(v_etapa->>'maquina_id', '')::UUID;
    v_custo_hora  NUMERIC := NULLIF(v_etapa->>'custo_hora', '')::NUMERIC;
    v_servico     NUMERIC := COALESCE(NULLIF(v_etapa->>'servico_terceiros', '')::NUMERIC, 0);
    v_custo_etapa NUMERIC;
    v_area        NUMERIC;
    v_total       NUMERIC;
    v_cat         UUID;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão de escrita em Bovinocultura.';
    END IF;

    IF v_pasto_id IS NULL THEN
        RAISE EXCEPTION 'Pasto não informado para a reforma.';
    END IF;

    -- A fazenda é a do PASTO (o cliente pode mandar NULL no modo global ou outra fazenda).
    SELECT fazenda_id INTO v_fazenda_id
    FROM pastos
    WHERE id = v_pasto_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: pasto não pertence ao tenant da sessão.';
    END IF;
    v_fazenda_id := COALESCE(v_fazenda_id, p_fazenda_id);

    -- Reaproveita a reforma enviada; sem id, reaproveita a em andamento do pasto
    v_reforma_id := NULLIF(v_reforma->>'id', '')::UUID;
    IF v_reforma_id IS NULL THEN
        SELECT id INTO v_reforma_id
        FROM reformas_pasto
        WHERE pasto_id = v_pasto_id AND tenant_id = v_auth_tenant AND status = 'em_andamento'
        ORDER BY created_at DESC
        LIMIT 1;
    END IF;

    IF v_reforma_id IS NOT NULL THEN
        UPDATE reformas_pasto SET
            status            = COALESCE(NULLIF(v_reforma->>'status', ''), status),
            objetivo          = COALESCE(NULLIF(v_reforma->>'objetivo', ''), objetivo),
            analise_v_percent = COALESCE(NULLIF(v_reforma->>'analise_v_percent', '')::NUMERIC, analise_v_percent),
            analise_p_mgdm3   = COALESCE(NULLIF(v_reforma->>'analise_p_mgdm3', '')::NUMERIC, analise_p_mgdm3),
            analise_ca_cmolc  = COALESCE(NULLIF(v_reforma->>'analise_ca_cmolc', '')::NUMERIC, analise_ca_cmolc),
            foto_antes_url    = COALESCE(NULLIF(v_reforma->>'foto_antes_url', ''), foto_antes_url),
            foto_depois_url   = COALESCE(NULLIF(v_reforma->>'foto_depois_url', ''), foto_depois_url),
            observacoes       = COALESCE(NULLIF(v_reforma->>'observacoes', ''), observacoes),
            updated_at        = now()
        WHERE id = v_reforma_id AND tenant_id = v_auth_tenant AND pasto_id = v_pasto_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Reforma não encontrada para este pasto.';
        END IF;
    ELSE
        INSERT INTO reformas_pasto (
            pasto_id, tenant_id, fazenda_id, data_inicio, status, objetivo,
            analise_v_percent, analise_p_mgdm3, analise_ca_cmolc,
            foto_antes_url, foto_depois_url, observacoes
        ) VALUES (
            v_pasto_id, v_auth_tenant, v_fazenda_id,
            COALESCE(NULLIF(v_reforma->>'data_inicio', '')::DATE, v_data_etapa),
            COALESCE(NULLIF(v_reforma->>'status', ''), 'em_andamento'),
            NULLIF(v_reforma->>'objetivo', ''),
            NULLIF(v_reforma->>'analise_v_percent', '')::NUMERIC,
            NULLIF(v_reforma->>'analise_p_mgdm3', '')::NUMERIC,
            NULLIF(v_reforma->>'analise_ca_cmolc', '')::NUMERIC,
            NULLIF(v_reforma->>'foto_antes_url', ''),
            NULLIF(v_reforma->>'foto_depois_url', ''),
            NULLIF(v_reforma->>'observacoes', '')
        ) RETURNING id INTO v_reforma_id;
    END IF;

    -- Baixa de estoque dos insumos (na data da etapa, na fazenda do pasto). O custo unitário é o custo
    -- médio do depósito, decidido pelo razão no INSERT (o valor do navegador é ignorado).
    IF json_typeof(v_etapa->'itens_consumidos') = 'array' THEN
        FOR v_item IN SELECT * FROM json_array_elements(v_etapa->'itens_consumidos')
        LOOP
            IF NULLIF(v_item->>'produto_id', '') IS NOT NULL THEN
                v_qtd := COALESCE(NULLIF(v_item->>'quantidade', '')::NUMERIC, 0);
                IF v_qtd <= 0 THEN
                    RAISE EXCEPTION 'Informe a quantidade usada de cada insumo da etapa (maior que zero).';
                END IF;
                IF NULLIF(v_item->>'deposito_id', '') IS NULL THEN
                    RAISE EXCEPTION 'Informe o depósito de onde sai cada insumo da etapa.';
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda_id, (v_item->>'produto_id')::UUID,
                    (v_item->>'deposito_id')::UUID, 'SAIDA',
                    v_qtd, 0, v_data_etapa, 'REFORMA_PASTO', 'Sistema Automático'
                ) RETURNING custo_unitario INTO v_custo_un;
                v_custo_un := COALESCE(v_custo_un, 0);
                v_insumos := v_insumos + round(v_qtd * v_custo_un, 2);
                v_itens := v_itens || jsonb_build_array(
                    (v_item::JSONB) || jsonb_build_object('valor_unitario', v_custo_un));
            END IF;
        END LOOP;
    END IF;

    -- Custo da máquina: o custo/hora vem do servidor (vw_frota_custo_maquina); sem máquina cadastrada
    -- vale o custo/hora informado (mão de obra ou serviço próprio).
    IF v_maquina IS NOT NULL THEN
        SELECT c.custo_hora INTO v_custo_hora
          FROM vw_frota_custo_maquina c
         WHERE c.maquina_id = v_maquina AND c.tenant_id = v_auth_tenant AND c.custo_hora IS NOT NULL;
        v_custo_hora := COALESCE(v_custo_hora, NULLIF(v_etapa->>'custo_hora', '')::NUMERIC, 0);
    END IF;
    IF v_servico < 0 THEN
        RAISE EXCEPTION 'O serviço de terceiros não pode ser negativo.';
    END IF;
    v_custo_etapa := round(v_insumos + COALESCE(v_horas, 0) * COALESCE(v_custo_hora, 0) + v_servico, 2);

    INSERT INTO reforma_etapas (
        tenant_id, reforma_id, tipo_etapa, data_registro, maquina_id,
        horas_trabalhadas, custo_hora, itens_consumidos, custo_etapa, observacoes
    ) VALUES (
        v_auth_tenant, v_reforma_id, v_etapa->>'tipo_etapa', v_data_etapa,
        v_maquina, v_horas, v_custo_hora, v_itens, v_custo_etapa,
        NULLIF(v_etapa->>'observacoes', '')
    );

    -- Serviço de terceiros: conta a pagar (categoria "Reforma de pastagem")
    IF v_servico > 0 THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar serviço de terceiros gera conta a pagar e exige permissão de escrita no Financeiro.';
        END IF;
        IF NULLIF(v_etapa->>'fornecedor_id', '') IS NULL OR NULLIF(v_etapa->>'vencimento', '') IS NULL THEN
            RAISE EXCEPTION 'Para lançar serviço de terceiros informe o fornecedor e o vencimento.';
        END IF;
        v_cat := public.fn_categoria_financeira(v_auth_tenant, 'Reforma de pastagem', '#16a34a');
        PERFORM public.fn_frota_titulo_grava(
            NULL, v_auth_tenant, v_fazenda_id, (v_etapa->>'fornecedor_id')::UUID,
            'Reforma de pastagem — ' || COALESCE(v_etapa->>'tipo_etapa', 'etapa'), v_servico,
            (v_etapa->>'vencimento')::DATE, COALESCE(NULLIF(v_etapa->>'metodo', ''), 'BOLETO'), v_cat,
            'Pastagem', NULL, v_data_etapa, NULL);
    END IF;

    -- Custo acumulado e encerramento da reforma
    UPDATE reformas_pasto SET
        custo_insumos = COALESCE((SELECT SUM(COALESCE((SELECT SUM((i->>'quantidade')::NUMERIC * (i->>'valor_unitario')::NUMERIC)
                                                         FROM jsonb_array_elements(e.itens_consumidos) i
                                                        WHERE NULLIF(i->>'quantidade', '') IS NOT NULL
                                                          AND NULLIF(i->>'valor_unitario', '') IS NOT NULL), 0))
                                    FROM reforma_etapas e WHERE e.reforma_id = v_reforma_id), custo_insumos),
        custo_total = COALESCE((SELECT SUM(custo_etapa) FROM reforma_etapas WHERE reforma_id = v_reforma_id), 0),
        data_fim    = CASE WHEN v_concluida THEN COALESCE(data_fim, v_data_etapa) ELSE data_fim END
    WHERE id = v_reforma_id AND tenant_id = v_auth_tenant
    RETURNING custo_total INTO v_total;

    -- Reforma concluída libera o pasto em DESCANSO (estabelecimento da forrageira);
    -- a volta ao pastejo é decisão manual depois do descanso.
    IF v_concluida THEN
        -- REB-41: o investimento da reforma vira custo de formação por hectare (R$/ha) e data de formação
        SELECT area INTO v_area FROM pastos WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
        UPDATE pastos SET status = 'resting',
               custo_formacao_ha = CASE WHEN COALESCE(v_area, 0) > 0 AND COALESCE(v_total, 0) > 0
                                        THEN round(v_total / v_area, 2) ELSE custo_formacao_ha END,
               data_formacao = COALESCE(data_formacao, v_data_etapa)
         WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
    ELSE
        UPDATE pastos SET status = 'em_reforma' WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
    END IF;
END;
$function$;

