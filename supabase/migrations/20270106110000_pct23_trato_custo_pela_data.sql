-- PCT-23 (D-10 no trato): custo do trato pelo custo médio do depósito NA DATA do trato. Depende da 20270106100000.
-- Parte da versão do PCT-13 (20270104110000), que pôs a quarentena no trato.
--  * fn_trato_custo_em: custo médio na data (R$ por unidade do estoque); sem histórico, o custo atual.
--  * apply_nutrition_feed: custo e fase pela data; grava o cabeçalho em tratos; avisa trato repetido.
--  * estornar_trato: devolve pelo estorno do estoque (volta ao lote de origem) e respeita a fazenda do usuário.
--  * alterar_data_trato: muda a data e leva junto a saída de estoque, o custo e a fase.
--  * get_tratos_resumo: traz número, horário, previsto e sobra; exige leitura de nutrição.
--  * remove a rotina que reescrevia custo histórico pelo custo atual.
-- Funções reescritas a partir da definição viva (15/12/2026).

CREATE OR REPLACE FUNCTION public.fn_trato_custo_em(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    v_custo numeric;
    v_tem   boolean;
BEGIN
    IF p_data < (timezone('America/Sao_Paulo', now()))::date THEN
        SELECT i.custo_medio, i.tem_historico INTO v_custo, v_tem
          FROM public.fn_custo_medio_em_info(p_tenant_id, p_produto_id, p_deposito_id, p_data) i;
        IF v_tem AND v_custo > 0 THEN
            RETURN v_custo;
        END IF;
    END IF;
    RETURN COALESCE(
        (SELECT NULLIF(s.custo_medio, 0) FROM saldos_estoque s
          WHERE s.produto_id = p_produto_id AND s.deposito_id = p_deposito_id LIMIT 1),
        (SELECT COALESCE(NULLIF(p.custo_medio, 0), NULLIF(p.custo_ultima_compra, 0), NULLIF(p.preco_custo, 0))
           FROM produtos p WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id),
        0);
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_trato_custo_em(uuid, uuid, uuid, date) FROM PUBLIC, anon, authenticated;

-- Tratos já lançados ganham o cabeçalho (sem número, previsto nem sobra: não foram informados).
INSERT INTO public.tratos (id, tenant_id, fazenda_id, lote_id, animal_id, dieta_id, deposito_id, data,
                           fornecido_kg, cabecas, valor_total, created_by, created_at)
SELECT n.trato_id, (array_agg(n.tenant_id))[1], (array_agg(n.fazenda_id))[1], (array_agg(n.lote_id))[1],
       CASE WHEN (array_agg(n.lote_id))[1] IS NULL THEN (array_agg(n.animal_id))[1] END,
       (array_agg(n.dieta_id))[1], (array_agg(n.deposito_id))[1], min(n.data_consumo),
       COALESCE(sum(n.quantidade_kg), 0), count(*), COALESCE(sum(n.valor_total_consumido), 0), NULL, min(n.created_at)
  FROM public.nutricao_animais n
 WHERE n.trato_id IS NOT NULL AND n.data_consumo IS NOT NULL
 GROUP BY n.trato_id
ON CONFLICT (id) DO NOTHING;

CREATE INDEX IF NOT EXISTS idx_nutricao_animais_trato ON public.nutricao_animais (trato_id);
ALTER TABLE public.nutricao_animais DROP CONSTRAINT IF EXISTS nutricao_animais_trato_id_fkey;
ALTER TABLE public.nutricao_animais ADD CONSTRAINT nutricao_animais_trato_id_fkey
    FOREIGN KEY (trato_id) REFERENCES public.tratos(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.apply_nutrition_feed(p_payload json, p_tenant_id uuid, p_fazenda_id uuid, p_idempotency_key text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   UUID;
    item            JSON;
    insumo          JSON;
    v_dieta         RECORD;
    v_prod          RECORD;
    v_lote_nome     TEXT;
    v_animal_id     UUID;
    v_lote_id       UUID;
    v_lote_efetivo  UUID;
    v_deposito_id   UUID;
    v_data          DATE;
    v_animal_ids    UUID[];
    v_aid           UUID;
    v_num_animais   INT;
    v_fase          TEXT;
    v_produto_id    UUID;
    v_qty_kg        NUMERIC;
    v_fator         NUMERIC;
    v_qty_un        NUMERIC;
    v_custo_un      NUMERIC;
    v_valor         NUMERIC;
    v_total_kg      NUMERIC;
    v_total_valor   NUMERIC;
    v_saldo_dep     NUMERIC;
    v_permite_neg   BOOLEAN;
    v_hoje          DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_trato_id      UUID;
    v_trato_ids     UUID[] := ARRAY[]::UUID[];
    v_ins           INT;
    v_prev          JSONB;
    v_numero        INT;
    v_no_dia        INT;
    v_previsto      NUMERIC;
    v_horario       TIME;
    v_avisos        JSONB := '[]'::JSONB;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar tratos de nutrição.';
    END IF;
    v_auth_tenant := p_tenant_id;

    SELECT COALESCE((t.settings->>'allow_negative_stock')::BOOLEAN, FALSE)
      INTO v_permite_neg FROM tenants t WHERE t.id = v_auth_tenant;
    v_permite_neg := COALESCE(v_permite_neg, FALSE);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Acesso Negado: fazenda não pertence ao tenant da sessão.';
    END IF;

    IF p_payload IS NULL OR json_typeof(p_payload) <> 'array' OR json_array_length(p_payload) = 0 THEN
        RAISE EXCEPTION 'Nenhum trato informado.';
    END IF;
    IF json_array_length(p_payload) > 500 THEN
        RAISE EXCEPTION 'Trato com itens demais (máximo 500 por lançamento).';
    END IF;

    -- Idempotência: a mesma chave não aplica o trato duas vezes (clique duplo,
    -- reenvio após queda de rede). A chave é gravada na MESMA transação do trato:
    -- se o trato falhar, a chave some junto e o reenvio é permitido. Um 2º envio
    -- simultâneo espera o 1º terminar e então devolve o resultado dele.
    IF p_idempotency_key IS NOT NULL THEN
        IF length(p_idempotency_key) > 200 THEN
            RAISE EXCEPTION 'Chave de idempotência inválida.';
        END IF;
        INSERT INTO nutricao_idempotencia (tenant_id, chave)
        VALUES (v_auth_tenant, p_idempotency_key)
        ON CONFLICT (tenant_id, chave) DO NOTHING;
        GET DIAGNOSTICS v_ins = ROW_COUNT;
        IF v_ins = 0 THEN
            SELECT i.resultado INTO v_prev
              FROM nutricao_idempotencia i
             WHERE i.tenant_id = v_auth_tenant AND i.chave = p_idempotency_key;
            RETURN COALESCE(v_prev, '{}'::JSONB) || jsonb_build_object('duplicado', TRUE);
        END IF;
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_animal_id   := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id     := NULLIF(item->>'lote_id', '')::UUID;
        v_deposito_id := NULLIF(item->>'deposito_id', '')::UUID;
        v_data        := (item->>'data_trato')::DATE;
        v_trato_id    := gen_random_uuid();
        v_trato_ids   := v_trato_ids || v_trato_id;

        IF v_animal_id IS NULL AND v_lote_id IS NULL THEN
            RAISE EXCEPTION 'Informe o lote ou o animal que recebeu o trato.';
        END IF;
        -- Número do trato, horário e previsto são opcionais (tratos guardados no aparelho antes desta versão não têm).
        v_numero   := NULLIF(item->>'numero_trato', '')::INT;
        v_no_dia   := NULLIF(item->>'tratos_no_dia', '')::INT;
        v_horario  := NULLIF(item->>'horario', '')::TIME;
        v_previsto := NULLIF(item->>'previsto_kg', '')::NUMERIC;
        IF v_previsto <= 0 THEN
            v_previsto := NULL;
        END IF;
        IF v_numero NOT BETWEEN 1 AND 6 OR v_no_dia NOT BETWEEN 1 AND 6 THEN
            RAISE EXCEPTION 'O número do trato deve ficar entre 1 e 6.';
        END IF;

        IF v_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito de origem do trato.';
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do trato.';
        END IF;
        IF v_data > v_hoje THEN
            RAISE EXCEPTION 'A data do trato (%) está no futuro. Lance o trato na data em que ele foi fornecido.',
                to_char(v_data, 'DD/MM/YYYY');
        END IF;
        IF NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_deposito_id AND tenant_id = v_auth_tenant) THEN
            RAISE EXCEPTION 'Acesso Negado: depósito não pertence ao tenant da sessão.';
        END IF;

        -- Dieta: existe, é do tenant, não foi excluída, está liberada e vigente.
        SELECT d.id, d.nome, d.tipo, d.status, d.data_vigencia, d.vigencia_bloqueante, d.ingredientes
          INTO v_dieta
          FROM dietas d
         WHERE d.id = (item->>'dieta_id')::UUID
           AND d.tenant_id = v_auth_tenant
           AND d.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Dieta não encontrada ou excluída.';
        END IF;
        IF v_dieta.status IS DISTINCT FROM 'active' THEN
            RAISE EXCEPTION 'A dieta "%" não está liberada para uso.', v_dieta.nome;
        END IF;
        IF COALESCE(v_dieta.vigencia_bloqueante, FALSE)
           AND v_dieta.data_vigencia IS NOT NULL
           AND v_data < v_dieta.data_vigencia THEN
            RAISE EXCEPTION 'A dieta "%" só pode ser usada a partir de % (vigência bloqueante).',
                v_dieta.nome, to_char(v_dieta.data_vigencia, 'DD/MM/YYYY');
        END IF;
        IF v_dieta.ingredientes IS NULL OR jsonb_typeof(v_dieta.ingredientes) <> 'array' THEN
            RAISE EXCEPTION 'A dieta "%" não tem ingredientes cadastrados.', v_dieta.nome;
        END IF;

        IF COALESCE(json_array_length(CASE WHEN json_typeof(item->'insumos') = 'array' THEN item->'insumos' END), 0) = 0 THEN
            RAISE EXCEPTION 'A dieta "%" não possui ingredientes vinculados a produtos: nada a baixar do estoque.', v_dieta.nome;
        END IF;

        -- Destinatários do trato (animal único ou todos os ativos do lote).
        IF v_animal_id IS NOT NULL THEN
            SELECT a.lote_id INTO v_lote_efetivo
              FROM animais a
             WHERE a.id = v_animal_id
               AND a.tenant_id = v_auth_tenant
               AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA') /*pct13-quarentena*/
               AND NOT EXISTS (SELECT 1 FROM lotes_compra c
                                WHERE c.id = a.lote_compra_id AND UPPER(c.status) IN ('PENDENTE', 'EM_TRANSITO'))
               AND a.deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'O animal informado não está ativo ou não pertence ao tenant da sessão.';
            END IF;
            v_animal_ids  := ARRAY[v_animal_id];
            v_lote_efetivo := COALESCE(v_lote_efetivo, v_lote_id);   -- só p/ detectar a fase
        ELSE
            v_animal_ids   := public.fn_trato_animais_do_lote(v_auth_tenant, v_lote_id);
            v_lote_efetivo := v_lote_id;
        END IF;

        v_num_animais := COALESCE(array_length(v_animal_ids, 1), 0);
        IF v_num_animais = 0 THEN
            SELECT l.nome INTO v_lote_nome FROM lotes l WHERE l.id = v_lote_id AND l.tenant_id = v_auth_tenant;
            RAISE EXCEPTION 'O lote "%" não tem animais ativos nem em quarentena na fazenda: trato não lançado e estoque não alterado.',
                COALESCE(v_lote_nome, v_lote_id::TEXT);
        END IF;

        -- D-10 / PCT-14: fase do custo na DATA do trato, não a situação de hoje.
        v_fase := public.fn_fase_custo_em(v_auth_tenant, v_lote_efetivo, v_data);

        -- Mesmo trato do mesmo lote no mesmo dia: avisa, não bloqueia (sal mineral junto com ração não conta).
        IF v_lote_id IS NOT NULL AND v_numero IS NOT NULL AND EXISTS (
            SELECT 1 FROM tratos t LEFT JOIN dietas d ON d.id = t.dieta_id
             WHERE t.tenant_id = v_auth_tenant AND t.lote_id = v_lote_id AND t.data = v_data AND t.numero_trato = v_numero
               AND (COALESCE(d.tipo, '') = 'Sal Mineral') = (COALESCE(v_dieta.tipo, '') = 'Sal Mineral')
        ) THEN
            v_avisos := v_avisos || jsonb_build_object('lote_id', v_lote_id, 'data', v_data, 'numero_trato', v_numero);
        END IF;

        v_total_kg    := 0;
        v_total_valor := 0;

        FOR insumo IN SELECT * FROM json_array_elements(item->'insumos')
        LOOP
            v_produto_id := NULLIF(insumo->>'produto_id', '')::UUID;
            IF v_produto_id IS NULL THEN
                RAISE EXCEPTION 'A dieta "%" tem ingrediente sem produto vinculado. Edite a dieta e selecione o insumo no estoque.', v_dieta.nome;
            END IF;

            v_qty_kg := (insumo->>'quantidade')::NUMERIC;
            IF v_qty_kg IS NULL OR v_qty_kg <= 0 THEN
                RAISE EXCEPTION 'Quantidade inválida para um insumo da dieta "%".', v_dieta.nome;
            END IF;

            SELECT p.id, p.nome, p.unidade_medida, p.peso_unitario_kg
              INTO v_prod
              FROM produtos p
             WHERE p.id = v_produto_id
               AND p.tenant_id = v_auth_tenant
               AND p.deleted_at IS NULL;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Acesso Negado: produto não pertence ao tenant da sessão.';
            END IF;

            -- O insumo precisa ser ingrediente da dieta (cliente não escolhe produto livre).
            IF NOT EXISTS (
                SELECT 1 FROM jsonb_array_elements(v_dieta.ingredientes) e
                 WHERE e->>'produto_id' = v_produto_id::TEXT
            ) THEN
                RAISE EXCEPTION 'O produto "%" não faz parte da dieta "%".', v_prod.nome, v_dieta.nome;
            END IF;

            v_fator := public.fn_fator_kg_produto(v_prod.unidade_medida, v_prod.peso_unitario_kg);
            IF v_fator IS NULL THEN
                RAISE EXCEPTION 'O produto "%" usa a unidade "%", sem conversão para kg. Cadastre o insumo em kg ou informe o peso por unidade (kg) no cadastro do insumo para lançar trato.',
                    v_prod.nome, v_prod.unidade_medida;
            END IF;

            v_qty_un := v_qty_kg / v_fator;            -- quantidade na unidade do estoque

            SELECT s.quantidade INTO v_saldo_dep
              FROM saldos_estoque s
             WHERE s.produto_id = v_produto_id AND s.deposito_id = v_deposito_id;
            -- D-10: custo médio do depósito NA DATA do trato (R$ por unidade do estoque); vale para o custo do
            -- animal e para a saída do estoque.
            v_custo_un := public.fn_trato_custo_em(v_auth_tenant, v_produto_id, v_deposito_id, v_data);
            v_valor    := v_qty_un * v_custo_un;

            IF NOT v_permite_neg AND v_qty_un > COALESCE(v_saldo_dep, 0) THEN
                RAISE EXCEPTION 'Estoque insuficiente de "%" no depósito selecionado: saldo % kg, necessário % kg.',
                    v_prod.nome,
                    round(COALESCE(v_saldo_dep, 0) * v_fator, 2),
                    round(v_qty_kg, 2);
            END IF;

            PERFORM set_config('tauze.manter_custo', '1', true);
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_qty_un, v_custo_un, v_data,
                'Trato Animal [Dieta: ' || v_dieta.nome || ']', 'Sistema Automático',
                'trato_id:' || v_trato_id::TEXT
            );
            PERFORM set_config('tauze.manter_custo', '', true);

            FOREACH v_aid IN ARRAY v_animal_ids
            LOOP
                INSERT INTO custos_animal (
                    tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                    quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado,
                    data_consumo, fase, trato_id
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_produto_id, v_lote_id,
                    v_qty_kg / v_num_animais,                 -- kg por animal
                    v_custo_un / v_fator,                     -- R$/kg aplicado
                    v_valor / v_num_animais,
                    v_data, v_fase, v_trato_id
                );
            END LOOP;

            v_total_kg    := v_total_kg + v_qty_kg;
            v_total_valor := v_total_valor + v_valor;
        END LOOP;

        INSERT INTO tratos (
            id, tenant_id, fazenda_id, lote_id, animal_id, dieta_id, deposito_id, data, numero_trato, tratos_no_dia,
            horario, previsto_kg, fornecido_kg, cabecas, valor_total, observacao
        ) VALUES (
            v_trato_id, v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_dieta.id, v_deposito_id, v_data, v_numero, v_no_dia,
            v_horario, v_previsto, v_total_kg, v_num_animais, v_total_valor, NULLIF(btrim(item->>'observacoes'), '')
        );

        -- Registro do trato por animal: alimenta histórico, dossiê, KPIs e a
        -- verificação "dieta em uso" antes de excluir.
        FOREACH v_aid IN ARRAY v_animal_ids
        LOOP
            INSERT INTO nutricao_animais (
                tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
                quantidade_kg, valor_unitario_kg, valor_total_consumido,
                data_consumo, fase, trato_id
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_aid, v_dieta.id, v_lote_id, v_deposito_id,
                v_total_kg / v_num_animais,
                CASE WHEN v_total_kg > 0 THEN v_total_valor / v_total_kg ELSE 0 END,
                v_total_valor / v_num_animais,
                v_data, v_fase, v_trato_id
            );
        END LOOP;
    END LOOP;

    v_prev := jsonb_build_object('duplicado', FALSE, 'tratos', to_jsonb(v_trato_ids),
                                 'aviso_duplicado', v_avisos);
    IF p_idempotency_key IS NOT NULL THEN
        UPDATE nutricao_idempotencia
           SET resultado = v_prev
         WHERE tenant_id = v_auth_tenant AND chave = p_idempotency_key;
    END IF;
    RETURN v_prev;
END;
$function$;

CREATE OR REPLACE FUNCTION public.estornar_trato(p_tenant_id uuid, p_trato_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_fazenda     UUID;
    v_dieta_nome  TEXT;
    v_snap        JSONB;
    v_n_nutri     INT;
    v_n_mov       INT := 0;
    v_res         JSONB;
    m             RECORD;
BEGIN
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    -- A matriz de perfis só era conferida na tela; aqui o servidor também exige
    -- a permissão de exclusão do módulo (quem chama a RPC direto não a burla).
    IF NOT public.fn_pode_modulo('bovinocultura_nutricao', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar tratos.';
    END IF;
    IF p_trato_id IS NULL THEN
        RAISE EXCEPTION 'Informe o trato a estornar.';
    END IF;
    IF p_motivo IS NULL OR length(btrim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).';
    END IF;

    -- Trava as linhas do trato: dois estornos simultâneos não devolvem o estoque duas vezes.
    PERFORM 1 FROM nutricao_animais
     WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trato não encontrado ou já estornado.';
    END IF;

    SELECT n.fazenda_id, d.nome INTO v_fazenda, v_dieta_nome
      FROM nutricao_animais n LEFT JOIN dietas d ON d.id = n.dieta_id
     WHERE n.tenant_id = v_auth_tenant AND n.trato_id = p_trato_id
     LIMIT 1;
    PERFORM auth_helpers.exige_fazenda(v_fazenda);

    SELECT jsonb_build_object(
               'trato',            (SELECT to_jsonb(t) FROM tratos t WHERE t.tenant_id = v_auth_tenant AND t.id = p_trato_id),
               'nutricao_animais', COALESCE((SELECT jsonb_agg(to_jsonb(n)) FROM nutricao_animais n
                                              WHERE n.tenant_id = v_auth_tenant AND n.trato_id = p_trato_id), '[]'::jsonb),
               'custos_animal',    COALESCE((SELECT jsonb_agg(to_jsonb(c)) FROM custos_animal c
                                              WHERE c.tenant_id = v_auth_tenant AND c.trato_id = p_trato_id), '[]'::jsonb),
               'movimentacoes',    COALESCE((SELECT jsonb_agg(to_jsonb(x)) FROM movimentacoes_estoque x
                                              WHERE x.tenant_id = v_auth_tenant AND x.tipo = 'SAIDA'
                                                AND x.observacao = 'trato_id:' || p_trato_id::TEXT), '[]'::jsonb)
           ) INTO v_snap;

    -- Devolve o que saiu pela função de estorno do estoque: mesma quantidade, depósito e custo, e cada insumo volta
    -- ao lote (e validade) de onde saiu. Saída já estornada (troca de data do trato) não volta de novo.
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    FOR m IN
        SELECT x.id
          FROM movimentacoes_estoque x
         WHERE x.tenant_id = v_auth_tenant
           AND x.tipo = 'SAIDA'
           AND x.observacao = 'trato_id:' || p_trato_id::TEXT
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = v_auth_tenant AND e.observacao = 'estorno_de:' || x.id::TEXT)
    LOOP
        v_res := public.estornar_movimentacao(m.id, v_auth_tenant);
        IF COALESCE((v_res->>'success')::BOOLEAN, FALSE) IS NOT TRUE THEN
            RAISE EXCEPTION 'O insumo não pôde voltar ao estoque: % O trato não foi estornado.',
                COALESCE(v_res->>'error', 'estorno recusado.');
        END IF;
        v_n_mov := v_n_mov + 1;
    END LOOP;
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);

    INSERT INTO nutricao_estornos (tenant_id, fazenda_id, trato_id, motivo, snapshot)
    VALUES (v_auth_tenant, v_fazenda, p_trato_id, btrim(p_motivo), v_snap);

    DELETE FROM custos_animal WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id;
    DELETE FROM nutricao_animais WHERE tenant_id = v_auth_tenant AND trato_id = p_trato_id;
    GET DIAGNOSTICS v_n_nutri = ROW_COUNT;
    DELETE FROM tratos WHERE tenant_id = v_auth_tenant AND id = p_trato_id;

    RETURN jsonb_build_object('estornado', TRUE, 'registros', v_n_nutri, 'movimentacoes_devolvidas', v_n_mov);
END;
$function$;

-- Muda a data de um trato. O razão de estoque é imutável: a saída antiga é estornada na data ANTIGA e lançada de novo
-- na data NOVA, pelo custo médio da data nova (mesma regra do manejo sanitário).
CREATE OR REPLACE FUNCTION public.alterar_data_trato(p_tenant_id uuid, p_trato_id uuid, p_nova_data date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    t       public.tratos%ROWTYPE;
    v_dieta RECORD;
    m       RECORD;
    v_parte RECORD;
    v_soma  NUMERIC;
    v_custo NUMERIC;
    v_kg_un NUMERIC;
    v_fase  TEXT;
    v_total NUMERIC := 0;
    v_n     INT := 0;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para alterar tratos.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO t FROM tratos WHERE id = p_trato_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Trato não encontrado ou já estornado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(t.fazenda_id);
    IF p_nova_data IS NULL THEN
        RAISE EXCEPTION 'Informe a nova data do trato.';
    END IF;
    IF p_nova_data > (timezone('America/Sao_Paulo', now()))::date THEN
        RAISE EXCEPTION 'A data do trato (%) está no futuro.', to_char(p_nova_data, 'DD/MM/YYYY');
    END IF;
    IF p_nova_data = t.data THEN
        RETURN jsonb_build_object('alterado', FALSE, 'valor_total', t.valor_total);
    END IF;
    SELECT d.nome, d.data_vigencia, d.vigencia_bloqueante INTO v_dieta FROM dietas d WHERE d.id = t.dieta_id;
    IF COALESCE(v_dieta.vigencia_bloqueante, FALSE) AND p_nova_data < v_dieta.data_vigencia THEN
        RAISE EXCEPTION 'A dieta "%" só pode ser usada a partir de % (vigência bloqueante).',
            v_dieta.nome, to_char(v_dieta.data_vigencia, 'DD/MM/YYYY');
    END IF;

    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    PERFORM set_config('tauze.manter_custo', '1', true);
    FOR m IN
        SELECT x.* FROM movimentacoes_estoque x
         WHERE x.tenant_id = p_tenant_id AND x.tipo = 'SAIDA' AND x.observacao = 'trato_id:' || t.id::text
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || x.id::text)
         ORDER BY x.created_at
    LOOP
        -- custo na nova data ANTES de lançar, para o estorno não entrar na média
        v_custo := public.fn_trato_custo_em(p_tenant_id, m.produto_id, m.deposito_id, p_nova_data);

        v_soma := 0;
        FOR v_parte IN SELECT * FROM public.fn_consumo_por_lote(p_tenant_id, m.id) LOOP
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                data_movimentacao, origem_destino, responsavel, lote, data_validade, observacao
            ) VALUES (
                m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA', v_parte.quantidade, m.custo_unitario,
                m.data_movimentacao, 'Estorno de movimentação ' || left(m.id::text, 8), 'Sistema Automático',
                v_parte.lote, v_parte.validade, 'estorno_de:' || m.id::text
            );
            v_soma := v_soma + v_parte.quantidade;
        END LOOP;
        IF v_soma < m.quantidade THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
                data_movimentacao, origem_destino, responsavel, observacao
            ) VALUES (
                m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA', m.quantidade - v_soma, m.custo_unitario,
                m.data_movimentacao, 'Estorno de movimentação ' || left(m.id::text, 8), 'Sistema Automático',
                'estorno_de:' || m.id::text
            );
        END IF;

        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario,
            data_movimentacao, origem_destino, responsavel, observacao
        ) VALUES (
            m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'SAIDA', m.quantidade, v_custo,
            p_nova_data, m.origem_destino, m.responsavel, m.observacao
        );

        -- kg por unidade do estoque como foi no lançamento (não depende do cadastro de hoje)
        SELECT sum(c.quantidade_consumida) / NULLIF(m.quantidade, 0) INTO v_kg_un
          FROM custos_animal c WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id AND c.produto_id = m.produto_id;
        UPDATE custos_animal c
           SET valor_unitario_aplicado = v_custo / v_kg_un,
               valor_total_aplicado    = c.quantidade_consumida * v_custo / v_kg_un
         WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id AND c.produto_id = m.produto_id AND v_kg_un > 0;
        v_n := v_n + 1;
    END LOOP;
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);
    PERFORM set_config('tauze.manter_custo', '', true);

    -- mesma regra do lançamento: lote do trato ou, no trato individual, o lote do animal
    v_fase := public.fn_fase_custo_em(p_tenant_id,
                  COALESCE(t.lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = t.animal_id AND a.tenant_id = p_tenant_id)),
                  p_nova_data);
    UPDATE custos_animal SET data_consumo = p_nova_data, fase = v_fase
     WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    SELECT COALESCE(sum(valor_total_aplicado), 0) INTO v_total
      FROM custos_animal WHERE tenant_id = p_tenant_id AND trato_id = t.id;
    UPDATE nutricao_animais n
       SET data_consumo = p_nova_data, fase = v_fase,
           valor_total_consumido = COALESCE(s.valor, 0),
           valor_unitario_kg = COALESCE(s.valor / NULLIF(n.quantidade_kg, 0), 0)
      FROM (SELECT c.animal_id, sum(c.valor_total_aplicado) AS valor FROM custos_animal c
             WHERE c.tenant_id = p_tenant_id AND c.trato_id = t.id GROUP BY c.animal_id) s
     WHERE n.tenant_id = p_tenant_id AND n.trato_id = t.id AND n.animal_id = s.animal_id;
    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;

    RETURN jsonb_build_object('alterado', TRUE, 'valor_anterior', t.valor_total, 'valor_total', v_total, 'saidas_movidas', v_n);
END;
$function$;
REVOKE ALL ON FUNCTION public.alterar_data_trato(uuid, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.alterar_data_trato(uuid, uuid, date) TO authenticated, service_role;

-- Colunas novas no retorno: precisa recriar.
DROP FUNCTION IF EXISTS public.get_tratos_resumo(uuid, uuid, uuid, integer, text);
CREATE OR REPLACE FUNCTION public.get_tratos_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dieta_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 200, p_busca text DEFAULT NULL::text)
 RETURNS TABLE(trato_id uuid, created_at timestamp with time zone, data_consumo date, dieta_id uuid, dieta_nome text, lote_id uuid, lote_nome text, animal_id uuid, brinco text, raca text, deposito_id uuid, deposito_nome text, animais bigint, quantidade_kg numeric, valor_total numeric, numero_trato smallint, tratos_no_dia smallint, horario time, previsto_kg numeric, sobra_kg numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_busca TEXT;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a nutrição.' USING ERRCODE = '42501';
    END IF;
    v_busca := NULLIF(btrim(COALESCE(p_busca, '')), '');

    RETURN QUERY
    SELECT
        n.trato_id,
        n.created_at,
        n.data_consumo,
        n.dieta_id,
        d.nome,
        n.lote_id,
        l.nome,
        CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
        CASE WHEN n.lote_id IS NULL THEN a.brinco END,
        CASE WHEN n.lote_id IS NULL THEN a.raca END,
        n.deposito_id,
        dp.nome,
        COUNT(*)::BIGINT,
        COALESCE(SUM(n.quantidade_kg), 0),
        COALESCE(SUM(n.valor_total_consumido), 0),
        t.numero_trato,
        t.tratos_no_dia,
        t.horario,
        t.previsto_kg,
        t.sobra_kg
    FROM nutricao_animais n
    LEFT JOIN tratos t     ON t.id = n.trato_id
    LEFT JOIN dietas d     ON d.id = n.dieta_id
    LEFT JOIN lotes l      ON l.id = n.lote_id
    LEFT JOIN animais a    ON a.id = n.animal_id
    LEFT JOIN depositos dp ON dp.id = n.deposito_id
    WHERE n.tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR n.fazenda_id = p_fazenda_id)
      AND (p_dieta_id IS NULL OR n.dieta_id = p_dieta_id)
      AND (v_busca IS NULL
           OR d.nome   ILIKE '%' || v_busca || '%'
           OR l.nome   ILIKE '%' || v_busca || '%'
           OR a.brinco ILIKE '%' || v_busca || '%')
    GROUP BY n.trato_id, n.created_at, n.data_consumo, n.dieta_id, d.nome, n.lote_id, l.nome,
             CASE WHEN n.lote_id IS NULL THEN n.animal_id END,
             CASE WHEN n.lote_id IS NULL THEN a.brinco END,
             CASE WHEN n.lote_id IS NULL THEN a.raca END,
             n.deposito_id, dp.nome, t.id
    ORDER BY n.data_consumo DESC, n.created_at DESC
    LIMIT LEAST(GREATEST(COALESCE(p_limit, 200), 1), 1000);
END;
$function$;
REVOKE ALL ON FUNCTION public.get_tratos_resumo(uuid, uuid, uuid, integer, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_tratos_resumo(uuid, uuid, uuid, integer, text) TO authenticated, service_role;

-- Reescrevia custos_animal e sanidade_animais pelo custo atual (contra a D-10). Sem gatilho ligado e sem quem chame.
DROP FUNCTION IF EXISTS public.trigger_recalcular_custeio_animal();
DROP FUNCTION IF EXISTS public.recalcular_custos_animal(uuid, date, numeric);
NOTIFY pgrst, 'reload schema';
