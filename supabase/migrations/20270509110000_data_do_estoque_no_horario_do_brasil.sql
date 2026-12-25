-- Rodada 1 dos 30 caminhos, caminho 18. Depois das 21h, o saldo inicial do produto novo e a transferência de estoque
-- ainda entravam com a data de amanhã: a função guardava o horário (UTC) e a coluna o cortava em data.
-- A 20270508100000 tratou CURRENT_DATE e padrões; este corte era implícito. O relatório de perdas lia o horário
-- de recebimento do mesmo jeito.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('registrar_movimentacao_estoque', 'b13a28bca8e301a777f0e9cfc53861dd'),
    ('transfer_inventory_transaction', 'b48b73367730a3f56b3a120a0fd22f95'),
    ('get_relatorio_perdas', '7c446c50fa146a9e35ff061d0967016a')
  ) v(nome, soma) loop
    if md5((select pg_get_functiondef(p.oid) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = r.nome)) <> r.soma then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.nome;
    end if;
  end loop;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.registrar_movimentacao_estoque(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_produto_id UUID;
    v_deposito_id UUID;
    v_deposito_destino UUID;
    v_fazenda_destino UUID;
    v_quantidade NUMERIC;
    v_tipo TEXT;
    v_tenant_id UUID;
    v_custo_unitario NUMERIC;
    v_movimentacao_id UUID;
    v_mov_entrada_id UUID;
    v_entrada_ids UUID[] := ARRAY[]::UUID[];
    v_auth_tenant UUID;
    v_custo_medio_db NUMERIC;
    v_transfer_id UUID;
    v_lote TEXT;
    v_validade DATE;
    v_parte RECORD;
    v_soma NUMERIC;
    v_data TIMESTAMP;
    v_fazenda_origem UUID;
    -- PCT-24 (EST-07)
    v_motivo TEXT;
    v_centro TEXT;
    v_detalhe TEXT;
    v_maquina UUID;
    v_pasto UUID;
    v_retirado TEXT;
    v_just TEXT;
    v_recebimento BOOLEAN;
BEGIN
    -- EST-15: marca a digitação manual, para o limite de entrada valer só nela
    PERFORM set_config('tauze.entrada_manual', '1', true);
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar movimentações de estoque.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    v_tenant_id := (payload->>'tenant_id')::UUID;

    IF NOT auth_helpers.pode_acessar_tenant(v_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada. Ação bloqueada pelo Security Definer.';
    END IF;

    v_produto_id := (payload->>'produto_id')::UUID;
    v_deposito_id := (payload->>'deposito_id')::UUID;
    v_deposito_destino := NULLIF(payload->>'deposito_destino_id', '')::UUID;
    v_quantidade := (payload->>'quantidade')::NUMERIC;
    v_tipo := upper(btrim(COALESCE(payload->>'tipo', '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' WHEN 'TRANSFER' THEN 'TRANSFERENCIA' ELSE v_tipo END;

    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada, saída ou transferência).', payload->>'tipo';
    END IF;
    IF v_quantidade IS NULL OR v_quantidade <= 0 THEN
        RAISE EXCEPTION 'Quantidade inválida: informe um valor maior que zero.';
    END IF;

    -- PCT-05 (EST-12): a fazenda do lançamento é a do depósito; o payload não decide.
    IF v_deposito_id IS NOT NULL THEN
        SELECT d.fazenda_id INTO v_fazenda_origem
          FROM depositos d WHERE d.id = v_deposito_id AND d.tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito inválido.';
        END IF;
    END IF;
    v_fazenda_origem := COALESCE(v_fazenda_origem, NULLIF(payload->>'fazenda_id', '')::UUID);
    PERFORM auth_helpers.exige_fazenda(v_fazenda_origem);

    SELECT custo_medio INTO v_custo_medio_db
      FROM produtos WHERE id = v_produto_id AND tenant_id = v_tenant_id;

    v_data := COALESCE(payload->>'data_movimentacao', (now() AT TIME ZONE 'America/Sao_Paulo')::text)::TIMESTAMP;

    -- PCT-24 (EST-07): destino do consumo. Só vale para a saída; máquina e pasto precisam ser da empresa.
    v_motivo   := public.fn_motivo_normaliza(NULLIF(btrim(COALESCE(payload->>'motivo', '')), ''));
    v_centro   := NULLIF(btrim(COALESCE(payload->>'centro_custo', '')), '');
    v_detalhe  := NULLIF(btrim(COALESCE(payload->>'detalhe_centro_custo', '')), '');
    v_retirado := NULLIF(btrim(COALESCE(payload->>'retirado_por', '')), '');
    v_maquina  := NULLIF(payload->>'maquina_id', '')::UUID;
    v_pasto    := NULLIF(payload->>'pasto_id', '')::UUID;
    IF v_tipo = 'SAIDA' THEN
        IF v_motivo IS NOT NULL AND v_retirado IS NULL THEN
            RAISE EXCEPTION 'RETIRADO_POR_OBRIGATORIO: informe quem retirou o material.';
        END IF;
        IF v_motivo = 'CONSUMO' AND v_centro IS NULL THEN
            RAISE EXCEPTION 'CENTRO_CUSTO_OBRIGATORIO: informe o centro de custo (para onde vai o consumo).';
        END IF;
        IF v_motivo IN ('PERDA', 'VENCIMENTO') THEN
            v_just := COALESCE(NULLIF(btrim(COALESCE(payload->>'justificativa', '')), ''),
                               NULLIF(btrim(split_part(COALESCE(payload->>'origem_destino', ''), '|', 2)), ''), '');
            IF length(v_just) < 10 THEN
                RAISE EXCEPTION 'JUSTIFICATIVA_OBRIGATORIA: perda e vencimento exigem justificativa (mínimo de 10 caracteres).';
            END IF;
        END IF;
        IF v_maquina IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant_id) THEN
            RAISE EXCEPTION 'Máquina inválida para esta empresa.';
        END IF;
        IF v_pasto IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM pastos p WHERE p.id = v_pasto AND p.tenant_id = v_tenant_id) THEN
            RAISE EXCEPTION 'Pasto inválido para esta empresa.';
        END IF;
    ELSE
        v_centro := NULL; v_detalhe := NULL; v_maquina := NULL; v_pasto := NULL; v_retirado := NULL;
    END IF;

    -- ── TRANSFERÊNCIA: SAIDA na origem + ENTRADA(s) no destino (atômico) ─────
    IF v_tipo = 'TRANSFERENCIA' THEN
        IF v_deposito_destino IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de destino da transferência.';
        END IF;
        IF v_deposito_destino = v_deposito_id THEN
            RAISE EXCEPTION 'Origem e destino da transferência não podem ser o mesmo depósito.';
        END IF;
        SELECT fazenda_id INTO v_fazenda_destino
          FROM depositos WHERE id = v_deposito_destino AND tenant_id = v_tenant_id;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Depósito de destino inválido.';
        END IF;
        PERFORM auth_helpers.exige_fazenda(v_fazenda_destino);
        PERFORM public.fn_exige_mesma_propriedade(v_deposito_id, v_deposito_destino);
        IF v_fazenda_destino IS DISTINCT FROM v_fazenda_origem THEN
            SELECT COALESCE((t.settings->>'transferencia_com_recebimento')::boolean, TRUE) INTO v_recebimento
              FROM tenants t WHERE t.id = v_tenant_id;
            IF COALESCE(v_recebimento, TRUE) THEN
                RAISE EXCEPTION 'TRANSFERENCIA_COM_RECEBIMENTO: transferência entre fazendas segue o fluxo em trânsito (envio e recebimento).';
            END IF;
        END IF;

        v_transfer_id := gen_random_uuid();
        -- O estoque que muda de lugar leva o custo médio do depósito de ORIGEM.
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
          FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
        v_custo_unitario := COALESCE(v_custo_unitario, v_custo_medio_db, 0);

        v_lote := NULLIF(NULLIF(btrim(COALESCE(payload->>'lote', '')), ''), 'GERAL');
        v_validade := NULLIF(payload->>'data_validade', '')::DATE;

        IF v_lote IS NOT NULL THEN
            -- Lote escolhido: a saída leva o lote; a validade vem da tela ou, se faltar, do lote na origem.
            IF v_validade IS NULL THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_tenant_id, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote;
            END IF;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao, motivo, usuario_id
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id, v_fazenda_origem,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
            ) RETURNING id INTO v_movimentacao_id;

            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao, motivo, usuario_id
            ) VALUES (
                v_produto_id, v_deposito_destino, v_quantidade, 'ENTRADA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                payload->>'responsavel', v_custo_unitario,
                payload->>'lote', v_validade, v_tenant_id,
                COALESCE(v_fazenda_destino, v_fazenda_origem),
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
            ) RETURNING id INTO v_mov_entrada_id;
            v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
        ELSE
            -- Automático: a saída sai sem lote (como sempre); o destino recebe cada parte com o lote
            -- e a validade do que foi consumido (mesma simulação FEFO de get_lotes_estoque).
            INSERT INTO movimentacoes_estoque (
                produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                especie_id, aptidao_id, observacao, motivo, usuario_id
            ) VALUES (
                v_produto_id, v_deposito_id, v_quantidade, 'SAIDA', v_data,
                COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência → destino]',
                payload->>'responsavel', v_custo_unitario,
                NULL, NULL, v_tenant_id, v_fazenda_origem,
                payload->>'especie_id', payload->>'aptidao_id',
                'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
            ) RETURNING id INTO v_movimentacao_id;

            v_soma := 0;
            FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_tenant_id, v_movimentacao_id) LOOP
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao, motivo, usuario_id
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_parte.quantidade, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    v_parte.lote, v_parte.validade, v_tenant_id,
                    COALESCE(v_fazenda_destino, v_fazenda_origem),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
                v_soma := v_soma + v_parte.quantidade;
            END LOOP;

            -- o que a simulação não atribuiu a nenhum lote entra sem lote
            IF v_soma < v_quantidade THEN
                INSERT INTO movimentacoes_estoque (
                    produto_id, deposito_id, quantidade, tipo, data_movimentacao,
                    origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
                    especie_id, aptidao_id, observacao, motivo, usuario_id
                ) VALUES (
                    v_produto_id, v_deposito_destino, v_quantidade - v_soma, 'ENTRADA', v_data,
                    COALESCE(payload->>'origem_destino', 'Transferência') || ' [Transferência ← origem]',
                    payload->>'responsavel', v_custo_unitario,
                    NULL, NULL, v_tenant_id,
                    COALESCE(v_fazenda_destino, v_fazenda_origem),
                    payload->>'especie_id', payload->>'aptidao_id',
                    'transfer_id:' || v_transfer_id::TEXT, v_motivo, auth.uid()
                ) RETURNING id INTO v_mov_entrada_id;
                v_entrada_ids := v_entrada_ids || v_mov_entrada_id;
            END IF;
        END IF;

        RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id,
                                  'movimentacao_entrada_id', v_entrada_ids[1],
                                  'movimentacoes_entrada_ids', to_jsonb(v_entrada_ids),
                                  'transfer_id', v_transfer_id);

    END IF;

    -- ── ENTRADA / SAIDA ──────────────────────────────────────────────────────
    -- (o custo da SAIDA é redefinido pelo gatilho fn_movimentacao_prepara)
    IF v_tipo = 'SAIDA' THEN
        v_custo_unitario := COALESCE(v_custo_medio_db, 0);
    ELSE
        v_custo_unitario := COALESCE(NULLIF(payload->>'custo_unitario', '')::NUMERIC, 0);
        IF v_custo_unitario <= 0 AND NOT public.fn_deposito_de_terceiros(v_deposito_id) THEN
            IF v_motivo = 'DOACAO' OR COALESCE(payload->>'origem_destino', '') ~* '^\s*doa[cç][aã]o' THEN
                -- Doação não tem preço: entra pelo custo médio atual e não mexe no custo médio do depósito.
                SELECT NULLIF(s.custo_medio, 0) INTO v_custo_unitario
                  FROM saldos_estoque s WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id LIMIT 1;
                v_custo_unitario := COALESCE(v_custo_unitario, NULLIF(v_custo_medio_db, 0), 0);
            ELSE
                RAISE EXCEPTION 'CUSTO_OBRIGATORIO: informe o valor unitário da entrada. Entrada sem custo baixa o custo médio do produto.';
            END IF;
        END IF;
    END IF;

    -- PCT-38/INT-15: apropriacao a animal OU a lote (nunca os dois), sempre do mesmo tenant
    IF NULLIF(payload->>'animal_id', '') IS NOT NULL AND NULLIF(payload->>'lote_pecuario_id', '') IS NOT NULL THEN
        RAISE EXCEPTION 'Apropriação inválida: informe o animal OU o lote, não os dois.';
    END IF;
    IF NULLIF(payload->>'animal_id', '') IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.animais an WHERE an.id = (payload->>'animal_id')::uuid AND an.tenant_id = v_tenant_id) THEN
        RAISE EXCEPTION 'Animal inválido para esta empresa.';
    END IF;
    IF NULLIF(payload->>'lote_pecuario_id', '') IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.lotes lo WHERE lo.id = (payload->>'lote_pecuario_id')::uuid AND lo.tenant_id = v_tenant_id) THEN
        RAISE EXCEPTION 'Lote inválido para esta empresa.';
    END IF;

    INSERT INTO movimentacoes_estoque (
        produto_id, deposito_id, quantidade, tipo, data_movimentacao,
        origem_destino, responsavel, custo_unitario, lote, data_validade, tenant_id, fazenda_id,
        especie_id, aptidao_id, animal_id, lote_pecuario_id,
        motivo, centro_custo, detalhe_centro_custo, maquina_id, pasto_id, retirado_por, usuario_id
    ) VALUES (
        v_produto_id, v_deposito_id, v_quantidade, v_tipo, v_data,
        payload->>'origem_destino', payload->>'responsavel', v_custo_unitario,
        payload->>'lote', (payload->>'data_validade')::DATE, v_tenant_id, v_fazenda_origem,
        payload->>'especie_id', payload->>'aptidao_id',
        (payload->>'animal_id')::UUID, (payload->>'lote_pecuario_id')::UUID,
        v_motivo, v_centro, v_detalhe, v_maquina, v_pasto, v_retirado, auth.uid()
    ) RETURNING id INTO v_movimentacao_id;

    PERFORM set_config('tauze.entrada_manual', '', true);
    RETURN jsonb_build_object('success', true, 'movimentacao_id', v_movimentacao_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.transfer_inventory_transaction(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid, p_deposito_origem uuid, p_deposito_destino uuid, p_quantidade numeric, p_custo_unitario numeric, p_data_movimentacao timestamp with time zone, p_responsavel text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_out_id uuid;
    v_in_id uuid;
    v_faz_o uuid;
    v_faz_d uuid;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() AND NOT public.fn_pode_modulo('logistica', 'write') THEN RAISE EXCEPTION 'Acesso Negado: seu perfil nao tem permissao para esta operacao.' USING ERRCODE = '42501'; END IF; 
    -- PCT-05: depósitos de fazendas permitidas; cada lado leva a fazenda do seu depósito
    SELECT fazenda_id INTO v_faz_o FROM public.depositos WHERE id = p_deposito_origem AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Depósito de origem inválido.'; END IF;
    SELECT fazenda_id INTO v_faz_d FROM public.depositos WHERE id = p_deposito_destino AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Depósito de destino inválido.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_faz_o);
    PERFORM auth_helpers.exige_fazenda(v_faz_d);
    PERFORM public.fn_exige_mesma_propriedade(p_deposito_origem, p_deposito_destino);

    -- 1. Registra a Saída (Débito)
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id,
        tipo, quantidade, custo_unitario, custo_total,
        origem_destino, responsavel, data_movimentacao
    ) VALUES (
        p_tenant_id, v_faz_o, p_produto_id, p_deposito_origem,
        'SAIDA', p_quantidade, p_custo_unitario, p_quantidade * p_custo_unitario,
        'Transferência para depósito destino', p_responsavel, COALESCE(p_data_movimentacao::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
    ) RETURNING id INTO v_out_id;

    -- 2. Registra a Entrada (Crédito)
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id,
        tipo, quantidade, custo_unitario, custo_total,
        origem_destino, responsavel, data_movimentacao
    ) VALUES (
        p_tenant_id, v_faz_d, p_produto_id, p_deposito_destino,
        'ENTRADA', p_quantidade, p_custo_unitario, p_quantidade * p_custo_unitario,
        'Transferência de depósito origem', p_responsavel, COALESCE(p_data_movimentacao::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
    ) RETURNING id INTO v_in_id;

    -- Return success payload
    RETURN json_build_object(
        'success', true,
        'out_movement_id', v_out_id,
        'in_movement_id', v_in_id
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_relatorio_perdas(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data date, categoria text, motivo text, produto_id uuid, produto_nome text, unidade text, deposito_id uuid, deposito_nome text, quantidade numeric, valor numeric, usuario text, detalhe text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar perdas do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    -- perdas e vencimentos lançados como saída
    SELECT m.data_movimentacao, 'PERDA'::text,
           COALESCE(m.motivo, CASE WHEN lower(btrim(COALESCE(m.origem_destino, ''))) ~ '^(vencimento|vencido)' THEN 'VENCIMENTO' ELSE 'PERDA' END),
           m.produto_id, p.nome, p.unidade, m.deposito_id, d.nome,
           m.quantidade, m.quantidade * COALESCE(m.custo_unitario, 0),
           COALESCE(pr.full_name, m.retirado_por, m.responsavel), m.origem_destino
      FROM movimentacoes_estoque m
      JOIN produtos p ON p.id = m.produto_id
      LEFT JOIN depositos d ON d.id = m.deposito_id
      LEFT JOIN profiles pr ON pr.id = m.usuario_id
     WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.origem, '') <> 'INVENTARIO'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND public.fn_saida_e_descarte(m.origem_destino, m.motivo)
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND (p_de IS NULL OR m.data_movimentacao >= p_de)
       AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
       AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    UNION ALL
    -- faltas e sobras de inventário ('out' é o tipo legado de saída)
    SELECT m.data_movimentacao,
           CASE WHEN m.tipo IN ('SAIDA', 'CONSUMO', 'out') THEN 'INVENTARIO_FALTA' ELSE 'INVENTARIO_SOBRA' END::text, 'AJUSTE'::text,
           m.produto_id, p.nome, p.unidade, m.deposito_id, d.nome,
           m.quantidade, m.quantidade * COALESCE(m.custo_unitario, 0),
           COALESCE(pr.full_name, m.responsavel), m.observacao
      FROM movimentacoes_estoque m
      JOIN produtos p ON p.id = m.produto_id
      LEFT JOIN depositos d ON d.id = m.deposito_id
      LEFT JOIN profiles pr ON pr.id = m.usuario_id
     WHERE m.tenant_id = p_tenant_id AND m.deleted_at IS NULL
       AND m.origem = 'INVENTARIO'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND (p_de IS NULL OR m.data_movimentacao >= p_de)
       AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
    UNION ALL
    -- perdas em trânsito (diferença entre o enviado e o recebido)
    SELECT (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date, 'TRANSITO'::text, 'PERDA'::text,
           (i ->> 'produto_id')::uuid, i ->> 'nome', i ->> 'unidade', t.origem_deposito_id, d.nome,
           (i ->> 'perda_transito')::numeric, (i ->> 'perda_transito')::numeric * COALESCE((i ->> 'custo_unitario')::numeric, 0),
           pr.full_name, 'Perda em trânsito (transferência ' || left(t.id::text, 8) || ')'
      FROM transferencias_estoque t
      CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
      LEFT JOIN depositos d ON d.id = t.origem_deposito_id
      LEFT JOIN profiles pr ON pr.id = t.recebido_por
     WHERE t.tenant_id = p_tenant_id AND t.status = 'RECEBIDA'
       AND COALESCE((i ->> 'perda_transito')::numeric, 0) > 0
       AND (p_fazenda_id IS NULL OR t.origem_fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR t.origem_deposito_id = p_deposito_id)
       AND (p_de IS NULL OR (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date >= p_de)
       AND (p_ate IS NULL OR (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date <= p_ate)
    ORDER BY 1 DESC, 5;
END;
$function$;
