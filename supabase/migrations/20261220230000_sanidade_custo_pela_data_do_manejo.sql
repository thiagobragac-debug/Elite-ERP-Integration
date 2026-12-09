-- PCT-09 (follow-up 2 pedido pelo PCT-10): custo do manejo sanitário = custo médio do produto NA DATA DO MANEJO.
--
-- 1) fn_custo_medio_em_info / fn_custo_medio_em: custo médio do produto no fim de um dia, pelo MESMO método do
--    rebuild_kardex_fn (replay por data_movimentacao ASC, created_at ASC; ENTRADA recalcula a média; estorno de
--    ENTRADA retira o valor da entrada; saída comum não mexe na média), parando nas movimentações com data <= p_data.
--    Com depósito: o custo daquele depósito. Sem depósito (NULL): média ponderada pelos saldos positivos de todos os
--    depósitos, como produtos.custo_medio. Sem histórico até a data: devolve o custo médio ATUAL (fallback) e
--    tem_historico = false, para o chamador decidir se mantém o custo que já tem em vez de recalcular.
-- 2) trg_sanidade_data_move_filhos: ao mover a data de um manejo REALIZADO, recalcula pelo custo da NOVA data
--    sanidade_animais.valor_unitario_aplicado / valor_total_aplicado, sanidade.custo e o custo da saída nova do
--    estoque. O estorno continua com o custo ORIGINAL da saída antiga. Sem histórico até a nova data (data anterior à
--    primeira entrada) mantém o custo atual do manejo, sem recalcular com zero.
-- Idempotente. Partiu da definição viva (migration 20261220200000).

CREATE OR REPLACE FUNCTION public.fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS TABLE(custo_medio numeric, tem_historico boolean)
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_dep uuid;
    r RECORD;
    v_qtd numeric;
    v_cm numeric;
    v_teve boolean;
    v_nova numeric;
    v_origem_tipo text;
    v_origem_custo numeric;
    v_soma_q numeric := 0;
    v_soma_v numeric := 0;
    v_ultimo numeric := 0;
    v_tem boolean := false;
    v_atual numeric;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Fallback: custo médio atual (do depósito, se pedido e houver; senão do produto).
    SELECT COALESCE(
               (SELECT NULLIF(s.custo_medio, 0) FROM public.saldos_estoque s
                 WHERE p_deposito_id IS NOT NULL AND s.produto_id = p_produto_id AND s.deposito_id = p_deposito_id),
               (SELECT p.custo_medio FROM public.produtos p WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id),
               0)
      INTO v_atual;

    IF p_produto_id IS NULL OR p_data IS NULL THEN
        RETURN QUERY SELECT v_atual, false;
        RETURN;
    END IF;

    FOR v_dep IN
        SELECT DISTINCT m.deposito_id FROM public.movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id IS NOT NULL
           AND (p_deposito_id IS NULL OR m.deposito_id = p_deposito_id)
    LOOP
        v_qtd := 0; v_cm := 0; v_teve := false;
        FOR r IN
            SELECT m.id, m.tipo, m.quantidade, m.custo_unitario, m.observacao
              FROM public.movimentacoes_estoque m
             WHERE m.tenant_id = p_tenant_id AND m.produto_id = p_produto_id AND m.deposito_id = v_dep
               AND m.data_movimentacao::date <= p_data
             ORDER BY m.data_movimentacao ASC, m.created_at ASC
        LOOP
            IF r.tipo = 'ENTRADA' THEN
                v_teve := true;
                v_nova := v_qtd + r.quantidade;
                IF v_nova > 0 THEN
                    v_cm := ((v_qtd * v_cm) + (r.quantidade * COALESCE(r.custo_unitario, 0))) / v_nova;
                END IF;
                v_qtd := v_nova;
            ELSIF r.tipo IN ('SAIDA', 'CONSUMO') THEN
                v_nova := v_qtd - r.quantidade;
                IF r.tipo = 'SAIDA' AND COALESCE(r.observacao, '') ~ '^estorno_de:[0-9a-fA-F-]{36}$' THEN
                    SELECT x.tipo, COALESCE(x.custo_unitario, 0) INTO v_origem_tipo, v_origem_custo
                      FROM public.movimentacoes_estoque x
                     WHERE x.id = substring(r.observacao from 12)::uuid AND x.tenant_id = p_tenant_id;
                    IF v_origem_tipo IN ('ENTRADA', 'in') AND v_nova > 0 THEN
                        v_cm := GREATEST(((v_qtd * v_cm) - (r.quantidade * v_origem_custo)) / v_nova, 0);
                    END IF;
                END IF;
                v_qtd := v_nova;
            END IF;
        END LOOP;
        IF v_teve THEN
            IF p_deposito_id IS NOT NULL THEN
                v_tem := true; v_ultimo := v_cm;
            ELSIF v_qtd > 0 THEN
                v_tem := true; v_soma_q := v_soma_q + v_qtd; v_soma_v := v_soma_v + (v_qtd * v_cm);
            END IF;
        END IF;
    END LOOP;

    IF NOT v_tem THEN
        RETURN QUERY SELECT v_atual, false;
    ELSIF p_deposito_id IS NOT NULL THEN
        RETURN QUERY SELECT v_ultimo, true;
    ELSE
        RETURN QUERY SELECT v_soma_v / v_soma_q, true;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_custo_medio_em(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT i.custo_medio FROM public.fn_custo_medio_em_info(p_tenant_id, p_produto_id, p_deposito_id, p_data) i;
$function$;

REVOKE ALL ON FUNCTION public.fn_custo_medio_em_info(uuid, uuid, uuid, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_custo_medio_em(uuid, uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_custo_medio_em_info(uuid, uuid, uuid, date) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_custo_medio_em(uuid, uuid, uuid, date) TO authenticated, service_role;

-- 2) Gatilho de edição de data: estoque + custo pela data nova.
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
    v_dep UUID;
    v_custo NUMERIC;
    v_tem BOOLEAN;
    v_recalc BOOLEAN := FALSE;
    v_tem_saida BOOLEAN;
    v_move_saida BOOLEAN;
BEGIN
    IF NEW.data_manejo IS NOT DISTINCT FROM OLD.data_manejo OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    -- Custo na NOVA data (calculado ANTES de lançar qualquer coisa, para o estorno não entrar na média).
    -- Só recalcula se há histórico de entradas até a nova data (senão mantém o custo atual do manejo) e se a saída
    -- de estoque, quando existe, é a que vai ser movida (senão custo e saída ficariam em datas diferentes).
    SELECT EXISTS (SELECT 1 FROM movimentacoes_estoque m
                    WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
                      AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
                      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                       WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text)),
           EXISTS (SELECT 1 FROM movimentacoes_estoque m
                    WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
                      AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
                      AND m.data_movimentacao::date = OLD.data_manejo
                      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                                       WHERE x.tenant_id = NEW.tenant_id AND x.observacao = 'estorno_de:' || m.id::text))
      INTO v_tem_saida, v_move_saida;
    IF upper(coalesce(NEW.status, '')) = 'REALIZADO' AND NEW.produto_id IS NOT NULL AND (v_move_saida OR NOT v_tem_saida) THEN
        SELECT m.deposito_id INTO v_dep FROM movimentacoes_estoque m
         WHERE m.tenant_id = NEW.tenant_id AND m.tipo = 'SAIDA'
           AND m.origem_destino LIKE '%[REF:' || NEW.id || ']%' AND m.origem_destino NOT LIKE '[ESTORNO%'
           AND m.data_movimentacao::date = OLD.data_manejo
         ORDER BY m.created_at LIMIT 1;
        v_dep := COALESCE(v_dep, NEW.deposito_id);
        SELECT i.custo_medio, i.tem_historico INTO v_custo, v_tem
          FROM public.fn_custo_medio_em_info(NEW.tenant_id, NEW.produto_id, v_dep, NEW.data_manejo) i;
        v_recalc := COALESCE(v_tem, FALSE) AND COALESCE(v_custo, 0) > 0;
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
                v_mov.tenant_id, v_mov.fazenda_id, v_mov.produto_id, v_mov.deposito_id, 'SAIDA', v_mov.quantidade, CASE WHEN v_recalc THEN v_custo ELSE v_mov.custo_unitario END,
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

    -- Custo do manejo pelo custo médio da NOVA data (só atualiza as colunas de valor: não dispara o gatilho que
    -- recalcula o custo pelo saldo atual, que só roda ao trocar produto/dose).
    IF v_recalc THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo,
               valor_total_aplicado = quantidade_dose * v_custo
         WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id;
        IF FOUND THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = NEW.id AND tenant_id = NEW.tenant_id), custo),
                   updated_at = now()
             WHERE id = NEW.id AND tenant_id = NEW.tenant_id;
        END IF;
    END IF;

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

