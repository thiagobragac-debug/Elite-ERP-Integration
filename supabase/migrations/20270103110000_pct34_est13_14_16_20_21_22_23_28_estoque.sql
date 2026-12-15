-- PCT-34 (Estoque) — lote 2: EST-16 motivo fechado, EST-22 perdas, EST-13 indicadores, EST-20 painel,
-- EST-21 lotes por depósito e inventário concluído protegido, EST-23 ficha e posição, EST-28 lote atômico
-- e duplicidade de produto, EST-14 campos de farmácia.

-- ============================== EST-16: motivo com valores fechados ==============================
CREATE OR REPLACE FUNCTION public.fn_motivo_normaliza(p_motivo text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    m text := lower(btrim(COALESCE(p_motivo, '')));
BEGIN
    IF m = '' THEN RETURN NULL; END IF;
    IF upper(m) IN ('COMPRA_SEM_NF', 'DOACAO', 'DEVOLUCAO', 'AJUSTE', 'CONSUMO', 'PERDA', 'VENCIMENTO', 'REMANEJAMENTO', 'ESTOQUE_INICIAL') THEN
        RETURN upper(m);
    END IF;
    IF m ~ '^compra' THEN RETURN 'COMPRA_SEM_NF'; END IF;
    IF m ~ '^doa[cç][aã]o' THEN RETURN 'DOACAO'; END IF;
    IF m ~ '^devolu' THEN RETURN 'DEVOLUCAO'; END IF;
    IF m ~ '^ajuste' THEN RETURN 'AJUSTE'; END IF;
    IF m ~ '^consumo' THEN RETURN 'CONSUMO'; END IF;
    IF m ~ '^(perda|quebra)' THEN RETURN 'PERDA'; END IF;
    IF m ~ '^(vencimento|vencido|descarte)' THEN RETURN 'VENCIMENTO'; END IF;
    IF m ~ '^(remanejamento|abastecimento|transfer)' THEN RETURN 'REMANEJAMENTO'; END IF;
    IF m ~ '^estoque inicial' THEN RETURN 'ESTOQUE_INICIAL'; END IF;
    RAISE EXCEPTION 'MOTIVO_INVALIDO: o motivo "%" não é aceito. Use consumo, perda, vencimento, doação, devolução, ajuste, compra sem NF, remanejamento ou estoque inicial.', p_motivo;
END;
$function$;

-- Os valores antigos (texto livre) ficam como estão: a trava vale para as linhas novas.
ALTER TABLE public.movimentacoes_estoque DROP CONSTRAINT IF EXISTS movimentacoes_estoque_motivo_chk;
ALTER TABLE public.movimentacoes_estoque ADD CONSTRAINT movimentacoes_estoque_motivo_chk
    CHECK (motivo IS NULL OR motivo IN ('COMPRA_SEM_NF', 'DOACAO', 'DEVOLUCAO', 'AJUSTE', 'CONSUMO', 'PERDA', 'VENCIMENTO', 'REMANEJAMENTO', 'ESTOQUE_INICIAL')) NOT VALID;

-- Baixa de vencido e giro olham o motivo; o teste por texto fica só para as linhas antigas (motivo nulo).
CREATE OR REPLACE FUNCTION public.fn_saida_e_descarte(p_origem_destino text, p_motivo text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
AS $function$
    SELECT CASE WHEN NULLIF(btrim(COALESCE(p_motivo, '')), '') IS NOT NULL
                THEN upper(btrim(p_motivo)) IN ('PERDA', 'VENCIMENTO')
                ELSE public.fn_saida_e_descarte(p_origem_destino) END;
$function$;

-- ============================== fn_movimentacao_prepara: motivo normalizado + perda (EST-22) ==============================
CREATE OR REPLACE FUNCTION public.fn_movimentacao_prepara()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo     TEXT;
    v_storable BOOLEAN;
    v_controla BOOLEAN;
    v_nome     TEXT;
    v_hoje     DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_custo    NUMERIC;
    v_dias_retro INTEGER;
    v_limite_perda NUMERIC;
BEGIN
    -- Tipo: normaliza legados e recusa o que o kardex não entende (antes era no-op silencioso).
    v_tipo := upper(btrim(COALESCE(NEW.tipo, '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' ELSE v_tipo END;
    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'CONSUMO') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada ou saída).', NEW.tipo;
    END IF;
    NEW.tipo := v_tipo;
    NEW.motivo := public.fn_motivo_normaliza(NEW.motivo);   -- EST-16

    SELECT COALESCE(p.is_storable, TRUE), COALESCE(p.controla_lote, FALSE), p.nome
      INTO v_storable, v_controla, v_nome
      FROM produtos p
     WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Produto inválido para este cliente.';
    END IF;

    IF v_storable AND NEW.deposito_id IS NULL THEN
        RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito da movimentação.';
    END IF;
    IF NEW.deposito_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM depositos d WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id
    ) THEN
        RAISE EXCEPTION 'Depósito inválido para este cliente.';
    END IF;

    -- Entrada com data futura inflaria o saldo de hoje (tolerância de 1 dia p/ fuso).
    IF v_tipo = 'ENTRADA' AND NEW.data_movimentacao > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data da entrada (%) está no futuro.', NEW.data_movimentacao;
    END IF;

    -- EST-18: entrada manual retroativa além do limite exige aprovador.
    IF v_tipo = 'ENTRADA' AND auth.uid() IS NOT NULL
       AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(NEW.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(NEW.origem, '') NOT IN ('INVENTARIO', 'COMPRA') THEN
        SELECT COALESCE(
                 CASE WHEN (t.settings ->> 'estoque_dias_retroativos') ~ '^[0-9]+$'
                      THEN (t.settings ->> 'estoque_dias_retroativos')::INTEGER END, 5)
          INTO v_dias_retro FROM tenants t WHERE t.id = NEW.tenant_id;
        v_dias_retro := COALESCE(v_dias_retro, 5);
        IF NEW.data_movimentacao::DATE < v_hoje - v_dias_retro
           AND NOT public.fn_pode_modulo('logistica', 'approve') THEN
            RAISE EXCEPTION 'DATA_RETROATIVA: lançamentos com mais de % dias de atraso precisam de um aprovador.', v_dias_retro;
        END IF;
    END IF;

    -- EST-06: produto que controla lote só entra com lote e validade.
    IF v_tipo = 'ENTRADA' AND v_controla
       AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(NEW.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(NEW.origem, '') <> 'INVENTARIO'
       AND (NULLIF(NULLIF(btrim(COALESCE(NEW.lote, '')), ''), 'GERAL') IS NULL OR NEW.data_validade IS NULL) THEN
        RAISE EXCEPTION 'LOTE_OBRIGATORIO: informe o lote e a validade de "%" (o cadastro do item exige controle de lote).', v_nome;
    END IF;

    IF NEW.deposito_id IS NOT NULL THEN
        -- Serializa lançamentos do mesmo produto+depósito (checagem de saldo sem corrida).
        PERFORM pg_advisory_xact_lock(hashtextextended(NEW.produto_id::TEXT || ':' || NEW.deposito_id::TEXT, 0));
    END IF;

    -- Custo da saída = custo médio do DEPÓSITO (decidido aqui, no INSERT: o razão é imutável).
    -- Estornos mantêm o custo da linha original.
    IF v_tipo IN ('SAIDA', 'CONSUMO') AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(current_setting('tauze.manter_custo', true), '') <> '1' THEN
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo
          FROM saldos_estoque s
         WHERE s.produto_id = NEW.produto_id AND s.deposito_id = NEW.deposito_id
         LIMIT 1;
        IF v_custo IS NULL THEN
            SELECT NULLIF(p.custo_medio, 0) INTO v_custo FROM produtos p WHERE p.id = NEW.produto_id;
        END IF;
        NEW.custo_unitario := COALESCE(v_custo, NEW.custo_unitario, 0);
    END IF;

    -- EST-22: perda ou vencimento acima do limite do cliente exige aprovador.
    IF v_tipo IN ('SAIDA', 'CONSUMO') AND NEW.motivo IN ('PERDA', 'VENCIMENTO') AND auth.uid() IS NOT NULL
       AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(NEW.origem, '') <> 'INVENTARIO' THEN
        SELECT COALESCE(CASE WHEN (t.settings ->> 'perda_aprovacao_acima_de') ~ '^[0-9]+([.][0-9]+)?$'
                             THEN (t.settings ->> 'perda_aprovacao_acima_de')::NUMERIC END, 0)
          INTO v_limite_perda FROM tenants t WHERE t.id = NEW.tenant_id;
        IF COALESCE(v_limite_perda, 0) > 0
           AND NEW.quantidade * COALESCE(NEW.custo_unitario, 0) > v_limite_perda
           AND NOT public.fn_pode_modulo('logistica', 'approve') THEN
            RAISE EXCEPTION 'PERDA_ACIMA_DO_LIMITE: perdas acima de R$ % precisam de um aprovador do estoque.', to_char(v_limite_perda, 'FM999G999G990D00');
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

-- Baixa de vencido: o motivo decide (EST-16).
CREATE OR REPLACE FUNCTION public.fn_movimentacao_bloqueia_vencido()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_data      date := COALESCE(NEW.data_movimentacao::date, (timezone('America/Sao_Paulo', now()))::date);
    v_obs       text := COALESCE(NEW.observacao, '');
    v_lote      text := NULLIF(NULLIF(btrim(COALESCE(NEW.lote, '')), ''), 'GERAL');
    v_permite   boolean;
    v_val       date;
    v_qtd_lote  numeric;
    v_total     numeric;
    v_vencido   numeric;
    v_lotes     text;
BEGIN
    IF NEW.deposito_id IS NULL
       OR v_obs LIKE 'estorno_de:%'
       OR v_obs LIKE 'transfer_id:%'
       OR COALESCE(NEW.origem, '') = 'INVENTARIO' THEN
        RETURN NEW;
    END IF;

    SELECT COALESCE((t.settings->>'permitir_consumo_vencido')::boolean, FALSE) INTO v_permite
      FROM tenants t WHERE t.id = NEW.tenant_id;
    IF COALESCE(v_permite, FALSE) THEN
        RETURN NEW;
    END IF;

    IF NEW.tipo = 'ENTRADA' THEN
        IF NEW.data_validade IS NOT NULL AND NEW.data_validade < v_data THEN
            RAISE EXCEPTION 'VALIDADE_VENCIDA: a validade informada (%) é anterior à data da entrada (%). Produto vencido não entra no estoque.',
                to_char(NEW.data_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY');
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.tipo NOT IN ('SAIDA', 'CONSUMO') OR public.fn_saida_e_descarte(NEW.origem_destino, NEW.motivo) THEN
        RETURN NEW;
    END IF;

    -- Atalho: produto+depósito sem nenhuma entrada com validade vencida nessa data.
    IF NOT EXISTS (
        SELECT 1 FROM movimentacoes_estoque m
         WHERE m.tenant_id = NEW.tenant_id
           AND m.produto_id = NEW.produto_id
           AND m.deposito_id = NEW.deposito_id
           AND m.tipo = 'ENTRADA'
           AND m.data_validade IS NOT NULL
           AND m.data_validade < v_data
    ) THEN
        RETURN NEW;
    END IF;

    -- Lote informado e conhecido: basta olhar a validade dele.
    IF v_lote IS NOT NULL THEN
        SELECT s.validade, s.quantidade INTO v_val, v_qtd_lote
          FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
         WHERE s.papel = 'SALDO' AND s.lote = v_lote;
        IF FOUND THEN
            IF v_val IS NOT NULL AND v_val < v_data THEN
                RAISE EXCEPTION 'LOTE_VENCIDO: o lote "%" venceu em % e não pode ser consumido. Para dar baixa dele, lance a saída com o motivo "Vencimento".',
                    v_lote, to_char(v_val, 'DD/MM/YYYY');
            END IF;
            RETURN NEW;
        END IF;
        -- lote desconhecido: a simulação trata como saída sem lote
    END IF;

    SELECT COALESCE(SUM(s.quantidade), 0),
           COALESCE(SUM(s.quantidade) FILTER (WHERE s.papel = 'SALDO' AND s.validade IS NOT NULL AND s.validade < v_data), 0),
           string_agg(s.lote, ', ' ORDER BY s.validade) FILTER (WHERE s.papel = 'SALDO' AND s.validade IS NOT NULL AND s.validade < v_data)
      INTO v_total, v_vencido, v_lotes
      FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
     WHERE s.papel IN ('SALDO', 'SEM_LOTE');

    -- Acima do saldo total quem responde é a trava de saldo negativo (mensagem própria).
    IF v_vencido > 0 AND NEW.quantidade > (v_total - v_vencido) AND NEW.quantidade <= v_total THEN
        RAISE EXCEPTION 'LOTE_VENCIDO: só há % dentro da validade neste depósito; % estão em lote vencido (%). Dê baixa do vencido lançando uma saída com o motivo "Vencimento".',
            ((v_total - v_vencido)::float8)::text, (v_vencido::float8)::text, v_lotes;
    END IF;

    RETURN NEW;
END;
$function$;

-- ============================== EST-13: indicadores de movimentações com período e em valor ==============================
DROP FUNCTION IF EXISTS public.get_inventory_kpis(uuid, uuid);
CREATE OR REPLACE FUNCTION public.get_inventory_kpis(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid,
    p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_entradas integer; v_saidas integer; v_transferencias integer;
    v_valor_entradas numeric; v_valor_saidas numeric;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    -- Linhas do período, sem estornos e sem as linhas que foram estornadas.
    WITH base AS (
        SELECT m.tipo, m.quantidade, COALESCE(m.custo_unitario, 0) AS custo, COALESCE(m.observacao, '') AS obs
          FROM public.movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.deleted_at IS NULL
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
           AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
           AND (p_de IS NULL OR m.data_movimentacao >= p_de)
           AND (p_ate IS NULL OR m.data_movimentacao <= p_ate)
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
    )
    SELECT COUNT(*) FILTER (WHERE tipo IN ('ENTRADA', 'in') AND obs NOT LIKE 'transfer_id:%'),
           COUNT(*) FILTER (WHERE tipo IN ('SAIDA', 'CONSUMO', 'out') AND obs NOT LIKE 'transfer_id:%'),
           COUNT(DISTINCT obs) FILTER (WHERE obs LIKE 'transfer_id:%'),
           COALESCE(SUM(quantidade * custo) FILTER (WHERE tipo IN ('ENTRADA', 'in') AND obs NOT LIKE 'transfer_id:%'), 0),
           COALESCE(SUM(quantidade * custo) FILTER (WHERE tipo IN ('SAIDA', 'CONSUMO', 'out') AND obs NOT LIKE 'transfer_id:%'), 0)
      INTO v_entradas, v_saidas, v_transferencias, v_valor_entradas, v_valor_saidas
      FROM base;

    RETURN json_build_object(
        'total', v_entradas + v_saidas + v_transferencias,
        'entradas', v_entradas,
        'saidas', v_saidas,
        'transferencias', v_transferencias,
        'valor_entradas', v_valor_entradas,
        'valor_saidas', v_valor_saidas
    );
END;
$function$;

-- ============================== EST-20: painel do estoque com o mesmo escopo ==============================
DROP FUNCTION IF EXISTS public.get_inventory_dashboard_stats(uuid, uuid);
CREATE OR REPLACE FUNCTION public.get_inventory_dashboard_stats(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_deposito_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_capital numeric;
    v_rupturas integer;
    v_a_vencer integer;
    v_vencidos integer;
    v_saidas_90d numeric;
    v_giro numeric;
    v_acuracidade numeric;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_dias_alerta integer;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;
    SELECT COALESCE(NULLIF((settings->>'dias_alerta_vencimento')::integer, 0), 30) INTO v_dias_alerta
      FROM tenants WHERE id = p_tenant_id;
    v_dias_alerta := COALESCE(v_dias_alerta, 30);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(s.quantidade * s.custo_medio), 0) INTO v_capital
      FROM public.saldos_estoque s
      JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_storable = true
      JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
     WHERE s.tenant_id = p_tenant_id
       AND s.quantidade > 0
       AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR d.id = p_deposito_id);

    -- Rupturas: itens com saldo (no escopo escolhido) abaixo do mínimo.
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND COALESCE(p.estoque_minimo, 0) > 0
       AND (SELECT COALESCE(SUM(s.quantidade), 0)
              FROM public.saldos_estoque s
              JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
             WHERE s.produto_id = p.id
               AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
               AND (p_deposito_id IS NULL OR d.id = p_deposito_id)) < p.estoque_minimo;

    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + v_dias_alerta),
           COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade < v_hoje)
      INTO v_a_vencer, v_vencidos
      FROM public.get_lotes_estoque(p_tenant_id, p_fazenda_id, NULL) l
     WHERE l.validade IS NOT NULL
       AND (p_deposito_id IS NULL OR l.deposito_id = p_deposito_id);

    -- Giro anualizado: consumo dos últimos 90 dias (sem transferências, estornos, perdas e ajustes).
    SELECT COALESCE(SUM(m.quantidade * COALESCE(m.custo_unitario, 0)), 0) INTO v_saidas_90d
      FROM public.movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
       AND m.deleted_at IS NULL
       AND m.data_movimentacao >= v_hoje - 90
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.origem, '') NOT IN ('INVENTARIO', 'AJUSTE')
       AND (CASE WHEN NULLIF(btrim(COALESCE(m.motivo, '')), '') IS NOT NULL
                 THEN upper(btrim(m.motivo)) NOT IN ('PERDA', 'VENCIMENTO', 'AJUSTE', 'DOACAO')
                      AND lower(btrim(m.motivo)) !~ '^(perda|quebra|ajuste|vencimento|doa[cç][aã]o|descarte)'
                 ELSE COALESCE(m.origem_destino, '') !~* '^[[:space:]]*(Perda|Quebra|Ajuste|Vencimento|Doa[cç][aã]o|Descarte)' END)
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT);
    v_giro := CASE WHEN v_capital > 0 THEN ROUND((v_saidas_90d * 365.0 / 90.0) / v_capital, 2) ELSE 0 END;

    SELECT ROUND(AVG(a.accuracy), 1) INTO v_acuracidade
      FROM public.auditorias_estoque a
     WHERE a.tenant_id = p_tenant_id
       AND a.status = 'completed'
       AND a.accuracy IS NOT NULL
       AND a.data >= v_hoje - 180
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
       AND (p_deposito_id IS NULL OR a.deposito_id = p_deposito_id);

    RETURN json_build_object(
        'capital_imobilizado', v_capital,
        'itens_ruptura', v_rupturas,
        'itens_maturidade', COALESCE(v_a_vencer, 0),
        'itens_vencidos', COALESCE(v_vencidos, 0),
        'dias_alerta_vencimento', v_dias_alerta,
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;

-- Curva ABC completa (A até 80% do valor acumulado, B até 95%, C o resto), no escopo de fazenda/depósito.
DROP FUNCTION IF EXISTS public.get_abc_curve(uuid, uuid);
CREATE OR REPLACE FUNCTION public.get_abc_curve(
    p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_warehouse_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_warehouse_id); END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a curva ABC do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               SUM(s.quantidade) AS quantidade, SUM(s.quantidade * s.custo_medio) AS valor_total
          FROM public.saldos_estoque s
          JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
          JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_active = TRUE
         WHERE s.tenant_id = p_tenant_id AND s.quantidade > 0
           AND (p_warehouse_id IS NULL OR s.deposito_id = p_warehouse_id)
           AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
         GROUP BY p.id, p.nome, p.unidade
    ),
    tot AS (SELECT SUM(valor_total) AS total FROM base WHERE valor_total > 0),
    cum AS (
        SELECT b.*, t.total,
               SUM(b.valor_total) OVER (ORDER BY b.valor_total DESC, b.nome) AS acumulado
          FROM base b CROSS JOIN tot t WHERE b.valor_total > 0
    ),
    cls AS (
        SELECT *, CASE WHEN ((acumulado - valor_total) / total) * 100 < 80 THEN 'A'
                       WHEN ((acumulado - valor_total) / total) * 100 < 95 THEN 'B'
                       ELSE 'C' END AS classe
          FROM cum
    )
    SELECT jsonb_agg(jsonb_build_object(
               'produto_id', produto_id, 'nome', nome, 'valor_total', valor_total, 'quantidade', quantidade,
               'unidade', unidade, 'percentage', (valor_total / total) * 100,
               'accumulated_pct', (acumulado / total) * 100, 'classification', classe
           ) ORDER BY valor_total DESC, nome)
      INTO v_result
      FROM (SELECT * FROM cls ORDER BY valor_total DESC, nome LIMIT 1000) x;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- Cobertura: todos os itens com consumo, do menor para o maior número de dias (data de São Paulo).
DROP FUNCTION IF EXISTS public.get_stock_coverage(uuid, uuid);
CREATE OR REPLACE FUNCTION public.get_stock_coverage(
    p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result jsonb;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_warehouse_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_warehouse_id); END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a cobertura do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    WITH consumo AS (
        SELECT m.produto_id, SUM(m.quantidade) AS q_saida
          FROM movimentacoes_estoque m
          JOIN depositos d ON d.id = m.deposito_id
         WHERE m.tenant_id = p_tenant_id
           AND m.tipo IN ('SAIDA', 'CONSUMO')
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
           AND m.data_movimentacao >= v_hoje - 30
           AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND (p_warehouse_id IS NULL OR m.deposito_id = p_warehouse_id)
           AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT)
         GROUP BY m.produto_id
    ),
    cobertura AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                           JOIN depositos d2 ON d2.id = s.deposito_id
                          WHERE s.produto_id = p.id
                            AND (p_warehouse_id IS NULL OR s.deposito_id = p_warehouse_id)
                            AND (p_fazenda_id IS NULL OR d2.fazenda_id = p_fazenda_id)), 0) AS estoque,
               c.q_saida / 30.0 AS consumo_diario
          FROM consumo c
          JOIN produtos p ON p.id = c.produto_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND c.q_saida > 0
    )
    SELECT jsonb_agg(jsonb_build_object(
               'produto_id', produto_id, 'nome', nome, 'unidade', unidade,
               'currentStock', estoque, 'dailyConsumption', consumo_diario,
               'days', GREATEST(FLOOR(estoque / consumo_diario), 0)
           ) ORDER BY FLOOR(estoque / consumo_diario) ASC, nome)
      INTO v_result
      FROM cobertura;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- ============================== EST-21: lotes por depósito e inventário concluído protegido ==============================
CREATE OR REPLACE FUNCTION public.get_lotes_deposito(
    p_tenant_id uuid, p_deposito_id uuid, p_produto_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(produto_id uuid, produto_nome text, deposito_id uuid, lote text, validade date, quantidade numeric, dias_para_vencer integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    PERFORM auth_helpers.exige_deposito(p_deposito_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar lotes de estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT g.pid, g.pnome, p_deposito_id, s.lote, s.validade, s.quantidade,
           CASE WHEN s.validade IS NULL THEN NULL ELSE (s.validade - v_hoje)::int END
      FROM (
            SELECT DISTINCT m.produto_id AS pid, p.nome AS pnome
              FROM movimentacoes_estoque m
              JOIN produtos p ON p.id = m.produto_id AND p.deleted_at IS NULL
             WHERE m.tenant_id = p_tenant_id
               AND m.deposito_id = p_deposito_id
               AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
               AND m.deleted_at IS NULL
               AND NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') IS NOT NULL
               AND (p_produto_id IS NULL OR m.produto_id = p_produto_id)
           ) g
     CROSS JOIN LATERAL public.fn_simula_lotes(p_tenant_id, g.pid, p_deposito_id) s
     WHERE s.papel = 'SALDO'
     ORDER BY g.pid, s.validade NULLS LAST, s.lote;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.get_lotes_deposito(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_lotes_deposito(uuid, uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_auditoria_protege_concluida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF OLD.status = 'completed' THEN
        RAISE EXCEPTION 'INVENTARIO_CONCLUIDO: inventário concluído não pode ser excluído (os ajustes dele já estão no razão do estoque).';
    END IF;
    RETURN OLD;
END;
$function$;
DROP TRIGGER IF EXISTS trg_auditoria_protege_concluida ON public.auditorias_estoque;
CREATE TRIGGER trg_auditoria_protege_concluida
    BEFORE DELETE ON public.auditorias_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_auditoria_protege_concluida();

-- ============================== EST-23: ficha do item e posição em uma data ==============================
CREATE OR REPLACE FUNCTION public.get_kardex(
    p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid,
    p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date)
 RETURNS TABLE(ordem integer, mov_id uuid, data_movimentacao date, created_at timestamptz, tipo text,
               origem_destino text, lote text, quantidade numeric, custo_unitario numeric,
               saldo numeric, custo_medio numeric, valor_saldo numeric, saldo_anterior boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_saldo numeric := 0;
    v_custo numeric := 0;
    v_novo numeric;
    v_origem_tipo text;
    v_origem_custo numeric;
    v_ordem integer := 0;
    v_emitiu_anterior boolean := FALSE;
    r RECORD;
BEGIN
    PERFORM auth_helpers.exige_deposito(p_deposito_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a ficha do item.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    FOR r IN
        SELECT m.id AS m_id, m.tipo AS m_tipo, m.quantidade AS m_qtd, m.custo_unitario AS m_custo, m.observacao AS m_obs,
               m.data_movimentacao AS m_data, m.created_at AS m_criado, m.origem_destino AS m_od, m.lote AS m_lote
          FROM public.movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id = p_deposito_id
         ORDER BY m.data_movimentacao ASC, m.created_at ASC
    LOOP
        -- Primeira linha do intervalo: o saldo que vinha antes.
        IF p_de IS NOT NULL AND r.m_data >= p_de AND NOT v_emitiu_anterior THEN
            v_emitiu_anterior := TRUE;
            RETURN QUERY SELECT 0, NULL::uuid, p_de, NULL::timestamptz, 'SALDO_ANTERIOR'::text, 'Saldo anterior'::text,
                                NULL::text, NULL::numeric, NULL::numeric, v_saldo, v_custo, v_saldo * v_custo, TRUE;
        END IF;

        IF r.m_tipo = 'ENTRADA' THEN
            v_novo := v_saldo + r.m_qtd;
            IF v_saldo <= 0 THEN
                IF v_novo > 0 THEN v_custo := COALESCE(r.m_custo, 0); END IF;
            ELSIF v_novo > 0 THEN
                v_custo := ((v_saldo * v_custo) + (r.m_qtd * COALESCE(r.m_custo, 0))) / v_novo;
            END IF;
            v_saldo := v_novo;
        ELSIF r.m_tipo IN ('SAIDA', 'CONSUMO') THEN
            v_novo := v_saldo - r.m_qtd;
            IF r.m_tipo = 'SAIDA' AND COALESCE(r.m_obs, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                SELECT o.tipo, COALESCE(o.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                  FROM public.movimentacoes_estoque o
                 WHERE o.id = substring(r.m_obs from 12)::uuid AND o.tenant_id = p_tenant_id;
                IF v_origem_tipo IN ('ENTRADA', 'in') AND v_novo > 0 THEN
                    v_custo := GREATEST(((v_saldo * v_custo) - (r.m_qtd * v_origem_custo)) / v_novo, 0);
                END IF;
            END IF;
            v_saldo := v_novo;
        END IF;

        IF (p_de IS NULL OR r.m_data >= p_de) AND (p_ate IS NULL OR r.m_data <= p_ate) THEN
            v_ordem := v_ordem + 1;
            RETURN QUERY SELECT v_ordem, r.m_id, r.m_data, r.m_criado, r.m_tipo, r.m_od, r.m_lote,
                                r.m_qtd, r.m_custo, v_saldo, v_custo, v_saldo * v_custo, FALSE;
        END IF;
        IF p_ate IS NOT NULL AND r.m_data > p_ate THEN
            EXIT;
        END IF;
    END LOOP;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.get_kardex(uuid, uuid, uuid, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_kardex(uuid, uuid, uuid, date, date) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_posicao_estoque(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_data date DEFAULT NULL::date)
 RETURNS TABLE(produto_id uuid, produto_nome text, unidade text, deposito_id uuid, deposito_nome text,
               quantidade numeric, custo_medio numeric, valor numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_data date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_saldo numeric; v_custo numeric; v_novo numeric; v_origem_tipo text; v_origem_custo numeric;
    v_par RECORD; r RECORD;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a posição do estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    FOR v_par IN
        SELECT DISTINCT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome, p.unidade AS punid, d.nome AS dnome
          FROM public.movimentacoes_estoque m
          JOIN public.produtos p ON p.id = m.produto_id
          JOIN public.depositos d ON d.id = m.deposito_id
         WHERE m.tenant_id = p_tenant_id AND m.deposito_id IS NOT NULL AND m.data_movimentacao <= v_data
           AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)
         ORDER BY p.nome, d.nome
    LOOP
        v_saldo := 0; v_custo := 0;
        FOR r IN
            SELECT m.tipo AS m_tipo, m.quantidade AS m_qtd, m.custo_unitario AS m_custo, m.observacao AS m_obs
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = p_tenant_id AND m.produto_id = v_par.pid AND m.deposito_id = v_par.did
               AND m.data_movimentacao <= v_data
             ORDER BY m.data_movimentacao ASC, m.created_at ASC
        LOOP
            IF r.m_tipo = 'ENTRADA' THEN
                v_novo := v_saldo + r.m_qtd;
                IF v_saldo <= 0 THEN
                    IF v_novo > 0 THEN v_custo := COALESCE(r.m_custo, 0); END IF;
                ELSIF v_novo > 0 THEN
                    v_custo := ((v_saldo * v_custo) + (r.m_qtd * COALESCE(r.m_custo, 0))) / v_novo;
                END IF;
                v_saldo := v_novo;
            ELSIF r.m_tipo IN ('SAIDA', 'CONSUMO') THEN
                v_novo := v_saldo - r.m_qtd;
                IF r.m_tipo = 'SAIDA' AND COALESCE(r.m_obs, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                    SELECT o.tipo, COALESCE(o.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                      FROM public.movimentacoes_estoque o
                     WHERE o.id = substring(r.m_obs from 12)::uuid AND o.tenant_id = p_tenant_id;
                    IF v_origem_tipo IN ('ENTRADA', 'in') AND v_novo > 0 THEN
                        v_custo := GREATEST(((v_saldo * v_custo) - (r.m_qtd * v_origem_custo)) / v_novo, 0);
                    END IF;
                END IF;
                v_saldo := v_novo;
            END IF;
        END LOOP;
        IF v_saldo <> 0 THEN
            RETURN QUERY SELECT v_par.pid, v_par.pnome, v_par.punid, v_par.did, v_par.dnome, v_saldo, v_custo, v_saldo * v_custo;
        END IF;
    END LOOP;
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.get_posicao_estoque(uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_posicao_estoque(uuid, uuid, date) TO authenticated;

-- ============================== EST-28: vários itens numa transação e produto sem duplicidade ==============================
CREATE OR REPLACE FUNCTION public.registrar_movimentacoes_estoque(payloads jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_item jsonb;
    v_res jsonb;
    v_todos jsonb := '[]'::jsonb;
    v_n integer := 0;
BEGIN
    IF payloads IS NULL OR jsonb_typeof(payloads) <> 'array' OR jsonb_array_length(payloads) = 0 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Adicione pelo menos um item à movimentação.');
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(payloads) LOOP
        v_n := v_n + 1;
        v_res := public.registrar_movimentacao_estoque(v_item);
        IF NOT COALESCE((v_res ->> 'success')::boolean, FALSE) THEN
            -- Falha de qualquer item: nada do lote fica gravado (o bloco de exceção desfaz tudo).
            RAISE EXCEPTION '%', COALESCE(v_res ->> 'error', 'erro ao registrar a movimentação') || ' (item ' || v_n || ')';
        END IF;
        v_todos := v_todos || jsonb_build_array(v_res);
    END LOOP;
    RETURN jsonb_build_object('success', true, 'itens', v_todos);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;
REVOKE EXECUTE ON FUNCTION public.registrar_movimentacoes_estoque(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_movimentacoes_estoque(jsonb) TO authenticated;

CREATE UNIQUE INDEX IF NOT EXISTS ux_produtos_nome_tenant
    ON public.produtos (tenant_id, lower(btrim(nome))) WHERE deleted_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS ux_produtos_ean_tenant
    ON public.produtos (tenant_id, ean) WHERE ean IS NOT NULL AND btrim(ean) <> '' AND deleted_at IS NULL;

-- ============================== EST-14: campos de farmácia veterinária ==============================
ALTER TABLE public.produtos
    ADD COLUMN IF NOT EXISTS codigo text,
    ADD COLUMN IF NOT EXISTS principio_ativo text,
    ADD COLUMN IF NOT EXISTS classe_terapeutica text,
    ADD COLUMN IF NOT EXISTS via_aplicacao text,
    ADD COLUMN IF NOT EXISTS dose_padrao numeric,
    ADD COLUMN IF NOT EXISTS dose_unidade text,
    ADD COLUMN IF NOT EXISTS registro_mapa text,
    ADD COLUMN IF NOT EXISTS fabricante text,
    ADD COLUMN IF NOT EXISTS armazenagem text,
    ADD COLUMN IF NOT EXISTS exige_receita boolean NOT NULL DEFAULT false;
CREATE UNIQUE INDEX IF NOT EXISTS ux_produtos_codigo_tenant
    ON public.produtos (tenant_id, lower(btrim(codigo))) WHERE codigo IS NOT NULL AND btrim(codigo) <> '' AND deleted_at IS NULL;
