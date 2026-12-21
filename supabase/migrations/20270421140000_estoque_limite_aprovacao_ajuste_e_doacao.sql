-- EST-16 (2026-12-21): o limite de aprovação do estoque (Admin > Parâmetros do estoque, settings.perda_aprovacao_acima_de)
-- só valia para PERDA e VENCIMENTO; ajuste e doação com custo alto passavam sem aprovador. Agora valem os quatro
-- motivos (comparação sem diferença de caixa/espaços). O limite continua DESLIGADO por padrão (zero): nenhum dos
-- 21 clientes atuais tem limite configurado, então nada muda para ninguém até alguém ligá-lo. Estornos e
-- lançamentos de inventário seguem isentos. Só esse bloco muda; o resto da função é idêntico à versão viva.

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

    -- EST-22 / EST-16: perda, vencimento, ajuste ou doação acima do limite do cliente exige aprovador.
    IF v_tipo IN ('SAIDA', 'CONSUMO') AND upper(btrim(COALESCE(NEW.motivo, ''))) IN ('PERDA', 'VENCIMENTO', 'AJUSTE', 'DOACAO') AND auth.uid() IS NOT NULL
       AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(NEW.origem, '') <> 'INVENTARIO' THEN
        SELECT COALESCE(CASE WHEN (t.settings ->> 'perda_aprovacao_acima_de') ~ '^[0-9]+([.][0-9]+)?$'
                             THEN (t.settings ->> 'perda_aprovacao_acima_de')::NUMERIC END, 0)
          INTO v_limite_perda FROM tenants t WHERE t.id = NEW.tenant_id;
        IF COALESCE(v_limite_perda, 0) > 0
           AND NEW.quantidade * COALESCE(NEW.custo_unitario, 0) > v_limite_perda
           AND NOT public.fn_pode_modulo('logistica', 'approve') THEN
            RAISE EXCEPTION 'PERDA_ACIMA_DO_LIMITE: perdas, ajustes e doações acima de R$ % precisam de um aprovador do estoque.', to_char(v_limite_perda, 'FM999G999G990D00');
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;
