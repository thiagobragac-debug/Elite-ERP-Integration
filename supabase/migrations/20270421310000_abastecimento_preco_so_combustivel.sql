-- FRO-10: o preço médio do litro e o KPI de combustível deixam de misturar Arla e lubrificante.
-- abastecimentos ganha valor_combustivel e litros_combustivel (só itens de combustível). Lançamentos antigos sem Arla/óleo
-- são preenchidos (valor e litros já eram só de combustível); os antigos COM Arla/óleo ficam sem esses campos e seguem a
-- regra antiga até serem regravados (não há como separar o valor depois).
ALTER TABLE public.abastecimentos ADD COLUMN IF NOT EXISTS valor_combustivel numeric;
ALTER TABLE public.abastecimentos ADD COLUMN IF NOT EXISTS litros_combustivel numeric;
DO $$ BEGIN
  ALTER TABLE public.abastecimentos DISABLE TRIGGER USER;
  UPDATE public.abastecimentos SET valor_combustivel = valor_total, litros_combustivel = litros
   WHERE valor_combustivel IS NULL AND coalesce(litros_arla, 0) = 0 AND coalesce(litros_lubrificante, 0) = 0;
  ALTER TABLE public.abastecimentos ENABLE TRIGGER USER;
END $$;

CREATE OR REPLACE FUNCTION public.registrar_abastecimento(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (payload->>'tenant_id')::uuid;
    v_fazenda uuid := NULLIF(payload->>'fazenda_id', '')::uuid;
    v_maquina uuid := NULLIF(payload->>'maquina_id', '')::uuid;
    v_maquina_nome text;
    v_maquina_comb text;
    v_maquina_classe text;
    v_capacidade numeric;
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_interno boolean := COALESCE((payload->>'is_interno')::boolean, TRUE);
    v_confirma boolean := COALESCE((payload->>'confirmar_combustivel')::boolean, FALSE);
    v_item jsonb;
    v_produto record;
    v_classe text;
    v_qtd numeric;
    v_fator numeric;
    v_deposito uuid;
    v_litros numeric := 0;
    v_arla numeric := 0;
    v_lub numeric := 0;
    v_valor numeric := 0;
    v_valor_comb numeric := 0;
    v_litros_comb numeric := 0;
    v_item_valor numeric;
    v_combustivel text;
    v_primeiro text;
    v_id uuid := COALESCE(NULLIF(payload->>'id', '')::uuid, gen_random_uuid());
    v_existente record;
    v_mov_id uuid;
    v_custo numeric;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar abastecimentos.';
    END IF;
    IF v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- PCT-28 (FRO-09): reenvio da fila do aparelho — o mesmo id já gravado vale como entregue
    SELECT a.id, a.litros, a.valor_total INTO v_existente FROM abastecimentos a WHERE a.id = v_id AND a.tenant_id = v_tenant;
    IF FOUND THEN
        RETURN jsonb_build_object('success', true, 'id', v_existente.id, 'litros', v_existente.litros, 'valor_total', v_existente.valor_total, 'duplicado', true);
    END IF;

    IF v_maquina IS NULL THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: selecione a máquina ou veículo abastecido.';
    END IF;
    SELECT m.nome, m.combustivel, m.capacidade_tanque INTO v_maquina_nome, v_maquina_comb, v_capacidade
      FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: máquina inválida para este cliente.';
    END IF;
    v_maquina_classe := public.fn_frota_classe_combustivel(v_maquina_comb);
    IF v_maquina_classe IN ('ARLA', 'LUBRIFICANTE') THEN
        v_maquina_classe := NULL;   -- cadastro antigo com "Arla 32": não serve de referência de combustível
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data do abastecimento (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY');
    END IF;
    IF jsonb_typeof(payload->'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(payload->'itens') = 0 THEN
        RAISE EXCEPTION 'ITENS_OBRIGATORIOS: informe o combustível e a quantidade abastecida.';
    END IF;

    -- cabeçalho primeiro (a baixa do estoque referencia o abastecimento)
    INSERT INTO abastecimentos (id, tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor,
                                tipo_combustivel, responsavel, is_interno, fornecedor_id, numero_recibo,
                                origem_abastecimento, tanque_cheio)
    VALUES (v_id, v_tenant, v_fazenda, v_maquina, v_data, 0.0001, 0, NULLIF(payload->>'valor_medidor', '')::numeric,
            NULL, NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), v_interno,
            NULLIF(payload->>'fornecedor_id', '')::uuid, NULLIF(btrim(COALESCE(payload->>'numero_recibo', '')), ''),
            CASE WHEN v_interno THEN 'interno' ELSE 'externo' END,
            COALESCE((payload->>'tanque_cheio')::boolean, FALSE));

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
        v_qtd := (v_item->>'quantidade')::numeric;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: a quantidade de cada item deve ser maior que zero.';
        END IF;
        SELECT p.id, p.nome, p.unidade, p.tipo_combustivel INTO v_produto
          FROM produtos p
         WHERE p.id = (v_item->>'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: combustível inválido para este cliente.';
        END IF;
        v_fator := public.fn_fator_unidade(v_produto.unidade, 'L');
        IF v_fator IS NULL THEN
            RAISE EXCEPTION 'UNIDADE_COMBUSTIVEL: o item "%" está em "%" e não pode ser convertido para litros.', v_produto.nome, v_produto.unidade;
        END IF;
        v_classe := COALESCE(v_produto.tipo_combustivel, public.fn_frota_classe_combustivel(v_produto.nome));
        v_primeiro := COALESCE(v_primeiro, v_produto.nome);

        IF v_classe = 'ARLA' THEN
            v_arla := v_arla + v_qtd * v_fator;
        ELSIF v_classe = 'LUBRIFICANTE' THEN
            v_lub := v_lub + v_qtd * v_fator;
        ELSE
            IF NOT v_confirma AND public.fn_frota_combustivel_diverge(v_maquina_classe, v_classe) THEN
                RAISE EXCEPTION 'COMBUSTIVEL_DIVERGENTE: a máquina "%" está cadastrada com "%" e o item lançado é "%". Confirme se foi isso mesmo que abasteceu.',
                    v_maquina_nome, v_maquina_comb, v_produto.nome;
            END IF;
            v_litros := v_litros + v_qtd * v_fator;
            v_combustivel := COALESCE(v_combustivel, v_produto.nome);
        END IF;

        IF v_interno THEN
            v_deposito := NULLIF(v_item->>'deposito_id', '')::uuid;
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o tanque de onde sai o combustível.';
            END IF;
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                -- FRO-20: a baixa fica na fazenda do tanque; o custo do abastecimento (tabela abastecimentos) na da máquina
                v_tenant, COALESCE((SELECT dp.fazenda_id FROM depositos dp WHERE dp.id = v_deposito AND dp.tenant_id = v_tenant), v_fazenda),
                v_produto.id, v_deposito, 'SAIDA', v_qtd, v_data,
                'Abastecimento: ' || v_maquina_nome,
                COALESCE(NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), 'Sistema'),
                'abastecimento_id:' || v_id::text
            ) RETURNING id, custo_unitario INTO v_mov_id, v_custo;
            v_item_valor := v_qtd * COALESCE(v_custo, 0);
        ELSE
            v_item_valor := v_qtd * COALESCE((v_item->>'custo_unitario')::numeric, 0);
        END IF;
        v_valor := v_valor + v_item_valor;
        -- FRO-10: o preço do litro só considera combustível (Arla e lubrificante ficam fora).
        IF v_classe NOT IN ('ARLA', 'LUBRIFICANTE') THEN
            v_valor_comb := v_valor_comb + v_item_valor;
            v_litros_comb := v_litros_comb + v_qtd * v_fator;
        END IF;
    END LOOP;

    -- só Arla/óleo no lançamento: o registro continua existindo, com o total deles em `litros`
    IF v_litros = 0 THEN
        v_litros := v_arla + v_lub;
        v_combustivel := v_primeiro;
    END IF;

    IF COALESCE(v_capacidade, 0) > 0 AND v_litros > v_capacidade * 1.05 THEN
        RAISE EXCEPTION 'CAPACIDADE_TANQUE: % L passam da capacidade do tanque de "%" (% L). Confira a quantidade.',
            round(v_litros, 1), v_maquina_nome, round(v_capacidade, 1);
    END IF;

    UPDATE abastecimentos
       SET litros = round(v_litros, 3), valor_total = round(v_valor, 2),
           valor_combustivel = round(v_valor_comb, 2), litros_combustivel = round(v_litros_comb, 3),
           tipo_combustivel = v_combustivel,
           litros_arla = round(v_arla, 3), litros_lubrificante = round(v_lub, 3)
     WHERE id = v_id;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'litros', round(v_litros, 3), 'valor_total', round(v_valor, 2));
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_fleet_fuel_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(total_litros numeric, gasto_total numeric, preco_medio numeric, total_abastecimentos bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('frota')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores da frota.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
  RETURN QUERY
  SELECT 
    COALESCE(SUM(COALESCE(litros_combustivel, litros)), 0) AS total_litros,
    COALESCE(SUM(valor_total), 0) AS gasto_total,
    CASE 
      WHEN SUM(COALESCE(litros_combustivel, litros)) > 0
        THEN COALESCE(SUM(COALESCE(valor_combustivel, valor_total)) / SUM(COALESCE(litros_combustivel, litros)), 0)
      ELSE 0
    END AS preco_medio,
    COUNT(id) AS total_abastecimentos
  FROM abastecimentos
  WHERE tenant_id = p_tenant_id
    AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
END;
$function$;
