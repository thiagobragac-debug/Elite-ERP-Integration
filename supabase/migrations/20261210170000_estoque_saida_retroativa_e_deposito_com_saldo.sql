-- Estoque: saída retroativa e exclusão de depósito com saldo.
--
-- Achados da revisão de 2026-12-07 (confirmados ao vivo):
--   1. Saída com data ANTERIOR à primeira entrada era aceita (a trava de saldo somava toda a
--      história, sem olhar a data). O kardex então recalculava o custo médio sem o estoque que
--      ainda não existia: o custo médio de uma vacina subiu de 1,20 para 1,44.
--   2. Excluir um depósito com saldo era aceito: o saldo continuava no produto, sem como dar saída.
--
-- Regras novas:
--   * SAIDA/CONSUMO/perna de saída de transferência: em nenhuma data a partir da data do
--     lançamento o saldo acumulado do produto no depósito pode ficar negativo por causa dele
--     (SALDO_RETROATIVO). Violações que já existiam no histórico não bloqueiam lançamentos novos.
--     Isentos: estornos (estorno_de:) e ajustes de inventário (origem INVENTARIO).
--   * Depósito com saldo diferente de zero não pode ser excluído (DEPOSITO_COM_SALDO).
--   * Inventário: acuracidade proporcional por item (antes tudo-ou-nada) e custo de perdas
--     (faltas) separado das sobras (antes somados com sinal, a tela mostrava sobra como prejuízo).
--   * Abastecimento interno baixa o combustível do tanque na mesma operação
--     (registrar_abastecimento); excluir devolve o combustível (excluir_abastecimento).
--   * Depósito passa a guardar o que o formulário já pedia e descartava: responsável técnico
--     (defensivos), termometria/aeração e custo operacional mensal (silo e câmara fria).

-- ── 1. Saída retroativa ────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_movimentacao_saldo_retroativo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_obs     text := COALESCE(NEW.observacao, '');
    v_hoje    date := (timezone('America/Sao_Paulo', now()))::date;
    -- Data efetiva: lançamento com data de amanhã (estorno gravado à noite em UTC, ou a tolerância
    -- de 1 dia da entrada) já soma no saldo de hoje; tratá-lo como futuro bloqueava a saída do saldo inteiro.
    v_data    date := LEAST(COALESCE(NEW.data_movimentacao::date, v_hoje), v_hoje);
    v_perm_neg boolean;
    v_dia     date;
    v_saldo   numeric;
BEGIN
    IF NEW.tipo NOT IN ('SAIDA', 'CONSUMO')
       OR NEW.deposito_id IS NULL
       OR v_obs LIKE 'estorno_de:%'
       OR COALESCE(NEW.origem, '') = 'INVENTARIO' THEN
        RETURN NEW;
    END IF;

    -- Quem liberou saldo negativo no cliente não quer essa trava.
    SELECT COALESCE((t.settings->>'allow_negative_stock')::boolean, FALSE) INTO v_perm_neg
      FROM tenants t WHERE t.id = NEW.tenant_id;
    IF COALESCE(v_perm_neg, FALSE) THEN
        RETURN NEW;
    END IF;

    -- Para cada dia a partir do lançamento (o próprio dia e os dias com movimento depois dele):
    -- saldo acumulado até o fim do dia, sem contar esta saída.
    FOR v_dia, v_saldo IN
        SELECT d.dia,
               (SELECT COALESCE(SUM(CASE WHEN m.tipo = 'ENTRADA' THEN m.quantidade
                                         WHEN m.tipo IN ('SAIDA', 'CONSUMO') THEN -m.quantidade
                                         ELSE 0 END), 0)
                  FROM movimentacoes_estoque m
                 WHERE m.tenant_id = NEW.tenant_id
                   AND m.produto_id = NEW.produto_id
                   AND m.deposito_id = NEW.deposito_id
                   AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
                   AND m.deleted_at IS NULL
                   AND LEAST(m.data_movimentacao::date, v_hoje) <= d.dia) AS saldo
          FROM (
                SELECT v_data AS dia
                UNION
                SELECT LEAST(m2.data_movimentacao::date, v_hoje)
                  FROM movimentacoes_estoque m2
                 WHERE m2.tenant_id = NEW.tenant_id
                   AND m2.produto_id = NEW.produto_id
                   AND m2.deposito_id = NEW.deposito_id
                   AND LEAST(m2.data_movimentacao::date, v_hoje) > v_data
               ) d
         ORDER BY d.dia
    LOOP
        -- só barra o que ESTA saída causaria; saldo que já estava negativo no histórico passa
        IF v_saldo >= 0 AND v_saldo - NEW.quantidade < 0 THEN
            RAISE EXCEPTION 'SALDO_RETROATIVO: em % o saldo deste produto no depósito é % e esta saída de % deixaria o estoque negativo. Confira a data do lançamento.',
                to_char(v_dia, 'DD/MM/YYYY'), v_saldo::float8::text, NEW.quantidade::float8::text;
        END IF;
    END LOOP;

    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_movimentacao_saldo_retroativo() FROM PUBLIC, anon, authenticated;

-- O nome vem depois de trg_check_negative_stock (ordem alfabética): saída acima do saldo TOTAL
-- continua recebendo a mensagem de estoque insuficiente; esta só fala de data.
DROP TRIGGER IF EXISTS trg_movimentacao_saldo_retroativo ON public.movimentacoes_estoque;
CREATE TRIGGER trg_movimentacao_saldo_retroativo
    BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_movimentacao_saldo_retroativo();

-- ── 2. Depósito com saldo não pode ser excluído ───────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.trg_depositos_exclusao_exige_saldo_zero()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_saldo numeric;
BEGIN
    IF OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL THEN
        SELECT COALESCE(SUM(s.quantidade), 0) INTO v_saldo
          FROM saldos_estoque s
         WHERE s.deposito_id = OLD.id AND s.quantidade <> 0;
        IF v_saldo <> 0 THEN
            RAISE EXCEPTION 'DEPOSITO_COM_SALDO: o depósito "%" ainda tem saldo em estoque. Transfira ou dê baixa antes de excluí-lo.', OLD.nome;
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.trg_depositos_exclusao_exige_saldo_zero() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_depositos_exclusao_exige_saldo_zero ON public.depositos;
CREATE TRIGGER trg_depositos_exclusao_exige_saldo_zero
    BEFORE UPDATE OF deleted_at ON public.depositos
    FOR EACH ROW EXECUTE FUNCTION public.trg_depositos_exclusao_exige_saldo_zero();

-- ── 3. Campos do cadastro de depósito que o formulário coletava e descartava ──────────────
ALTER TABLE public.depositos ADD COLUMN IF NOT EXISTS responsavel_tecnico text;
ALTER TABLE public.depositos ADD COLUMN IF NOT EXISTS possui_termometria boolean NOT NULL DEFAULT false;
ALTER TABLE public.depositos ADD COLUMN IF NOT EXISTS custo_operacional numeric CHECK (custo_operacional IS NULL OR custo_operacional >= 0);

-- ── 4. Inventário: acuracidade proporcional e perdas separadas das sobras ──────────────────
ALTER TABLE public.auditorias_estoque ADD COLUMN IF NOT EXISTS custo_perdas numeric;
ALTER TABLE public.auditorias_estoque ADD COLUMN IF NOT EXISTS custo_sobras numeric;

-- Mesmas regras de execute_audit_count (migration 20261210160000), com a acuracidade por item e
-- o custo de perdas/sobras separados.
CREATE OR REPLACE FUNCTION public.execute_audit_count(p_auditoria_id uuid, p_tenant_id uuid, p_itens jsonb)
RETURNS void
LANGUAGE plpgsql
AS $function$
DECLARE
    v_item JSONB;
    v_fazenda_id UUID;
    v_deposito_id UUID;
    v_ajuste_automatico BOOLEAN;
    v_status TEXT;
    v_produto_id UUID;
    v_lote VARCHAR;
    v_validade DATE;
    v_qtd_encontrada NUMERIC;
    v_qtd_sistema NUMERIC;
    v_divergencia NUMERIC;
    v_custo_medio NUMERIC;
    v_custo_divergencia NUMERIC;
    v_total_custo_perdas NUMERIC := 0;
    v_total_items INTEGER := 0;
    v_total_acertos INTEGER := 0;
    v_acuracia_item NUMERIC;
    v_soma_acuracia NUMERIC := 0;
    v_total_perdas NUMERIC := 0;
    v_total_sobras NUMERIC := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;

    SELECT fazenda_id, deposito_id, ajuste_automatico, status
      INTO v_fazenda_id, v_deposito_id, v_ajuste_automatico, v_status
      FROM public.auditorias_estoque
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;

    IF v_deposito_id IS NULL THEN
        RAISE EXCEPTION 'Depósito não especificado na auditoria';
    END IF;
    -- Reexecutar aplicaria o ajuste duas vezes.
    IF v_status = 'completed' THEN
        RAISE EXCEPTION 'Esta auditoria já foi concluída e os ajustes já foram aplicados.';
    END IF;
    -- Sem nenhum item contado a auditoria era concluída com 100% de acuracidade.
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'INVENTARIO_VAZIO: nenhum item foi contado; o inventário não pode ser concluído vazio.';
    END IF;

    DELETE FROM public.auditoria_itens WHERE auditoria_id = p_auditoria_id;

    FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
    LOOP
        v_produto_id := (v_item->>'produto_id')::UUID;
        v_lote := v_item->>'lote';
        IF v_lote IS NULL OR v_lote = '' THEN
            v_lote := 'GERAL';
        END IF;

        IF v_item->>'data_validade' IS NOT NULL AND v_item->>'data_validade' != '' THEN
            v_validade := (v_item->>'data_validade')::DATE;
        ELSE
            v_validade := NULL;
        END IF;

        v_qtd_encontrada := COALESCE((v_item->>'quantidade_encontrada')::NUMERIC, 0);
        IF v_qtd_encontrada < 0 THEN
            RAISE EXCEPTION 'Quantidade contada não pode ser negativa.';
        END IF;

        SELECT quantidade, custo_medio INTO v_qtd_sistema, v_custo_medio
          FROM public.saldos_estoque
         WHERE tenant_id = p_tenant_id
           AND produto_id = v_produto_id
           AND deposito_id = v_deposito_id
           AND lote = v_lote;

        v_qtd_sistema := COALESCE(v_qtd_sistema, 0);
        v_divergencia := v_qtd_encontrada - v_qtd_sistema;

        IF v_custo_medio IS NULL OR v_custo_medio = 0 THEN
            SELECT custo_medio INTO v_custo_medio FROM public.produtos WHERE id = v_produto_id;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        v_custo_divergencia := v_divergencia * v_custo_medio;
        v_total_custo_perdas := v_total_custo_perdas + v_custo_divergencia;

        v_total_items := v_total_items + 1;
        IF v_divergencia = 0 THEN
            v_total_acertos := v_total_acertos + 1;
        END IF;
        -- Acuracidade do item: 100% quando bate; cai na proporção da diferença (sobre o maior entre
        -- o saldo do sistema e o contado). Antes era tudo-ou-nada: 5% de diferença valia 0%.
        IF GREATEST(v_qtd_sistema, v_qtd_encontrada) = 0 THEN
            v_acuracia_item := 1;
        ELSE
            v_acuracia_item := 1 - LEAST(1, ABS(v_divergencia) / GREATEST(v_qtd_sistema, v_qtd_encontrada));
        END IF;
        v_soma_acuracia := v_soma_acuracia + v_acuracia_item;
        -- Falta (contou menos) é perda; sobra (contou mais) é ganho. Somar os dois com sinal
        -- escondia a perda e a tela mostrava sobra como "prejuízo".
        IF v_custo_divergencia < 0 THEN
            v_total_perdas := v_total_perdas - v_custo_divergencia;
        ELSE
            v_total_sobras := v_total_sobras + v_custo_divergencia;
        END IF;

        INSERT INTO public.auditoria_itens (
            auditoria_id, tenant_id, produto_id, lote, data_validade,
            quantidade_sistema, quantidade_encontrada, divergencia, custo_divergencia
        ) VALUES (
            p_auditoria_id, p_tenant_id, v_produto_id, v_lote, v_validade,
            v_qtd_sistema, v_qtd_encontrada, v_divergencia, v_custo_divergencia
        );

        IF v_ajuste_automatico = TRUE AND v_divergencia != 0 THEN
            INSERT INTO public.movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, lote, data_validade,
                tipo, quantidade, custo_unitario, custo_total,
                origem, responsavel, observacao, data_movimentacao
            ) VALUES (
                p_tenant_id, v_fazenda_id, v_produto_id, v_deposito_id, NULLIF(v_lote, 'GERAL'), v_validade,
                CASE WHEN v_divergencia > 0 THEN 'ENTRADA' ELSE 'SAIDA' END,
                ABS(v_divergencia), v_custo_medio, ABS(v_custo_divergencia),
                'INVENTARIO', 'Sistema', 'Ajuste Automático de Inventário', NOW()
            );
        END IF;
    END LOOP;

    UPDATE public.auditorias_estoque
       SET status = 'completed',
           items_count = v_total_items,
           accuracy = CASE WHEN v_total_items > 0 THEN round((v_soma_acuracia / v_total_items::NUMERIC) * 100, 1) ELSE 100 END,
           custo_divergencia = v_total_custo_perdas,
           custo_perdas = v_total_perdas,
           custo_sobras = v_total_sobras
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;

-- ── 5. Abastecimento que baixa o combustível do tanque ────────────────────────────────────
-- Antes: a tela enviava litros/valor/combustível vazios (campos que o formulário não tem) e
-- descartava os itens do carrinho; o insert falhava (litros é NOT NULL) e, mesmo salvando, o
-- tanque nunca diminuía. Agora o abastecimento e a baixa do estoque são UMA operação.
--
-- registrar_abastecimento(payload):
--   * interno: cada item sai do depósito (tanque) como SAIDA, ao custo médio do depósito;
--     o valor do abastecimento é a soma dos custos reais das saídas;
--   * externo (posto): sem baixa de estoque; valor = quantidade x preço informado;
--   * litros = soma das quantidades convertidas para litro (item em outra grandeza é recusado);
--   * tudo ou nada: se a baixa falhar (saldo, lote vencido, capacidade) nada é gravado.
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
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_interno boolean := COALESCE((payload->>'is_interno')::boolean, TRUE);
    v_item jsonb;
    v_produto record;
    v_qtd numeric;
    v_fator numeric;
    v_deposito uuid;
    v_litros numeric := 0;
    v_valor numeric := 0;
    v_combustivel text;
    v_id uuid := gen_random_uuid();
    v_mov_id uuid;
    v_custo numeric;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar abastecimentos.';
    END IF;
    IF v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    IF v_maquina IS NULL THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: selecione a máquina ou veículo abastecido.';
    END IF;
    SELECT m.nome INTO v_maquina_nome FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: máquina inválida para este cliente.';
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
        SELECT p.id, p.nome, p.unidade INTO v_produto
          FROM produtos p
         WHERE p.id = (v_item->>'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: combustível inválido para este cliente.';
        END IF;
        v_fator := public.fn_fator_unidade(v_produto.unidade, 'L');
        IF v_fator IS NULL THEN
            RAISE EXCEPTION 'UNIDADE_COMBUSTIVEL: o item "%" está em "%" e não pode ser convertido para litros.', v_produto.nome, v_produto.unidade;
        END IF;
        v_litros := v_litros + v_qtd * v_fator;
        v_combustivel := COALESCE(v_combustivel, v_produto.nome);

        IF v_interno THEN
            v_deposito := NULLIF(v_item->>'deposito_id', '')::uuid;
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o tanque de onde sai o combustível.';
            END IF;
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_tenant, v_fazenda, v_produto.id, v_deposito, 'SAIDA', v_qtd, v_data,
                'Abastecimento: ' || v_maquina_nome,
                COALESCE(NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), 'Sistema'),
                'abastecimento_id:' || v_id::text
            ) RETURNING id, custo_unitario INTO v_mov_id, v_custo;
            v_valor := v_valor + v_qtd * COALESCE(v_custo, 0);
        ELSE
            v_valor := v_valor + v_qtd * COALESCE((v_item->>'custo_unitario')::numeric, 0);
        END IF;
    END LOOP;

    UPDATE abastecimentos
       SET litros = round(v_litros, 3), valor_total = round(v_valor, 2),
           tipo_combustivel = v_combustivel
     WHERE id = v_id;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'litros', round(v_litros, 3), 'valor_total', round(v_valor, 2));
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_abastecimento(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_abastecimento(jsonb) TO authenticated, service_role;

-- Excluir abastecimento interno devolve o combustível ao tanque (contra-lançamento).
CREATE OR REPLACE FUNCTION public.excluir_abastecimento(p_id uuid, p_tenant_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_mov record;
    v_n int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir abastecimentos.';
    END IF;
    IF p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM abastecimentos a WHERE a.id = p_id AND a.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.';
    END IF;

    FOR v_mov IN
        SELECT m.id FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.observacao = 'abastecimento_id:' || p_id::text
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    LOOP
        PERFORM public.estornar_movimentacao(v_mov.id, p_tenant_id);
        v_n := v_n + 1;
    END LOOP;

    DELETE FROM abastecimentos WHERE id = p_id AND tenant_id = p_tenant_id;
    RETURN jsonb_build_object('success', true, 'movimentacoes_estornadas', v_n);
END;
$function$;

REVOKE ALL ON FUNCTION public.excluir_abastecimento(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.excluir_abastecimento(uuid, uuid) TO authenticated, service_role;
