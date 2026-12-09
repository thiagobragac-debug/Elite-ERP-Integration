-- PCT-09 (follow-up pedido pelo PCT-10): a SAÍDA de estoque do manejo sanitário acompanha a edição da data do manejo.
-- O razão movimentacoes_estoque é imutável (UPDATE e DELETE bloqueados), então a data não é "atualizada": a saída
-- antiga é estornada NA DATA ANTIGA e a saída nova é lançada NA DATA NOVA, com o mesmo custo. O resultado líquido é
-- uma saída na data nova. Mês fechado (da data antiga ou da nova) recusa a edição (PERIOD_CLOSED), saldo que não
-- cobre a data nova recusa (SALDO_RETROATIVO) e a edição do manejo inteira é desfeita junto (o gatilho é AFTER UPDATE).
-- Partiu das definições VIVAS (09/12/2026). Idempotente.

-- 1) Custo da saída: o relançamento mantém o custo da saída original (sinal transação-local tauze.manter_custo).
CREATE OR REPLACE FUNCTION public.fn_movimentacao_prepara()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo     TEXT;
    v_storable BOOLEAN;
    v_hoje     DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_custo    NUMERIC;
BEGIN
    -- Tipo: normaliza legados e recusa o que o kardex não entende (antes era no-op silencioso).
    v_tipo := upper(btrim(COALESCE(NEW.tipo, '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' ELSE v_tipo END;
    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'CONSUMO') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada ou saída).', NEW.tipo;
    END IF;
    NEW.tipo := v_tipo;

    SELECT COALESCE(p.is_storable, TRUE) INTO v_storable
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

    RETURN NEW;
END;
$function$;

-- 2) Excluir o manejo não devolve de novo a saída que já foi estornada na troca de data.
CREATE OR REPLACE FUNCTION public.rpc_delete_health_event(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir manejos sanitários.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE sanidade
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, CURRENT_DATE,
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW()
    FROM movimentacoes_estoque m
    WHERE m.tenant_id = v_auth_tenant
      AND m.tipo = 'SAIDA'
      AND m.origem_destino LIKE '%[REF:' || p_id || ']%'
      AND m.origem_destino NOT LIKE '[ESTORNO%'
      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                       WHERE x.tenant_id = v_auth_tenant AND x.observacao = 'estorno_de:' || m.id::text)
      AND NOT EXISTS (
          SELECT 1 FROM movimentacoes_estoque e
          WHERE e.tenant_id = v_auth_tenant
            AND e.tipo = 'ENTRADA'
            AND e.origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:' || p_id || ']%'
      );

    DELETE FROM sanidade_animais
    WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- 3) Gatilho do PCT-10 (trg_sanidade_data_move_filhos) + a saída de estoque.
CREATE OR REPLACE FUNCTION public.trg_sanidade_data_move_filhos()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ref RECORD;
    v_m TEXT[];
    v_dias INT;
    v_antiga TEXT := to_char(OLD.data_manejo, 'DD/MM/YYYY');
    v_nova TEXT := to_char(NEW.data_manejo, 'DD/MM/YYYY');
    v_mov RECORD;
    v_parte RECORD;
    v_soma NUMERIC;
BEGIN
    IF NEW.data_manejo IS NOT DISTINCT FROM OLD.data_manejo OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    -- Saída de estoque do manejo: o razão é imutável, então estorna na data antiga e lança de novo na data nova.
    -- Só as saídas que estão na data antiga do manejo (a baixa nasce na data do manejo) e ainda não estornadas.
    IF EXISTS (SELECT 1 FROM movimentacoes_estoque m
                WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
                  AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
                  AND m.data_movimentacao::date = OLD.data_manejo
                  AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                   WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text)) THEN
        PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
        PERFORM set_config('tauze.manter_custo', '1', true);
        FOR v_mov IN
            SELECT m.* FROM movimentacoes_estoque m
             WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
               AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
               AND m.data_movimentacao::date = OLD.data_manejo
               AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text)
             ORDER BY m.created_at
        LOOP
            -- estorno na data ANTIGA (se o mês dela estiver fechado, o servidor recusa)
            IF NULLIF(NULLIF(btrim(COALESCE(v_mov.lote, '')), ''), 'GERAL') IS NULL THEN
                v_soma := 0;
                FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(v_mov.tenant_id, v_mov.id) LOOP
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                        data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'ENTRADA', v_parte.quantidade, v_mov.custo_unitario,
                        v_mov.data_movimentacao, 'Estorno de movimentação ' || left(v_mov.id::TEXT, 8), 'Sistema Automático',
                        v_parte.lote, v_parte.validade, 'estorno_de:' || v_mov.id::TEXT
                    );
                    v_soma := v_soma + v_parte.quantidade;
                END LOOP;
                IF v_soma < v_mov.quantidade THEN
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                        data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
                    ) VALUES (
                        v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'ENTRADA', v_mov.quantidade - v_soma, v_mov.custo_unitario,
                        v_mov.data_movimentacao, 'Estorno de movimentação ' || left(v_mov.id::TEXT, 8), 'Sistema Automático',
                        NULL, NULL, 'estorno_de:' || v_mov.id::TEXT
                    );
                END IF;
            ELSE
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                    data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
                ) VALUES (
                    v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'ENTRADA', v_mov.quantidade, v_mov.custo_unitario,
                    v_mov.data_movimentacao, 'Estorno de movimentação ' || left(v_mov.id::TEXT, 8), 'Sistema Automático',
                    v_mov.lote, v_mov.data_validade, 'estorno_de:' || v_mov.id::TEXT
                );
            END IF;

            -- a mesma saída, na data NOVA, com o mesmo custo
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao,
                animal_id, lote_pecuario_id
            ) VALUES (
                v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'SAIDA', v_mov.quantidade, v_mov.custo_unitario,
                NEW.data_manejo, v_mov.origem_destino, v_mov.responsavel, v_mov.lote, v_mov.data_validade, v_mov.observacao,
                v_mov.animal_id, v_mov.lote_pecuario_id
            );
        END LOOP;
        PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        PERFORM set_config('tauze.manter_custo', '', true);
    END IF;

    UPDATE sanidade_animais
       SET data_aplicacao = NEW.data_manejo
     WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id;

    FOR v_ref IN
        SELECT r.id, r.observacao
          FROM sanidade r
         WHERE r.tenant_id = NEW.tenant_id
           AND r.id <> NEW.id
           AND r.deleted_at IS NULL
           AND upper(coalesce(r.status, '')) = 'PENDENTE'
           AND r.produto_id IS NOT DISTINCT FROM NEW.produto_id
           AND r.animal_id IS NOT DISTINCT FROM NEW.animal_id
           AND r.lote_id IS NOT DISTINCT FROM NEW.lote_id
           AND r.observacao LIKE 'Reforço agendado (D+%) do manejo de ' || v_antiga
    LOOP
        v_m := regexp_match(v_ref.observacao, '^Reforço agendado \(D\+([0-9]+)\) do manejo de ');
        IF v_m IS NULL THEN
            CONTINUE;
        END IF;
        v_dias := v_m[1]::INT;
        UPDATE sanidade
           SET data_manejo = NEW.data_manejo + v_dias,
               observacao = 'Reforço agendado (D+' || v_dias || ') do manejo de ' || v_nova,
               updated_at = now()
         WHERE id = v_ref.id AND tenant_id = NEW.tenant_id;
    END LOOP;
    RETURN NEW;
END;
$function$;

