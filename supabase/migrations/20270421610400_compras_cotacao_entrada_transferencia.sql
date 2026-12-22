-- EST-03 (governança da cotação), EST-15 (entrada manual acima do limite exige aprovador) e
-- EST-26 (quem envia a transferência não a recebe, salvo se for a única pessoa habilitada).
-- Também registra as chaves novas de parâmetros (inclui a de 20270421610000).

ALTER TABLE public.mapas_cotacao ADD COLUMN IF NOT EXISTS justificativa text;

CREATE OR REPLACE FUNCTION public.fn_mapa_cotacao_governanca()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_set jsonb;
    v_min integer;
    v_exige boolean;
    v_venc jsonb;
    v_qtd numeric := coalesce(nullif(NEW.quantidade, 0), 1);
    v_custo numeric;
    v_menor numeric;
    v_validas integer;
    v_validade text;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE' AND OLD.status = 'closed' THEN
        IF NEW.status IS DISTINCT FROM 'closed' THEN
            IF NOT public.fn_pode_modulo('compras', 'approve') THEN
                RAISE EXCEPTION 'Acesso negado: reabrir um mapa contratado exige permissão de aprovação.' USING ERRCODE = '42501';
            END IF;
            IF EXISTS (SELECT 1 FROM pedidos_compra p
                        WHERE p.tenant_id = NEW.tenant_id AND p.status NOT IN ('cancelled', 'rejected')
                          AND (p.cotacao_id = OLD.id OR (OLD.grupo_id IS NOT NULL AND p.cotacao_id IN
                               (SELECT m.id FROM mapas_cotacao m WHERE m.tenant_id = NEW.tenant_id AND m.grupo_id = OLD.grupo_id)))) THEN
                RAISE EXCEPTION 'COTACAO_COM_PEDIDO: já existe pedido desta cotação; cancele o pedido antes de reabrir.';
            END IF;
        ELSIF NEW.dados_fornecedores IS DISTINCT FROM OLD.dados_fornecedores
           OR NEW.quantidade IS DISTINCT FROM OLD.quantidade OR NEW.produto_id IS DISTINCT FROM OLD.produto_id THEN
            RAISE EXCEPTION 'COTACAO_CONTRATADA: o mapa já foi contratado; reabra-o para alterar.';
        END IF;
        RETURN NEW;
    END IF;

    IF NEW.status IS DISTINCT FROM 'closed' THEN
        RETURN NEW;
    END IF;

    SELECT p INTO v_venc FROM jsonb_array_elements(coalesce(NEW.dados_fornecedores, '[]'::jsonb)) p
     WHERE p ->> 'isWinner' = 'true' OR p ->> 'vencedor' = 'true' LIMIT 1;
    IF v_venc IS NULL THEN
        RETURN NEW;
    END IF;
    v_validade := v_venc ->> 'validity';
    IF v_validade ~ '^\d{4}-\d{2}-\d{2}' AND left(v_validade, 10)::date < public.fn_hoje() THEN
        RAISE EXCEPTION 'PROPOSTA_VENCIDA: a proposta escolhida venceu em %.', to_char(left(v_validade, 10)::date, 'DD/MM/YYYY');
    END IF;

    SELECT coalesce(settings, '{}'::jsonb) INTO v_set FROM tenants WHERE id = NEW.tenant_id;
    v_min := coalesce(nullif(v_set ->> 'cotacao_min_propostas', '')::integer, 1);
    v_exige := coalesce((v_set ->> 'cotacao_exige_justificativa_nao_menor')::boolean, false);

    -- custo total = preço x quantidade + frete, só das propostas com preço
    SELECT count(*), min(c) INTO v_validas, v_menor FROM (
        SELECT coalesce(nullif(p ->> 'price', '')::numeric, nullif(p ->> 'preco', '')::numeric, 0) * v_qtd
               + greatest(coalesce(nullif(p ->> 'freight', '')::numeric, nullif(p ->> 'frete', '')::numeric, 0), 0) AS c
          FROM jsonb_array_elements(NEW.dados_fornecedores) p
         WHERE coalesce(nullif(p ->> 'price', '')::numeric, nullif(p ->> 'preco', '')::numeric, 0) > 0) x;
    v_custo := coalesce(nullif(v_venc ->> 'price', '')::numeric, nullif(v_venc ->> 'preco', '')::numeric, 0) * v_qtd
             + greatest(coalesce(nullif(v_venc ->> 'freight', '')::numeric, nullif(v_venc ->> 'frete', '')::numeric, 0), 0);

    IF (v_validas < v_min OR (v_exige AND v_custo > v_menor + 0.005))
       AND length(btrim(coalesce(NEW.justificativa, ''))) < 15 THEN
        RAISE EXCEPTION 'JUSTIFICATIVA_COTACAO: contratar % exige justificativa (mínimo de 15 caracteres).',
            CASE WHEN v_validas < v_min THEN 'com menos de ' || v_min || ' propostas' ELSE 'proposta que não é a de menor custo total' END;
    END IF;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_mapa_cotacao_governanca ON public.mapas_cotacao;
CREATE TRIGGER trg_mapa_cotacao_governanca BEFORE INSERT OR UPDATE ON public.mapas_cotacao
    FOR EACH ROW EXECUTE FUNCTION public.fn_mapa_cotacao_governanca();
REVOKE ALL ON FUNCTION public.fn_mapa_cotacao_governanca() FROM PUBLIC, anon;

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

    -- EST-15: entrada manual acima do limite da empresa (0 = desligado) só por quem aprova o estoque.
    IF v_tipo = 'ENTRADA' AND auth.uid() IS NOT NULL
       AND current_setting('tauze.entrada_manual', true) = '1'
       AND COALESCE(NEW.observacao, '') NOT LIKE 'transfer_id:%' THEN
        SELECT COALESCE(CASE WHEN (t.settings ->> 'estoque_entrada_aprovacao_acima_de') ~ '^[0-9]+([.][0-9]+)?$'
                             THEN (t.settings ->> 'estoque_entrada_aprovacao_acima_de')::NUMERIC END, 0)
          INTO v_limite_perda FROM tenants t WHERE t.id = NEW.tenant_id;
        IF COALESCE(v_limite_perda, 0) > 0
           AND NEW.quantidade * COALESCE(NEW.custo_unitario, 0) > v_limite_perda
           AND NOT public.fn_pode_modulo('logistica', 'approve') THEN
            RAISE EXCEPTION 'ENTRADA_ACIMA_DO_LIMITE: entradas manuais acima de R$ % precisam de um aprovador do estoque (ou lance a nota em Compras).', to_char(v_limite_perda, 'FM999G999G990D00');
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

CREATE OR REPLACE FUNCTION public.receber_transferencia_estoque(p_id uuid, p_itens jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_t transferencias_estoque%ROWTYPE;
    v_item jsonb; v_novos jsonb := '[]'::jsonb; v_rec numeric; v_enviada numeric; v_conf jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para receber transferências.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_t FROM transferencias_estoque WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Transferência não encontrada.'; END IF;
    IF v_t.status <> 'EM_TRANSITO' THEN
        RAISE EXCEPTION 'TRANSFERENCIA_JA_FECHADA: esta transferência já está %.', lower(replace(v_t.status, '_', ' '));
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_t.destino_fazenda_id);
    -- EST-26: quem enviou não recebe, salvo se ninguém mais na empresa puder receber neste destino.
    IF v_t.enviado_por = auth.uid() AND EXISTS (
        SELECT 1 FROM profiles p
          LEFT JOIN perfis_usuario u ON u.id = p.perfil_id AND u.tenant_id = p.tenant_id
         WHERE p.tenant_id = v_tenant AND p.id <> auth.uid()
           AND (upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR')
                OR ((COALESCE(cardinality(p.fazendas_permitidas), 0) = 0 OR v_t.destino_fazenda_id = ANY (p.fazendas_permitidas))
                    AND CASE jsonb_typeof(u.permissoes)
                          WHEN 'array' THEN u.permissoes ?| ARRAY['all', 'logistica', 'logistica_write']
                          WHEN 'object' THEN COALESCE((u.permissoes -> 'logistica') ? 'write', false)
                          ELSE false END))
    ) THEN
        RAISE EXCEPTION 'AUTORECEBIMENTO: quem enviou a transferência não pode confirmar o recebimento. Peça a outra pessoa.';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_array_elements(v_t.itens) LOOP
        v_enviada := (v_item ->> 'quantidade')::numeric;
        v_rec := v_enviada;
        IF p_itens IS NOT NULL AND jsonb_typeof(p_itens) = 'array' THEN
            SELECT c INTO v_conf FROM jsonb_array_elements(p_itens) c WHERE c ->> 'produto_id' = v_item ->> 'produto_id' LIMIT 1;
            IF v_conf IS NOT NULL THEN v_rec := (v_conf ->> 'quantidade_recebida')::numeric; END IF;
        END IF;
        IF v_rec IS NULL OR v_rec < 0 OR v_rec > v_enviada THEN
            RAISE EXCEPTION 'QUANTIDADE_RECEBIDA_INVALIDA: o recebido de "%" deve estar entre 0 e % (o que foi enviado).', v_item ->> 'nome', v_enviada;
        END IF;
        v_novos := v_novos || jsonb_build_array(v_item || jsonb_build_object('quantidade_recebida', v_rec, 'perda_transito', v_enviada - v_rec));
    END LOOP;

    PERFORM public.fn_transferencia_lanca_entradas(p_id, v_t.destino_deposito_id, v_t.destino_fazenda_id, v_novos, 'quantidade_recebida');
    UPDATE transferencias_estoque
       SET status = 'RECEBIDA', itens = v_novos, recebido_por = auth.uid(), recebido_em = now()
     WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'transferencia_id', p_id);
EXCEPTION WHEN OTHERS THEN
    RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

CREATE OR REPLACE FUNCTION public.atualizar_parametros_estoque(p_settings jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_novo jsonb := '{}'::jsonb;
    v_chave text;
    v_val jsonb;
    v_min numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar os parâmetros do estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_settings IS NULL OR jsonb_typeof(p_settings) <> 'object' THEN
        RAISE EXCEPTION 'Parâmetros inválidos.';
    END IF;
    FOR v_chave, v_val IN SELECT * FROM jsonb_each(p_settings) LOOP
        IF v_chave IN ('allow_negative_stock', 'permitir_consumo_vencido', 'transferencia_com_recebimento') THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('dias_alerta_vencimento', 'estoque_dias_retroativos') THEN
            v_min := 1;
            IF v_chave = 'estoque_dias_retroativos' THEN v_min := 0; END IF;
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < v_min
               OR (v_val #>> '{}')::numeric > 365
               OR (v_val #>> '{}')::numeric <> trunc((v_val #>> '{}')::numeric) THEN
                RAISE EXCEPTION 'O parâmetro "%" deve ser um número inteiro de % a 365.', v_chave, v_min;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('inventario_aprovacao_acima_de', 'perda_aprovacao_acima_de', 'compras_sem_cotacao_ate', 'estoque_entrada_aprovacao_acima_de') THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 THEN
                RAISE EXCEPTION 'O limite de aprovação "%" deve ser um valor em reais, zero ou maior.', v_chave;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave = 'cotacao_min_propostas' THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric NOT IN (1, 2, 3, 4, 5) THEN
                RAISE EXCEPTION 'O mínimo de propostas deve ser um número inteiro de 1 a 5.';
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave = 'cotacao_exige_justificativa_nao_menor' THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('compras_tolerancia_qtd_pct', 'compras_tolerancia_preco_pct') THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 OR (v_val #>> '{}')::numeric > 100 THEN
                RAISE EXCEPTION 'A tolerância "%" deve ser uma porcentagem de 0 a 100.', v_chave;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSE
            RAISE EXCEPTION 'Parâmetro desconhecido: %', v_chave;
        END IF;
    END LOOP;
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || v_novo WHERE id = v_tenant;
    RETURN v_novo;
END;
$function$;

-- EST-15: definição viva + marca de lançamento manual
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

    v_data := COALESCE(payload->>'data_movimentacao', NOW()::TEXT)::TIMESTAMP;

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
