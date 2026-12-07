-- Estoque: lote vencido e inventário sem contagem.
--
-- Achados da revisão de 2026-12-07 (confirmados ao vivo):
--   1. Entrada aceitava validade já vencida, sem aviso.
--   2. Saída sem lote consumia primeiro o lote VENCIDO (FEFO puro): ivermectina vencida em 30/11
--      foi baixada como "Consumo Interno" em 07/12.
--   3. execute_audit_count aceitava a lista de contagem vazia e concluía o inventário com
--      100% de acuracidade sem nada contado.
--
-- Regras novas:
--   * ENTRADA com data_validade anterior à data do movimento é recusada (VALIDADE_VENCIDA).
--   * SAIDA/CONSUMO "normal" não tira de lote vencido na data do movimento:
--       - com lote informado e vencido  → recusada (LOTE_VENCIDO);
--       - sem lote → a simulação consome estoque sem lote, depois lotes DENTRO da validade;
--         se a quantidade só fecha usando lote vencido → recusada (LOTE_VENCIDO).
--   * Baixa de vencido: saída com motivo "Vencimento" / "Perda / Quebra" (origem_destino). Essa
--     saída consome os lotes vencidos primeiro.
--   * Isentos: estornos (estorno_de:), pernas de transferência (transfer_id:), ajustes de
--     inventário (origem = 'INVENTARIO') e tenants com settings.permitir_consumo_vencido = true.
--   * Inventário: lista de contagem vazia ou quantidade negativa é recusada.
--
-- A simulação de lotes (antes duplicada em get_lotes_estoque e fn_consumo_por_lote) passa a ter
-- um único núcleo, fn_simula_lotes, para as duas funções nunca divergirem.
-- Não altera fn_movimentacao_prepara nem rebuild_kardex_fn (há outra migration pendente nelas).

-- ── 1. Motivo de saída que é baixa de perda/vencimento ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_saida_e_descarte(p_origem_destino text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $function$
    SELECT lower(btrim(COALESCE(p_origem_destino, ''))) ~ '^(vencimento|vencido|perda|descarte)';
$function$;

-- ── 2. Núcleo da simulação cronológica de lotes de um produto num depósito ─────────────────
-- papel = 'SALDO'    → saldo final de cada lote (só quando p_movimentacao_id é nulo)
-- papel = 'SEM_LOTE' → saldo final do estoque sem lote (idem)
-- papel = 'CONSUMO'  → de quais lotes a saída p_movimentacao_id tirou (lote nulo = sem lote)
CREATE OR REPLACE FUNCTION public.fn_simula_lotes(
    p_tenant_id uuid,
    p_produto_id uuid,
    p_deposito_id uuid,
    p_movimentacao_id uuid DEFAULT NULL
)
RETURNS TABLE(papel text, lote text, validade date, quantidade numeric)
LANGUAGE plpgsql
STABLE
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    r RECORD;
    v_lotes text[] := ARRAY[]::text[];
    v_vals date[] := ARRAY[]::date[];
    v_qtds numeric[] := ARRAY[]::numeric[];
    v_pool numeric := 0;
    v_idx int;
    v_resto numeric;
    v_take numeric;
    v_best int;
    v_etapa int;
    v_alvo boolean;
    i int;
BEGIN
    FOR r IN
        SELECT m.id AS mid,
               NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') AS lote,
               m.data_validade AS val, m.quantidade AS qtd,
               m.data_movimentacao::date AS dmov,
               CASE WHEN m.tipo = 'ENTRADA' THEN 1
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') THEN -1 ELSE 0 END AS sinal,
               (COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
                AND public.fn_saida_e_descarte(m.origem_destino)) AS descarte
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.produto_id = p_produto_id
           AND m.deposito_id = p_deposito_id
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
         ORDER BY m.data_movimentacao, m.created_at,
                  (CASE WHEN m.tipo = 'ENTRADA' THEN 0 ELSE 1 END), m.id
    LOOP
        IF r.sinal = 0 THEN
            CONTINUE;
        END IF;

        IF r.sinal = 1 THEN
            IF r.lote IS NULL THEN
                v_pool := v_pool + r.qtd;
            ELSE
                v_idx := array_position(v_lotes, r.lote);
                IF v_idx IS NULL THEN
                    v_lotes := v_lotes || r.lote;
                    v_vals := v_vals || r.val;
                    v_qtds := v_qtds || r.qtd;
                ELSE
                    v_qtds[v_idx] := v_qtds[v_idx] + r.qtd;
                    IF v_vals[v_idx] IS NULL OR (r.val IS NOT NULL AND r.val < v_vals[v_idx]) THEN
                        v_vals[v_idx] := r.val;
                    END IF;
                END IF;
            END IF;
            CONTINUE;
        END IF;

        -- saída
        v_alvo := COALESCE(r.mid = p_movimentacao_id, FALSE);
        v_idx := CASE WHEN r.lote IS NULL THEN NULL ELSE array_position(v_lotes, r.lote) END;

        IF v_idx IS NOT NULL THEN
            -- lote informado e conhecido: sai dele
            IF v_alvo THEN
                papel := 'CONSUMO'; lote := v_lotes[v_idx]; validade := v_vals[v_idx];
                quantidade := LEAST(v_qtds[v_idx], r.qtd);
                IF quantidade > 0 THEN
                    RETURN NEXT;
                END IF;
                RETURN;
            END IF;
            v_qtds[v_idx] := GREATEST(v_qtds[v_idx] - r.qtd, 0);
            CONTINUE;
        END IF;

        -- sem lote (ou lote desconhecido). Ordem de consumo:
        --   etapa 1: lotes VENCIDOS na data do movimento  → só na baixa de perda/vencimento
        --   etapa 2: estoque sem lote
        --   etapa 3: lotes DENTRO da validade (FEFO)      → só na saída normal
        --   etapa 4: o que sobrar, em FEFO (histórico antigo; a saída nova que dependeria disto
        --            é recusada pelo gatilho trg_02_movimentacao_bloqueia_vencido)
        v_resto := r.qtd;
        FOR v_etapa IN 1 .. 4 LOOP
            EXIT WHEN v_resto <= 0;

            IF v_etapa = 2 THEN
                v_take := LEAST(v_pool, v_resto);
                IF v_take > 0 THEN
                    IF v_alvo THEN
                        papel := 'CONSUMO'; lote := NULL; validade := NULL; quantidade := v_take;
                        RETURN NEXT;
                    END IF;
                    v_pool := v_pool - v_take;
                    v_resto := v_resto - v_take;
                END IF;
                CONTINUE;
            END IF;

            IF (v_etapa = 1 AND NOT r.descarte) OR (v_etapa = 3 AND r.descarte) THEN
                CONTINUE;
            END IF;

            WHILE v_resto > 0 LOOP
                v_best := NULL;
                FOR i IN 1 .. COALESCE(array_length(v_lotes, 1), 0) LOOP
                    IF v_qtds[i] > 0
                       AND (
                            v_etapa = 4
                            OR (v_etapa = 1 AND v_vals[i] IS NOT NULL AND v_vals[i] < r.dmov)
                            OR (v_etapa = 3 AND (v_vals[i] IS NULL OR v_vals[i] >= r.dmov))
                       )
                       AND (
                            v_best IS NULL
                            OR (v_vals[i] IS NOT NULL AND (v_vals[v_best] IS NULL OR v_vals[i] < v_vals[v_best]))
                       )
                    THEN
                        v_best := i;
                    END IF;
                END LOOP;
                EXIT WHEN v_best IS NULL;
                v_take := LEAST(v_qtds[v_best], v_resto);
                IF v_alvo THEN
                    papel := 'CONSUMO'; lote := v_lotes[v_best]; validade := v_vals[v_best];
                    quantidade := v_take;
                    RETURN NEXT;
                END IF;
                v_qtds[v_best] := v_qtds[v_best] - v_take;
                v_resto := v_resto - v_take;
            END LOOP;
        END LOOP;

        IF v_alvo THEN
            RETURN;
        END IF;
    END LOOP;

    IF p_movimentacao_id IS NULL THEN
        FOR i IN 1 .. COALESCE(array_length(v_lotes, 1), 0) LOOP
            IF v_qtds[i] > 0 THEN
                papel := 'SALDO'; lote := v_lotes[i]; validade := v_vals[i]; quantidade := v_qtds[i];
                RETURN NEXT;
            END IF;
        END LOOP;
        IF v_pool > 0 THEN
            papel := 'SEM_LOTE'; lote := NULL; validade := NULL; quantidade := v_pool;
            RETURN NEXT;
        END IF;
    END IF;
    RETURN;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_simula_lotes(uuid, uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_simula_lotes(uuid, uuid, uuid, uuid) TO service_role;

-- ── 3. fn_consumo_por_lote: mesma assinatura, agora sobre o núcleo ─────────────────────────
CREATE OR REPLACE FUNCTION public.fn_consumo_por_lote(p_tenant_id uuid, p_movimentacao_id uuid)
RETURNS TABLE(lote text, validade date, quantidade numeric)
LANGUAGE plpgsql
STABLE
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_produto uuid;
    v_deposito uuid;
BEGIN
    SELECT m.produto_id, m.deposito_id INTO v_produto, v_deposito
      FROM movimentacoes_estoque m
     WHERE m.id = p_movimentacao_id AND m.tenant_id = p_tenant_id;
    IF NOT FOUND OR v_deposito IS NULL THEN
        RETURN;
    END IF;

    RETURN QUERY
    SELECT s.lote, s.validade, s.quantidade
      FROM public.fn_simula_lotes(p_tenant_id, v_produto, v_deposito, p_movimentacao_id) s
     WHERE s.papel = 'CONSUMO';
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_consumo_por_lote(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_consumo_por_lote(uuid, uuid) TO service_role;

-- ── 4. get_lotes_estoque: mesma assinatura e mesmo retorno, agora sobre o núcleo ───────────
CREATE OR REPLACE FUNCTION public.get_lotes_estoque(
    p_tenant_id uuid,
    p_fazenda_id uuid DEFAULT NULL::uuid,
    p_produto_id uuid DEFAULT NULL::uuid
)
RETURNS TABLE(produto_id uuid, produto_nome text, deposito_id uuid, lote text, validade date, quantidade numeric, dias_para_vencer integer)
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT g.pid, g.pnome, g.did, s.lote, s.validade, s.quantidade,
           CASE WHEN s.validade IS NULL THEN NULL ELSE (s.validade - v_hoje)::int END
      FROM (
            SELECT DISTINCT m.produto_id AS pid, m.deposito_id AS did, p.nome AS pnome
              FROM movimentacoes_estoque m
              JOIN produtos p ON p.id = m.produto_id AND p.deleted_at IS NULL
             WHERE m.tenant_id = p_tenant_id
               AND m.deposito_id IS NOT NULL
               AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
               AND m.deleted_at IS NULL
               AND NULLIF(NULLIF(btrim(m.lote), ''), 'GERAL') IS NOT NULL
               AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
               AND (p_produto_id IS NULL OR m.produto_id = p_produto_id)
           ) g
     CROSS JOIN LATERAL public.fn_simula_lotes(p_tenant_id, g.pid, g.did) s
     WHERE s.papel = 'SALDO'
     ORDER BY g.pid, g.did, s.validade NULLS LAST, s.lote;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_lotes_estoque(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_lotes_estoque(uuid, uuid, uuid) TO authenticated, service_role;

-- ── 5. Gatilho: recusa validade vencida na entrada e consumo de lote vencido na saída ──────
-- SECURITY DEFINER: precisa enxergar todo o histórico do produto+depósito (a simulação não
-- pode depender do que o RLS mostra ao usuário) e executar fn_simula_lotes.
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

    IF NEW.tipo NOT IN ('SAIDA', 'CONSUMO') OR public.fn_saida_e_descarte(NEW.origem_destino) THEN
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

REVOKE ALL ON FUNCTION public.fn_movimentacao_bloqueia_vencido() FROM PUBLIC, anon, authenticated;

-- Depois de trg_00 (normaliza o tipo e serializa o produto+depósito) e trg_01 (regras do
-- depósito); antes de trg_check_negative_stock.
DROP TRIGGER IF EXISTS trg_02_movimentacao_bloqueia_vencido ON public.movimentacoes_estoque;
CREATE TRIGGER trg_02_movimentacao_bloqueia_vencido
    BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_movimentacao_bloqueia_vencido();

-- ── 6. Inventário: não conclui sem contagem ────────────────────────────────────────────────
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
           accuracy = CASE WHEN v_total_items > 0 THEN (v_total_acertos::NUMERIC / v_total_items::NUMERIC) * 100 ELSE 100 END,
           custo_divergencia = v_total_custo_perdas
     WHERE id = p_auditoria_id AND tenant_id = p_tenant_id;
END;
$function$;
