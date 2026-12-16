-- PCT-40 / INT-29: LINHA DE BASE das funcoes (parte 1 de 2).
-- Recria, POR INTEIRO, o corpo VIVO (capturado do banco em 2026-12-16) de 28 funcoes cujo
-- corpo divergia de supabase/migrations (ou que so existiam no banco). Nao muda comportamento: o corpo e o que ja roda.
-- Reaplicar sobre o banco vivo e inocuo (md5 de pg_get_functiondef e ACLs identicos - ver relatorio INT-29).
-- GUARDA: aborta se alguma destas funcoes mudou depois da captura (nem a definicao capturada, nem a ja-recriada).
do $guarda$
declare
  v record;
  v_oid oid;
  v_md5 text;
begin
  for v in select * from (values
    ('alterar_data_trato', 'uuid, uuid, date', '34846b20910f3f025320dd6eb0d6841f'),
    ('apply_nutrition_feed', 'json, uuid, uuid, text', '5e11bed0d727e5c459d739a7591baf58'),
    ('assign_animals', 'uuid[], uuid, date, text, uuid, uuid, boolean', 'd07a1b56e84adb883eee9cfa8b2fc82e'),
    ('calculate_ebitda', 'uuid, uuid', '1b9aa03a9c4708bbbd569e83e4a66b54'),
    ('clone_tenant_template_data', '', '63e552dcd5dac757f340edb2b91db059'),
    ('create_initial_tenant_and_farm', 'uuid, text, text, text, text, text, numeric', '9d880b0554573c400b9601c39b0fc313'),
    ('custo_animal_itens', 'uuid, uuid', '6a3f713346cce36e7acbae6a5d0a2f8c'),
    ('custo_lotes_lancamentos', 'uuid, uuid[], date', '8d8448c1c68f757289c2cd30b708ec64'),
    ('delete_demo_tenant', 'uuid', '4e749230b895285e68c38de06e8da175'),
    ('estacao_monta_fatos', 'uuid', '159024914351beee445bcbe01bc853a8'),
    ('financeiro_aging', 'text, uuid', '3f0af2bb6da70ceb88e3d4ee17f1b84e'),
    ('financeiro_livro_caixa', 'date, date, uuid', 'f22144cfeeb8fc7345e5c3fca0fb42e6'),
    ('financeiro_resumo_titulos', 'text, uuid', '00b66b9d228f5602af084e4583cabafc'),
    ('fn_reposicao_item', 'uuid, uuid, uuid', '51731321a2677c706b27ab4d24534214'),
    ('fn_saldo_do_lote', 'uuid, uuid, uuid, text', '7723920d1bfc6b0dc7cbb58885fbec0d'),
    ('fn_valida_data_pesagem', '', 'fe84a793ae0559a2297894073fc74687'),
    ('get_animais_em_carencia', 'uuid, uuid', '617c3e0aa15ec5d82070a219c4b46092'),
    ('get_animal_stats', 'uuid, uuid', '25b0033706075fbed56f697bef6aee24'),
    ('get_auth_tenant', '', '60788583c8c8f9449e1dd171c6bf24eb'),
    ('get_average_weight_latest', 'uuid, uuid, integer', '23f686cb46517f8243d95a84b4cbfce0'),
    ('get_company_global_metrics', 'uuid', '835122c7139c71a6849b3d60d1eeb420'),
    ('get_dashboard_gmd', 'uuid, uuid, integer', 'c73b61dd5282979ce838160cfeb26024'),
    ('get_dashboard_silo', 'uuid, uuid', 'a05b8d808e07ea789c97f8613ad9e9be'),
    ('get_finance_summary', 'text, uuid, uuid', '94f9f849c7c0d09b06ad648abaafdec6'),
    ('get_finance_summary', 'uuid, uuid', 'a60cbf49d865935cfefa4d066ca19b75'),
    ('get_fleet_fuel_kpis', 'uuid, uuid', 'f93dea0817b3d13871e0943e2088c3db'),
    ('get_herd_total_weight', 'uuid, uuid', '3c16ddbe4c25ae5c4a1ad1bba56887bd'),
    ('get_herd_weekly_performance', 'uuid, uuid, integer', '3cfb2904d8104d74ea990eb346618812')
  ) as t(nome, tipos, md5_esperado)
  loop
    v_oid := to_regprocedure('public.' || v.nome || '(' || v.tipos || ')');
    if v_oid is null then
      raise exception 'baseline PCT-40: funcao public.%(%) nao existe mais', v.nome, v.tipos;
    end if;
    v_md5 := md5(pg_get_functiondef(v_oid));
    if v_md5 <> v.md5_esperado then
      raise exception 'baseline PCT-40: public.%(%) mudou desde a captura (md5 % <> %); regenere com scripts/gerar-linha-de-base-funcoes.cjs', v.nome, v.tipos, v_md5, v.md5_esperado;
    end if;
  end loop;
end
$guarda$;

-- alterar_data_trato(p_tenant_id uuid, p_trato_id uuid, p_nova_data date)  [logica]  md5 vivo 34846b20910f3f025320dd6eb0d6841f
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
    PERFORM public.fn_trato_reratear(p_tenant_id, t.id, p_nova_data, v_fase); /*pct33-rerateio*/
    UPDATE tratos SET data = p_nova_data, valor_total = v_total WHERE id = t.id;

    RETURN jsonb_build_object('alterado', TRUE, 'valor_anterior', t.valor_total, 'valor_total', v_total, 'saidas_movidas', v_n);
END;
$function$;
revoke all on function public.alterar_data_trato(p_tenant_id uuid, p_trato_id uuid, p_nova_data date) from public, anon, authenticated, service_role;
grant execute on function public.alterar_data_trato(p_tenant_id uuid, p_trato_id uuid, p_nova_data date) to authenticated, service_role;

-- apply_nutrition_feed(p_payload json, p_tenant_id uuid, p_fazenda_id uuid, p_idempotency_key text)  [logica]  md5 vivo 5e11bed0d727e5c459d739a7591baf58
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
            v_animal_ids   := public.fn_trato_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data); /*pct33-data*/
            v_lote_efetivo := v_lote_id;
        END IF;

        v_num_animais := COALESCE(array_length(v_animal_ids, 1), 0);
        IF v_num_animais = 0 THEN
            SELECT l.nome INTO v_lote_nome FROM lotes l WHERE l.id = v_lote_id AND l.tenant_id = v_auth_tenant;
            RAISE EXCEPTION 'O lote "%" não tem animais ativos nem em quarentena na fazenda em %: trato não lançado e estoque não alterado.',
                COALESCE(v_lote_nome, v_lote_id::TEXT), to_char(v_data, 'DD/MM/YYYY'); /*pct33-msg*/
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

            /*pct33-frac*/
            INSERT INTO custos_animal (
                tenant_id, fazenda_id, animal_id, dieta_id, produto_id, lote_id,
                quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado,
                data_consumo, fase, trato_id
            )
            SELECT v_auth_tenant, p_fazenda_id, f.animal_id, v_dieta.id, v_produto_id, v_lote_id,
                   v_qty_kg * f.fracao,                      -- kg do animal (peso metabólico ou igual)
                   v_custo_un / v_fator,                     -- R$/kg aplicado
                   v_valor * f.fracao,
                   v_data, v_fase, v_trato_id
              FROM public.fn_trato_fracoes(v_auth_tenant, p_fazenda_id, v_animal_ids) f;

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

        /*pct33-dieta-lote*/
        IF v_lote_id IS NOT NULL THEN
            UPDATE lotes
               SET dieta_desde = CASE WHEN dieta_id IS DISTINCT FROM v_dieta.id THEN v_data ELSE dieta_desde END,
                   dieta_id = v_dieta.id
             WHERE id = v_lote_id AND tenant_id = v_auth_tenant
               AND (dieta_desde IS NULL OR v_data >= dieta_desde);
        END IF;

        -- Registro do trato por animal: alimenta histórico, dossiê, KPIs e a
        -- verificação "dieta em uso" antes de excluir.
        /*pct33-frac2*/
        INSERT INTO nutricao_animais (
            tenant_id, fazenda_id, animal_id, dieta_id, lote_id, deposito_id,
            quantidade_kg, valor_unitario_kg, valor_total_consumido,
            data_consumo, fase, trato_id
        )
        SELECT v_auth_tenant, p_fazenda_id, f.animal_id, v_dieta.id, v_lote_id, v_deposito_id,
               v_total_kg * f.fracao,
               CASE WHEN v_total_kg > 0 THEN v_total_valor / v_total_kg ELSE 0 END,
               v_total_valor * f.fracao,
               v_data, v_fase, v_trato_id
          FROM public.fn_trato_fracoes(v_auth_tenant, p_fazenda_id, v_animal_ids) f;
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
revoke all on function public.apply_nutrition_feed(p_payload json, p_tenant_id uuid, p_fazenda_id uuid, p_idempotency_key text) from public, anon, authenticated, service_role;
grant execute on function public.apply_nutrition_feed(p_payload json, p_tenant_id uuid, p_fazenda_id uuid, p_idempotency_key text) to authenticated, service_role;

-- assign_animals(p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean)  [so-banco]  md5 vivo d07a1b56e84adb883eee9cfa8b2fc82e
CREATE OR REPLACE FUNCTION public.assign_animals(p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_target_fazenda_id uuid;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
  v_pasto_lote        uuid;
  v_pasto_erro        text;
  v_pasto_mov         jsonb;
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de destino não informado.');
  END IF;

  -- Só animais ATIVOS, da empresa, sem lote (idempotência do fluxo de associação).
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido encontrado. Os animais já podem estar vinculados a um lote.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;
  SELECT pasto_id INTO v_pasto_lote FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;
  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_erro := public.fn_pasto_bloqueio(p_tenant_id, v_pasto_lote);
    IF v_pasto_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_pasto_erro);
    END IF;
  END IF;

  -- Move e registra histórico APENAS dos animais realmente movidos.
  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, NULL, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, NULL, false, false, coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_mov := public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_date, p_motivo);
  END IF;
  RETURN jsonb_build_object('success', true, 'assigned', v_count,
    'pasto_movidos', COALESCE((v_pasto_mov->>'movidos')::int, 0));
END;
$function$;
revoke all on function public.assign_animals(p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean) from public, anon, authenticated, service_role;
grant execute on function public.assign_animals(p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean) to authenticated, service_role;

-- calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 1b9aa03a9c4708bbbd569e83e4a66b54
CREATE OR REPLACE FUNCTION public.calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rec numeric := 0;
    v_des numeric := 0;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resultado financeiro.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_rec FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'RECEBIDO';
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_des FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'PAGO';
    RETURN CASE WHEN v_rec = 0 THEN 0 ELSE ROUND(((v_rec - v_des) / v_rec) * 100, 2) END;
END $function$;
revoke all on function public.calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- clone_tenant_template_data()  [logica]  md5 vivo 63e552dcd5dac757f340edb2b91db059
CREATE OR REPLACE FUNCTION public.clone_tenant_template_data()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_template_id UUID;
BEGIN
    -- Only clone for non-template tenants
    IF NEW.is_template = true THEN
        RETURN NEW;
    END IF;

    -- Find the master template
    SELECT id INTO v_template_id FROM public.tenants WHERE is_template = true LIMIT 1;
    
    IF v_template_id IS NOT NULL THEN
        
        -- Clone Perfis de Usuario
        INSERT INTO public.perfis_usuario (tenant_id, nome, descricao, permissoes)
        SELECT NEW.id, nome, descricao, permissoes
        FROM public.perfis_usuario
        WHERE tenant_id = v_template_id;

        -- Clone Cargos (Assuming is_active exists here, if not it will fail and we fix it)
        -- We'll check if is_active exists by letting it run. If it fails, we fix it.
        -- Wait, better to be safe. Let's look at the original code.
        -- It was there originally. We only remove from perfis_usuario.
        INSERT INTO public.cargos (tenant_id, nome, descricao, is_active)
        SELECT NEW.id, nome, descricao, is_active
        FROM public.cargos
        WHERE tenant_id = v_template_id;

        -- Clone Categorias de Sistema
        INSERT INTO public.categorias_sistema (tenant_id, modulo, nome, cor, is_active, modulo_vinculado, is_system)
        SELECT NEW.id, modulo, nome, cor, is_active, modulo_vinculado, is_system
        FROM public.categorias_sistema
        WHERE tenant_id = v_template_id;

    END IF;

    RETURN NEW;
END;
$function$;
-- public.clone_tenant_template_data(): ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)

-- create_initial_tenant_and_farm(p_user_id uuid, p_cpf_cnpj text, p_razao_social text, p_nome_fantasia text, p_telefone text, p_farm_name text, p_tamanho_hectares numeric)  [logica]  md5 vivo 9d880b0554573c400b9601c39b0fc313
CREATE OR REPLACE FUNCTION public.create_initial_tenant_and_farm(p_user_id uuid, p_cpf_cnpj text, p_razao_social text, p_nome_fantasia text, p_telefone text, p_farm_name text, p_tamanho_hectares numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_tenant_id UUID;
  v_unidade_id UUID;
  v_farm_id UUID;
BEGIN /*guarda-onda7*/ IF coalesce(auth.role(), '') <> 'service_role' AND (auth.uid() IS NULL OR auth.uid() IS DISTINCT FROM p_user_id OR EXISTS (SELECT 1 FROM public.profiles pf WHERE pf.id = p_user_id AND pf.tenant_id IS NOT NULL)) THEN RAISE EXCEPTION 'Acesso Negado: cadastro inicial so para o proprio usuario, ainda sem empresa.' USING ERRCODE = '42501'; END IF; 
  
  -- 1. Criar o Tenant (Empresa)
  INSERT INTO public.tenants (
    nome, 
    document, 
    created_at,
    updated_at
  ) VALUES (
    COALESCE(p_razao_social, p_nome_fantasia, 'Nova Empresa'),
    p_cpf_cnpj,
    NOW(),
    NOW()
  ) RETURNING id INTO v_tenant_id;

  -- 2. Vincular o usuário ao Tenant como 'admin'
  IF EXISTS (SELECT 1 FROM public.profiles WHERE id = p_user_id) THEN
    UPDATE public.profiles
    SET tenant_id = v_tenant_id,
        role = 'ADMIN'
    WHERE id = p_user_id;
  ELSE
    INSERT INTO public.profiles (
      id,
      tenant_id,
      role
    ) VALUES (
      p_user_id,
      v_tenant_id,
      'ADMIN'
    );
  END IF;

  -- 3. Criar a Unidade Matriz
  INSERT INTO public.unidades (
    tenant_id,
    nome,
    razao_social,
    documento,
    tipo,
    ativo,
    created_at
  ) VALUES (
    v_tenant_id,
    COALESCE(p_nome_fantasia, 'Matriz'),
    COALESCE(p_razao_social, 'Matriz'),
    p_cpf_cnpj,
    'MATRIZ',
    true,
    NOW()
  ) RETURNING id INTO v_unidade_id;

  -- 4. Criar a primeira Fazenda
  INSERT INTO public.fazendas (
    tenant_id,
    unidade_id,
    nome,
    area_total,
    area_ha,
    created_at
  ) VALUES (
    v_tenant_id,
    v_unidade_id,
    p_farm_name,
    COALESCE(p_tamanho_hectares, 0),
    COALESCE(p_tamanho_hectares, 0),
    NOW()
  ) RETURNING id INTO v_farm_id;

  -- Retornar sucesso com os IDs criados
  RETURN jsonb_build_object(
    'success', true,
    'tenant_id', v_tenant_id,
    'unidade_id', v_unidade_id,
    'farm_id', v_farm_id
  );
EXCEPTION
  WHEN OTHERS THEN
    RAISE EXCEPTION 'Falha ao processar o onboarding: %', SQLERRM;
END;
$function$;
revoke all on function public.create_initial_tenant_and_farm(p_user_id uuid, p_cpf_cnpj text, p_razao_social text, p_nome_fantasia text, p_telefone text, p_farm_name text, p_tamanho_hectares numeric) from public, anon, authenticated, service_role;
grant execute on function public.create_initial_tenant_and_farm(p_user_id uuid, p_cpf_cnpj text, p_razao_social text, p_nome_fantasia text, p_telefone text, p_farm_name text, p_tamanho_hectares numeric) to authenticated, service_role;

-- custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)  [logica]  md5 vivo 6a3f713346cce36e7acbae6a5d0a2f8c
CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento')
                 AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                THEN COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) END
      INTO v_fim_cria
      FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id;

    RETURN QUERY
    SELECT l.data, l.componente, l.valor,
           CASE l.componente
               WHEN 'AQUISICAO' THEN 'Compra do animal'
               WHEN 'NUTRICAO' THEN COALESCE((SELECT d.nome FROM public.custos_animal c
                                               JOIN public.dietas d ON d.id = c.dieta_id WHERE c.id = l.origem_id), 'Trato')
               WHEN 'SANIDADE' THEN COALESCE((SELECT COALESCE(s.titulo, s.produto) FROM public.sanidade_animais sa
                                               JOIN public.sanidade s ON s.id = sa.sanidade_id WHERE sa.id = l.origem_id), 'Manejo sanitário')
               WHEN 'SANIDADE_SERVICO' THEN COALESCE((SELECT s.titulo FROM public.sanidade s WHERE s.id = l.origem_id), 'Serviço sanitário')
               WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento FROM public.eventos_reprodutivos e WHERE e.id = l.origem_id), 'Manejo reprodutivo')
               WHEN 'ESTOQUE' THEN COALESCE((SELECT p.nome FROM public.movimentacoes_estoque m
                                              JOIN public.produtos p ON p.id = m.produto_id WHERE m.id = l.origem_id), 'Insumo do estoque')
               WHEN 'MAQUINARIO' THEN 'Maquinário do lote'
               WHEN 'FRETE' THEN 'Frete do lote'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
     ORDER BY l.data DESC NULLS LAST, l.componente;
END
$function$;
revoke all on function public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid) to authenticated, service_role;

-- custo_lotes_lancamentos(p_tenant_id uuid, p_lote_ids uuid[], p_desde date)  [logica]  md5 vivo 8d8448c1c68f757289c2cd30b708ec64
CREATE OR REPLACE FUNCTION public.custo_lotes_lancamentos(p_tenant_id uuid, p_lote_ids uuid[], p_desde date)
 RETURNS TABLE(lote_id uuid, data date, componente text, valor numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN /*pct05-fazenda*/ IF (SELECT auth_helpers.fazendas_do_usuario()) IS NOT NULL THEN p_lote_ids := ARRAY(SELECT l.id FROM public.lotes l WHERE l.id = ANY (p_lote_ids) AND (l.fazenda_id IS NULL OR auth_helpers.pode_fazenda(l.fazenda_id))); END IF;

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT COALESCE(a.lote_id, a.lote_saida_id) AS lid,
           l.data,
           CASE WHEN l.componente = 'SANIDADE_SERVICO' THEN 'SANIDADE' ELSE l.componente END AS comp,
           sum(l.valor)
      FROM public.vw_custo_animal_lancamentos l
      JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant_id
     WHERE l.tenant_id = p_tenant_id
       AND COALESCE(a.lote_id, a.lote_saida_id) = ANY (p_lote_ids)
       AND l.componente <> 'AQUISICAO'
       AND (p_desde IS NULL OR l.data >= p_desde)
     GROUP BY 1, 2, 3
     ORDER BY 2, 3;
END
$function$;
revoke all on function public.custo_lotes_lancamentos(p_tenant_id uuid, p_lote_ids uuid[], p_desde date) from public, anon, authenticated, service_role;
grant execute on function public.custo_lotes_lancamentos(p_tenant_id uuid, p_lote_ids uuid[], p_desde date) to authenticated, service_role;

-- delete_demo_tenant(target_tenant_id uuid)  [so-banco]  md5 vivo 4e749230b895285e68c38de06e8da175
CREATE OR REPLACE FUNCTION public.delete_demo_tenant(target_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_is_demo BOOLEAN;
    v_is_template BOOLEAN;
    r RECORD;
    v_sql TEXT;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: operacao restrita a administracao da plataforma.' USING ERRCODE = '42501'; END IF; 
    -- 1. Busca os metadados de segurança do tenant
    SELECT is_demo, is_template INTO v_is_demo, v_is_template 
    FROM public.tenants 
    WHERE id = target_tenant_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Erro: Tenant não encontrado no ecossistema.';
    END IF;

    -- 2. BARREIRA DE SEGURANÇA MÁXIMA DO POSTGRES
    -- Aborta a transação se tentarem deletar o Template Master ou um tenant que NÃO seja de demonstração!
    IF COALESCE(v_is_demo, false) = false OR COALESCE(v_is_template, false) = true THEN
        RAISE EXCEPTION 'Ação Negada de Segurança: Apenas bases marcadas como demonstração (DEMO) podem ser excluídas.';
    END IF;

    -- 3. Desabilita temporariamente os triggers de integridade na transação atual (para remoção em cascata)
    SET LOCAL session_replication_role = 'replica';

    -- 4. Varre todas as tabelas do banco de dados que possuem FK para tenants e apaga os dados vinculados
    FOR r IN (
        SELECT 
            tc.table_schema, 
            tc.table_name, 
            kcu.column_name
        FROM 
            information_schema.table_constraints AS tc 
            JOIN information_schema.key_column_usage AS kcu
              ON tc.constraint_name = kcu.constraint_name
              AND tc.table_schema = kcu.table_schema
            JOIN information_schema.constraint_column_usage AS ccu
              ON ccu.constraint_name = tc.constraint_name
              AND ccu.table_schema = tc.table_schema
        WHERE tc.constraint_type = 'FOREIGN KEY' 
          AND ccu.table_schema = 'public'
          AND ccu.table_name = 'tenants'
          AND ccu.column_name = 'id'
    ) LOOP
        v_sql := format('DELETE FROM %I.%I WHERE %I = %L', 
                        r.table_schema, r.table_name, r.column_name, target_tenant_id);
        EXECUTE v_sql;
    END LOOP;

    -- 5. Exclui o registro principal da tabela tenants
    DELETE FROM public.tenants WHERE id = target_tenant_id;
END;
$function$;
revoke all on function public.delete_demo_tenant(target_tenant_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.delete_demo_tenant(target_tenant_id uuid) to authenticated, service_role;

-- estacao_monta_fatos(p_estacao_id uuid)  [logica]  md5 vivo 159024914351beee445bcbe01bc853a8
CREATE OR REPLACE FUNCTION public.estacao_monta_fatos(p_estacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_est public.estacoes_monta%ROWTYPE;
    v_mat jsonb;
    v_tou jsonb;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT e.fazenda_id FROM public.estacoes_monta e WHERE e.id = p_estacao_id));

    v_est := public.fn_estacao_monta_autoriza(p_estacao_id, 'read');

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', m.id, 'animal_id', m.animal_id, 'brinco', a.brinco, 'raca', a.raca,
               'categoria', m.categoria_na_entrada, 'lote_id', m.lote_id_na_entrada, 'lote', l.nome,
               'data_entrada', m.data_entrada, 'data_saida', m.data_saida, 'motivo_saida', m.motivo_saida,
               'origem', m.origem,
               'status_animal', a.status, 'baixa_data', a.baixa_data,
               'partos_antes', h.partos, 'ultimo_parto_antes', h.ultimo,
               'data_nascimento', CASE WHEN a.data_nascimento_estimada THEN NULL ELSE a.data_nascimento END,
               'inseminacoes', COALESCE(i.lista, '[]'::jsonb),
               'ultima_cobertura', cob.ultima,
               'toque', t.resultado, 'toque_data', t.data_evento,
               'toque_prenha_data', pp.data_evento,
               'concepcao', g.concepcao,
               'prenhez_evento_id', g.evento_id, 'prenhez_tipo', g.tipo_evento,
               'prenhez_touro', g.touro, 'prenhez_partida', g.partida, 'prenhez_tecnico', g.tecnico,
               'parto_data', p.data_evento, 'parto_resultado', p.resultado,
               'crias_vivas', p.vivas, 'crias_mortas', p.mortas,
               'crias_desmamadas', COALESCE(c.desmamadas, 0), 'crias_mortas_ate_desmama', COALESCE(c.mortas, 0),
               'crias_ao_pe', COALESCE(c.ao_pe, 0), 'crias_desmamadas_com_peso', COALESCE(c.com_peso, 0),
               'kg_desmamado', COALESCE(c.kg, 0), 'kg_ajustado_205', COALESCE(c.kg205, 0)
           ) ORDER BY a.brinco), '[]'::jsonb)
      INTO v_mat
      FROM estacao_monta_matrizes m
      JOIN animais a ON a.id = m.animal_id
      LEFT JOIN lotes l ON l.id = m.lote_id_na_entrada
      -- histórico antes de entrar: novilha, primípara ou multípara
      LEFT JOIN LATERAL (
          SELECT count(*) AS partos, max(x.data_evento) AS ultimo FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'Parto'
             AND COALESCE(x.resultado, '') <> 'Aborto' AND x.data_evento < m.data_entrada) h ON true
      -- coberturas na janela e a próxima depois do fim
      LEFT JOIN LATERAL (
          SELECT max(x.data_evento) FILTER (WHERE x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) AS ultima,
                 min(x.data_evento) FILTER (WHERE x.data_evento > v_est.data_fim) AS proxima
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento IN ('IATF', 'Monta')) cob ON true
      LEFT JOIN LATERAL (
          SELECT x.resultado, x.data_evento FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed'
             AND x.tipo_evento = 'Palpação' AND x.resultado IN ('Prenha', 'Vazia')
             AND x.data_evento > COALESCE(cob.ultima, m.data_entrada)
             AND x.data_evento <= LEAST(v_est.data_fim + 150, COALESCE(cob.proxima - 1, v_est.data_fim + 150))
           ORDER BY x.data_evento DESC, x.created_at DESC LIMIT 1) t ON true
      -- último toque positivo da estação (mesmo que depois tenha perdido a prenhez)
      LEFT JOIN LATERAL (
          SELECT x.data_evento, x.dias_gestacao, x.data_cobertura FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed'
             AND x.tipo_evento = 'Palpação' AND x.resultado = 'Prenha'
             AND x.data_evento > m.data_entrada
             AND x.data_evento <= LEAST(v_est.data_fim + 150, COALESCE(cob.proxima - 1, v_est.data_fim + 150))
           ORDER BY x.data_evento DESC, x.created_at DESC LIMIT 1) pp ON true
      LEFT JOIN LATERAL (
          SELECT x.id, x.data_evento, x.resultado,
                 COALESCE(x.crias_vivas, CASE WHEN x.resultado IN ('Aborto', 'Natimorto') THEN 0 ELSE 1 END) AS vivas,
                 COALESCE(x.crias_mortas, CASE WHEN x.resultado = 'Natimorto' THEN 1 ELSE 0 END) AS mortas
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'Parto'
             AND x.data_evento > CASE
                   WHEN pp.data_evento IS NOT NULL THEN pp.data_evento
                   WHEN x.resultado = 'Aborto' THEN COALESCE(cob.ultima, m.data_entrada)
                   ELSE v_est.data_inicio + 240 END
             AND x.data_evento <= v_est.data_fim + 310
             AND (cob.proxima IS NULL OR x.data_evento < cob.proxima)
           ORDER BY x.data_evento LIMIT 1) p ON true
      -- de qual cobertura é a gestação (toque positivo; sem toque, conta a gestação da raça a partir do parto)
      LEFT JOIN LATERAL public.fn_cobertura_da_gestacao(
          v_est.tenant_id, m.animal_id,
          COALESCE(pp.data_evento, p.data_evento),
          CASE WHEN pp.data_evento IS NOT NULL THEN pp.dias_gestacao
               WHEN p.resultado = 'Aborto' THEN NULL
               ELSE public.fn_dias_gestacao(a.raca, v_est.tenant_id) END,
          pp.data_cobertura) g ON COALESCE(pp.data_evento, p.data_evento) IS NOT NULL
      LEFT JOIN LATERAL (
          SELECT jsonb_agg(jsonb_build_object(
                     'id', x.id, 'data', x.data_evento, 'touro', NULLIF(btrim(COALESCE(x.touro, '')), ''),
                     'partida', NULLIF(btrim(COALESCE(x.partida_semen, '')), ''),
                     'tecnico', NULLIF(btrim(COALESCE(x.tecnico, '')), '')) ORDER BY x.data_evento, x.created_at) AS lista
            FROM eventos_reprodutivos x
           WHERE x.animal_id = m.animal_id AND x.tenant_id = v_est.tenant_id AND x.deleted_at IS NULL
             AND COALESCE(x.status, 'completed') = 'completed' AND x.tipo_evento = 'IATF'
             AND x.data_evento BETWEEN v_est.data_inicio AND v_est.data_fim) i ON true
      LEFT JOIN LATERAL (
          SELECT count(*) FILTER (WHERE k.data_desmama IS NOT NULL) AS desmamadas,
                 count(*) FILTER (WHERE k.data_desmama IS NOT NULL AND k.peso_desmama IS NOT NULL) AS com_peso,
                 count(*) FILTER (WHERE k.data_desmama IS NULL AND upper(COALESCE(k.status, '')) = 'MORTO') AS mortas,
                 count(*) FILTER (WHERE k.data_desmama IS NULL AND upper(COALESCE(k.status, '')) IN ('ATIVO', 'QUARENTENA')) AS ao_pe,
                 sum(k.peso_desmama) FILTER (WHERE k.data_desmama IS NOT NULL) AS kg,
                 sum(k.peso_ajustado_205) FILTER (WHERE k.data_desmama IS NOT NULL) AS kg205
            FROM animais k
           WHERE k.parto_evento_id = p.id AND k.tenant_id = v_est.tenant_id AND k.deleted_at IS NULL) c ON true
     WHERE m.estacao_id = v_est.id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', t.id, 'animal_id', t.animal_id, 'identificacao', t.identificacao,
               'lote_id', t.lote_id, 'lote', l.nome, 'data_entrada', t.data_entrada, 'data_saida', t.data_saida)
               ORDER BY l.nome NULLS FIRST, t.data_entrada, t.identificacao), '[]'::jsonb)
      INTO v_tou
      FROM estacao_monta_touros t LEFT JOIN lotes l ON l.id = t.lote_id
     WHERE t.estacao_id = v_est.id;

    RETURN jsonb_build_object('matrizes', v_mat, 'touros', v_tou);
END;
$function$;
revoke all on function public.estacao_monta_fatos(p_estacao_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.estacao_monta_fatos(p_estacao_id uuid) to authenticated, service_role;

-- financeiro_aging(p_tipo text, p_fazenda_id uuid)  [logica]  md5 vivo 3f0af2bb6da70ceb88e3d4ee17f1b84e
CREATE OR REPLACE FUNCTION public.financeiro_aging(p_tipo text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(parceiro_id uuid, parceiro text, a_vencer numeric, d1_30 numeric, d31_60 numeric, d61_90 numeric, d90_mais numeric, total numeric, titulos bigint, mais_antigo date)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo   text := upper(COALESCE(p_tipo, ''));
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    RETURN QUERY
    WITH t AS (
        SELECT CASE WHEN v_tipo = 'PAGAR' THEN c.fornecedor_id ELSE NULL END AS pid, c.valor_total vt, c.data_vencimento dv
          FROM public.contas_pagar c
         WHERE v_tipo = 'PAGAR' AND c.tenant_id = v_tenant AND c.status = 'PENDENTE' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT c.cliente_id, c.valor_total, c.data_vencimento
          FROM public.contas_receber c
         WHERE v_tipo = 'RECEBER' AND c.tenant_id = v_tenant AND c.status = 'PENDENTE' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
    )
    SELECT t.pid, COALESCE(p.nome, 'Sem ' || CASE WHEN v_tipo = 'PAGAR' THEN 'fornecedor' ELSE 'cliente' END),
           COALESCE(sum(t.vt) FILTER (WHERE t.dv >= v_hoje), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 1 AND 30), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 31 AND 60), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 61 AND 90), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv > 90), 0),
           sum(t.vt), count(*), min(t.dv)
      FROM t LEFT JOIN public.parceiros p ON p.id = t.pid
     GROUP BY t.pid, p.nome
     ORDER BY COALESCE(sum(t.vt) FILTER (WHERE t.dv < v_hoje), 0) DESC, sum(t.vt) DESC;
END $function$;
revoke all on function public.financeiro_aging(p_tipo text, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_aging(p_tipo text, p_fazenda_id uuid) to authenticated, service_role;

-- financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid)  [logica]  md5 vivo f22144cfeeb8fc7345e5c3fca0fb42e6
CREATE OR REPLACE FUNCTION public.financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data date, conta text, tipo text, valor numeric, descricao text, origem text, categoria text, natureza_lcdpr text, parceiro text, documento text, centro_custo text, lote text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
    SELECT m.data, COALESCE(b.descricao, b.banco), m.tipo, m.valor, m.descricao, m.origem,
           COALESCE(cat.nome, ''), COALESCE(cat.natureza_lcdpr, ''), COALESCE(par.nome, ''),
           COALESCE(t.documento, ''), COALESCE(t.centro_custo, ''), COALESCE(l.nome, '')
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias b ON b.id = m.conta_bancaria_id /*pct05-fazenda*/ AND (b.fazenda_id IS NULL OR auth_helpers.pode_fazenda(b.fazenda_id))
      LEFT JOIN LATERAL (
          SELECT cp.documento, cp.centro_custo, cp.categoria_id, cp.fornecedor_id pid, cp.lote_id
            FROM public.contas_pagar cp WHERE m.titulo_tipo = 'PAGAR' AND cp.id = m.titulo_id
          UNION ALL
          SELECT cr.documento, cr.centro_custo, cr.categoria_id, cr.cliente_id, cr.lote_id
            FROM public.contas_receber cr WHERE m.titulo_tipo = 'RECEBER' AND cr.id = m.titulo_id
      ) t ON true
      LEFT JOIN public.categorias_sistema cat ON cat.id = t.categoria_id
      LEFT JOIN public.parceiros par ON par.id = t.pid
      LEFT JOIN public.lotes l ON l.id = t.lote_id
     WHERE m.tenant_id = v_tenant AND m.data BETWEEN p_inicio AND p_fim AND (p_conta IS NULL OR m.conta_bancaria_id = p_conta)
     ORDER BY m.data, m.created_at
     LIMIT 20000;
END $function$;
revoke all on function public.financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid) to authenticated, service_role;

-- financeiro_resumo_titulos(p_tipo text, p_fazenda_id uuid)  [logica]  md5 vivo 00b66b9d228f5602af084e4583cabafc
CREATE OR REPLACE FUNCTION public.financeiro_resumo_titulos(p_tipo text, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_mes    date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
    r        jsonb;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF upper(COALESCE(p_tipo, '')) = 'PAGAR' THEN
        SELECT jsonb_build_object(
            'total_qtd',        count(*) FILTER (WHERE status <> 'CANCELADO'),
            'em_aberto_valor',  COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
            'em_aberto_qtd',    count(*) FILTER (WHERE status = 'PENDENTE'),
            'vencido_valor',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje), 0),
            'vencido_qtd',      count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
            'a_vencer_30_valor',COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento BETWEEN v_hoje AND v_hoje + 30), 0),
            'baixado_mes_valor',COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'PAGO' AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes), 0),
            'baixado_mes_qtd',  count(*) FILTER (WHERE status = 'PAGO' AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes),
            'baixado_total',    COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'PAGO'), 0),
            'proximo_vencimento', min(data_vencimento) FILTER (WHERE status = 'PENDENTE' AND data_vencimento >= v_hoje),
            'ultima_baixa',     max((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date) FILTER (WHERE status = 'PAGO')
        ) INTO r FROM public.contas_pagar
        WHERE tenant_id = v_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    ELSIF upper(COALESCE(p_tipo, '')) = 'RECEBER' THEN
        SELECT jsonb_build_object(
            'total_qtd',        count(*) FILTER (WHERE status <> 'CANCELADO'),
            'em_aberto_valor',  COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
            'em_aberto_qtd',    count(*) FILTER (WHERE status = 'PENDENTE'),
            'vencido_valor',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje), 0),
            'vencido_qtd',      count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
            'a_vencer_30_valor',COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento BETWEEN v_hoje AND v_hoje + 30), 0),
            'baixado_mes_valor',COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'RECEBIDO' AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes), 0),
            'baixado_mes_qtd',  count(*) FILTER (WHERE status = 'RECEBIDO' AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes),
            'baixado_total',    COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'RECEBIDO'), 0),
            'proximo_vencimento', min(data_vencimento) FILTER (WHERE status = 'PENDENTE' AND data_vencimento >= v_hoje),
            'ultima_baixa',     max((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date) FILTER (WHERE status = 'RECEBIDO')
        ) INTO r FROM public.contas_receber
        WHERE tenant_id = v_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    ELSE
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    RETURN r;
END $function$;
revoke all on function public.financeiro_resumo_titulos(p_tipo text, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_resumo_titulos(p_tipo text, p_fazenda_id uuid) to authenticated, service_role;

-- fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)  [logica]  md5 vivo 51731321a2677c706b27ab4d24534214
CREATE OR REPLACE FUNCTION public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)
 RETURNS TABLE(saldo numeric, gatilho numeric, alvo numeric, em_aberto numeric, falta numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_min numeric; v_max numeric; v_pp numeric; v_lote numeric;
    v_saldo numeric; v_aberto numeric; v_falta numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    SELECT COALESCE(pf.estoque_minimo, p.estoque_minimo, 0),
           COALESCE(pf.estoque_maximo, p.estoque_maximo),
           COALESCE(pf.ponto_pedido, p.ponto_pedido), p.lote_compra
      INTO v_min, v_max, v_pp, v_lote
      FROM produtos p
      LEFT JOIN produto_parametros_fazenda pf
             ON pf.produto_id = p.id AND pf.fazenda_id = p_fazenda_id AND pf.tenant_id = p.tenant_id
     WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id;
    IF NOT FOUND THEN RETURN; END IF;

    SELECT COALESCE(sum(s.quantidade), 0) INTO v_saldo
      FROM saldos_estoque s JOIN depositos d ON d.id = s.deposito_id
     WHERE s.tenant_id = p_tenant_id AND s.produto_id = p_produto_id AND d.fazenda_id = p_fazenda_id;

    SELECT COALESCE(sum(q), 0) INTO v_aberto FROM (
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0) AS q
          FROM solicitacoes_compra sc, jsonb_array_elements(COALESCE(sc.itens, '[]'::jsonb)) e
         WHERE sc.tenant_id = p_tenant_id AND sc.fazenda_id = p_fazenda_id
           AND sc.status IN ('pending', 'approved')
           AND e->>'produto_id' = p_produto_id::text
           AND NOT EXISTS (SELECT 1 FROM pedidos_compra pc
                            WHERE pc.solicitacao_id = sc.id AND pc.status <> 'canceled')
        UNION ALL
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0)
          FROM pedidos_compra pc, jsonb_array_elements(COALESCE(pc.itens, '[]'::jsonb)) e
         WHERE pc.tenant_id = p_tenant_id AND pc.fazenda_id = p_fazenda_id
           AND pc.status = 'ordered'
           AND e->>'produto_id' = p_produto_id::text
    ) x;

    v_falta := COALESCE(v_max, 2 * v_min) - v_saldo - v_aberto;
    IF v_lote IS NOT NULL AND v_lote > 0 AND v_falta > 0 THEN
        v_falta := ceil(v_falta / v_lote) * v_lote;
    END IF;

    saldo := v_saldo;
    gatilho := COALESCE(NULLIF(v_pp, 0), v_min);
    alvo := COALESCE(v_max, 2 * v_min);
    em_aberto := v_aberto;
    falta := GREATEST(v_falta, 0);
    RETURN NEXT;
END;
$function$;
revoke all on function public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid) to authenticated, service_role;

-- fn_saldo_do_lote(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text)  [logica]  md5 vivo 7723920d1bfc6b0dc7cbb58885fbec0d
CREATE OR REPLACE FUNCTION public.fn_saldo_do_lote(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_total numeric;
BEGIN /*pct05-fazenda*/ IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF;

    -- execute_audit_count roda com o usuário logado, que não tem acesso direto a fn_simula_lotes:
    -- esta função (definer) faz a ponte, só dentro do cliente da sessão.
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(s.quantidade), 0) INTO v_total
      FROM public.fn_simula_lotes(p_tenant_id, p_produto_id, p_deposito_id) s
     WHERE (NULLIF(NULLIF(btrim(COALESCE(p_lote, '')), ''), 'GERAL') IS NULL AND s.papel = 'SEM_LOTE')
        OR (s.papel = 'SALDO' AND s.lote = btrim(p_lote));
    RETURN v_total;
END;
$function$;
revoke all on function public.fn_saldo_do_lote(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text) from public, anon, authenticated, service_role;
grant execute on function public.fn_saldo_do_lote(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text) to authenticated, service_role;

-- fn_valida_data_pesagem()  [logica]  md5 vivo fe84a793ae0559a2297894073fc74687
CREATE OR REPLACE FUNCTION public.fn_valida_data_pesagem()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje     DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_entrada  DATE;
    v_primeira DATE;
BEGIN
    IF NEW.data_pesagem IS NULL OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE'
       AND NEW.data_pesagem IS NOT DISTINCT FROM OLD.data_pesagem
       AND NEW.animal_id IS NOT DISTINCT FROM OLD.animal_id THEN
        RETURN NEW;
    END IF;

    IF NEW.data_pesagem > v_hoje THEN
        RAISE EXCEPTION 'Data da pesagem (%) está no futuro. Informe hoje ou uma data passada.',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY');
    END IF;

    PERFORM public.fn_exige_animal_no_rebanho(NEW.animal_id, NEW.data_pesagem, 'Pesagem');

    -- Nascido na fazenda: está nela desde o nascimento, mesmo que o parto seja lançado dias depois.
    SELECT COALESCE(LEAST(a.data_entrada, lc.data_compra),
                    lc.data_compra,
                    a.data_entrada,
                    CASE WHEN a.origem = 'Nascimento na fazenda' THEN a.data_nascimento END,
                    (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date) /*pct20-entrada*/
      INTO v_entrada
      FROM animais a
      LEFT JOIN lotes_compra lc ON lc.id = a.lote_compra_id
     WHERE a.id = NEW.animal_id;

    SELECT MIN(p.data_pesagem)
      INTO v_primeira
      FROM pesagens p
     WHERE p.animal_id = NEW.animal_id
       AND p.deleted_at IS NULL
       AND p.id IS DISTINCT FROM NEW.id;

    IF v_primeira IS NOT NULL AND (v_entrada IS NULL OR v_primeira < v_entrada) THEN
        v_entrada := v_primeira;
    END IF;

    IF v_entrada IS NOT NULL AND NEW.data_pesagem < v_entrada THEN
        RAISE EXCEPTION 'Data da pesagem (%) é anterior à entrada do animal na fazenda (%).',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY');
    END IF;

    RETURN NEW;
END;
$function$;
-- public.fn_valida_data_pesagem(): ACL com PUBLIC preservada pelo CREATE OR REPLACE (nada concedido ou revogado)

-- get_animais_em_carencia(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 617c3e0aa15ec5d82070a219c4b46092
CREATE OR REPLACE FUNCTION public.get_animais_em_carencia(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, brinco text, lote_id uuid, fazenda_id uuid, manejo text, liberacao date, dias_restantes integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_auth_tenant uuid := p_tenant_id;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Um registro por animal vivo (a liberação mais distante vence), ordenado de forma estável
    -- para a paginação por .range() não repetir/pular linhas.
    RETURN QUERY
    SELECT x.id, x.brinco::text, x.lote_id, x.fazenda_id, x.manejo, x.liberacao, (x.liberacao - v_hoje)::integer
      FROM (
          SELECT DISTINCT ON (a.id)
                 a.id, a.brinco, a.lote_id, a.fazenda_id, c.manejo, c.liberacao
            FROM public.fn_animais_em_carencia_abate(v_auth_tenant, v_hoje) c
            JOIN public.animais a
              ON a.id = c.animal_id
             AND a.tenant_id = v_auth_tenant
             AND a.deleted_at IS NULL
             AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           WHERE (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           ORDER BY a.id, c.liberacao DESC
      ) x
     ORDER BY x.liberacao, x.brinco, x.id;
END;
$function$;
revoke all on function public.get_animais_em_carencia(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_animais_em_carencia(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 25b0033706075fbed56f697bef6aee24
CREATE OR REPLACE FUNCTION public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'active',      COUNT(*) FILTER (WHERE status = 'ATIVO'),
      'quarantine',  COUNT(*) FILTER (WHERE status = 'QUARENTENA'),
      'dead',        COUNT(*) FILTER (WHERE status = 'MORTO'),
      'sold',        COUNT(*) FILTER (WHERE status = 'VENDIDO'),
      'slaughtered', COUNT(*) FILTER (WHERE status = 'ABATIDO'),
      'discarded',   COUNT(*) FILTER (WHERE status = 'DESCARTADO'),
      'lost',        COUNT(*) FILTER (WHERE status = 'EXTRAVIADO'),
      -- rebanho vivo na propriedade (inclui o que está embarcando/em trânsito)
      'total_live',  COUNT(*) FILTER (WHERE status IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO')),
      'avg_weight',  COALESCE(
                       AVG(COALESCE(peso_atual, peso_inicial))
                         FILTER (WHERE status IN ('ATIVO','QUARENTENA')
                                   AND COALESCE(peso_atual, peso_inicial, 0) > 0),
                       0)
    ) INTO v_result
    FROM public.animais
    WHERE tenant_id = v_auth_tenant
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND deleted_at IS NULL;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_animal_stats(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_auth_tenant()  [so-banco]  md5 vivo 60788583c8c8f9449e1dd171c6bf24eb
CREATE OR REPLACE FUNCTION public.get_auth_tenant()
 RETURNS uuid
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'auth'
AS $function$
  SELECT tenant_id FROM public.profiles WHERE id = auth.uid() LIMIT 1;
$function$;
revoke all on function public.get_auth_tenant() from public, anon, authenticated, service_role;
grant execute on function public.get_auth_tenant() to authenticated, service_role;

-- get_average_weight_latest(p_tenant_id uuid, p_fazenda_id uuid, p_limit integer)  [logica]  md5 vivo 23f686cb46517f8243d95a84b4cbfce0
CREATE OR REPLACE FUNCTION public.get_average_weight_latest(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_limit integer DEFAULT 200)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    avg_weight numeric;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(AVG(peso), 0) INTO avg_weight
    FROM (
        SELECT peso 
        FROM public.pesagens 
        WHERE tenant_id = p_tenant_id
          AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
        ORDER BY data_pesagem DESC
        LIMIT p_limit
    ) sub;
    
    RETURN avg_weight;
END;
$function$;
revoke all on function public.get_average_weight_latest(p_tenant_id uuid, p_fazenda_id uuid, p_limit integer) from public, anon, authenticated, service_role;
grant execute on function public.get_average_weight_latest(p_tenant_id uuid, p_fazenda_id uuid, p_limit integer) to authenticated, service_role;

-- get_company_global_metrics(p_tenant_id uuid)  [logica]  md5 vivo 835122c7139c71a6849b3d60d1eeb420
CREATE OR REPLACE FUNCTION public.get_company_global_metrics(p_tenant_id uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_total_units int;
    v_matriz_count int;
    v_total_farms int;
    v_total_area numeric;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('admin')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os dados da empresa.' USING ERRCODE = '42501'; END IF;
 /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    -- Contagem de Unidades (Empresas/Filiais)
    SELECT COUNT(*) INTO v_total_units 
    FROM unidades 
    WHERE tenant_id = p_tenant_id;
    
    -- Contagem de Matrizes
    SELECT COUNT(*) INTO v_matriz_count 
    FROM unidades 
    WHERE tenant_id = p_tenant_id AND (tipo ILIKE 'Matriz' OR tipo ILIKE 'Sede');
    
    -- Contagem de Fazendas e Área Total
    SELECT COUNT(*), COALESCE(SUM(CAST(area_total AS numeric)), 0)
    INTO v_total_farms, v_total_area
    FROM fazendas
    WHERE tenant_id = p_tenant_id /*pct12-fazenda*/ AND auth_helpers.pode_fazenda(id);

    RETURN json_build_object(
        'totalUnits', v_total_units,
        'matrizCount', v_matriz_count,
        'totalFarms', v_total_farms,
        'totalArea', v_total_area
    );
END;
$function$;
revoke all on function public.get_company_global_metrics(p_tenant_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_company_global_metrics(p_tenant_id uuid) to authenticated, service_role;

-- get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid, p_dias integer)  [logica]  md5 vivo c73b61dd5282979ce838160cfeb26024
CREATE OR REPLACE FUNCTION public.get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_dias INT := GREATEST(COALESCE(p_dias, 30), 1);
    v_result JSONB;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
 /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               p.peso - LAG(p.peso) OVER w                          AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w)        AS dias
          FROM public.pesagens p
          JOIN public.animais a
            ON a.id = p.animal_id AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT * FROM pares
         WHERE dias > 0
           AND data_pesagem >  v_hoje - v_dias
           AND data_pesagem <= v_hoje
           AND (ganho / dias::NUMERIC) BETWEEN -5 AND 5
    )
    SELECT jsonb_build_object(
        'gmd',         ROUND(SUM(ganho) / NULLIF(SUM(dias), 0)::NUMERIC, 3),
        'animais',     COUNT(DISTINCT animal_id),
        'intervalos',  COUNT(*),
        'dias_animal', COALESCE(SUM(dias), 0),
        'janela_dias', v_dias
    ) INTO v_result
    FROM validos;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid, p_dias integer) from public, anon, authenticated, service_role;
grant execute on function public.get_dashboard_gmd(p_tenant_id uuid, p_fazenda_id uuid, p_dias integer) to authenticated, service_role;

-- get_dashboard_silo(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo a05b8d808e07ea789c97f8613ad9e9be
CREATE OR REPLACE FUNCTION public.get_dashboard_silo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_estoque_kg NUMERIC := 0;
    v_sem_conversao INT := 0;
    v_consumo_total NUMERIC := 0;
    v_primeiro DATE;
    v_base_dias INT := 0;
    v_consumo_dia NUMERIC := 0;
    v_dias NUMERIC;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COALESCE(SUM(pr.estoque_atual * public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg))
                    FILTER (WHERE public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NOT NULL), 0),
           COUNT(*) FILTER (WHERE public.fn_fator_kg_produto(pr.unidade_medida, pr.peso_unitario_kg) IS NULL AND COALESCE(pr.estoque_atual, 0) > 0)
      INTO v_estoque_kg, v_sem_conversao
      FROM public.produtos pr
     WHERE pr.tenant_id = v_auth_tenant
       AND pr.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id)
       AND (pr.is_nutrition_feed = TRUE
            OR (SELECT cs.nome FROM public.categorias_sistema cs WHERE cs.id = pr.categoria_id) = 'Nutrição');

    SELECT COALESCE(SUM(c.quantidade_consumida), 0), MIN(c.data_consumo)
      INTO v_consumo_total, v_primeiro
      FROM public.custos_animal c
     WHERE c.tenant_id = v_auth_tenant
       AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
       AND c.data_consumo >  v_hoje - 14
       AND c.data_consumo <= v_hoje;

    IF v_primeiro IS NOT NULL AND v_consumo_total > 0 THEN
        -- Janela efetiva: quem começou a lançar há 3 dias não pode ter o consumo diluído em 14.
        v_base_dias := GREATEST(1, LEAST(14, v_hoje - v_primeiro + 1));
        v_consumo_dia := v_consumo_total / v_base_dias;
    END IF;

    v_dias := CASE WHEN v_consumo_dia > 0 AND v_estoque_kg > 0
                   THEN FLOOR(v_estoque_kg / v_consumo_dia) END;

    RETURN jsonb_build_object(
        'estoque_kg',          ROUND(v_estoque_kg, 1),
        'consumo_kg_dia',      ROUND(v_consumo_dia, 1),
        'base_dias',           v_base_dias,
        'dias',                v_dias,
        'produtos_sem_conversao', v_sem_conversao
    );
END;
$function$;
revoke all on function public.get_dashboard_silo(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_dashboard_silo(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_finance_summary(p_table_name text, p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 94f9f849c7c0d09b06ad648abaafdec6
CREATE OR REPLACE FUNCTION public.get_finance_summary(p_table_name text, p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(status text, total_value numeric, record_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_tenant_id uuid;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resumo financeiro.' USING ERRCODE = '42501';
    END IF;
  -- 1. Whitelist de tabelas autorizadas para evitar injeções dinâmicas
  IF p_table_name NOT IN ('contas_pagar', 'contas_receber') THEN
    RAISE EXCEPTION 'A tabela % não é permitida para agregações financeiras.', p_table_name;
  END IF;

  -- 2. Busca o tenant_id associado ao usuário autenticado (auth.uid())
  v_user_tenant_id := auth_helpers.get_auth_tenant();

  -- 3. Validação de Segurança: Bloqueia caso o tenant_id solicitado seja diferente do tenant do usuário conectado
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso negado. Você só pode consultar resumos financeiros do seu próprio Tenant (Inquilino) ou de um cliente com acesso de suporte vigente.';
  END IF;

  -- 4. Executa a query dinâmica com segurança (utilizando %I e %L para prevenir injeções de SQL)
  RETURN QUERY EXECUTE format(
    'SELECT status, SUM(valor_total) as total_value, COUNT(*) as record_count 
     FROM %I 
     WHERE tenant_id = %L 
     AND (%L::uuid IS NULL OR fazenda_id = %L::uuid)
     GROUP BY status',
    p_table_name, p_tenant_id, p_fazenda_id, p_fazenda_id
  );
END;
$function$;
revoke all on function public.get_finance_summary(p_table_name text, p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_finance_summary(p_table_name text, p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo a60cbf49d865935cfefa4d066ca19b75
CREATE OR REPLACE FUNCTION public.get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_total_payable DECIMAL := 0;
    v_total_receivable DECIMAL := 0;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resumo financeiro.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_payable
    FROM public.contas_pagar
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'PENDENTE';

    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_receivable
    FROM public.contas_receber
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'PENDENTE';

    RETURN jsonb_build_object(
        'total_payable', v_total_payable,
        'total_receivable', v_total_receivable
    );
END;
$function$;
revoke all on function public.get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_fleet_fuel_kpis(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo f93dea0817b3d13871e0943e2088c3db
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
    COALESCE(SUM(litros), 0) AS total_litros,
    COALESCE(SUM(valor_total), 0) AS gasto_total,
    CASE 
      WHEN SUM(litros) > 0 THEN COALESCE(SUM(valor_total) / SUM(litros), 0)
      ELSE 0
    END AS preco_medio,
    COUNT(id) AS total_abastecimentos
  FROM abastecimentos
  WHERE tenant_id = p_tenant_id
    AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
END;
$function$;
revoke all on function public.get_fleet_fuel_kpis(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_fleet_fuel_kpis(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_herd_total_weight(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 3c16ddbe4c25ae5c4a1ad1bba56887bd
CREATE OR REPLACE FUNCTION public.get_herd_total_weight(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_total numeric;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Última pesagem VÁLIDA de cada animal ATIVO (uma linha por animal).
    SELECT COALESCE(SUM(u.peso), 0)
      INTO v_total
      FROM (
        SELECT DISTINCT ON (p.animal_id) p.peso
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND a.status = 'ATIVO'
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
         ORDER BY p.animal_id, p.data_pesagem DESC, p.created_at DESC
      ) u;

    RETURN v_total;
END;
$function$;
revoke all on function public.get_herd_total_weight(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_herd_total_weight(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- get_herd_weekly_performance(p_tenant_id uuid, p_fazenda_id uuid, p_days integer)  [logica]  md5 vivo 3cfb2904d8104d74ea990eb346618812
CREATE OR REPLACE FUNCTION public.get_herd_weekly_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_days integer DEFAULT 30)
 RETURNS json
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_hoje DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_semanas INT;
    v_result JSON;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    v_semanas := CASE WHEN p_days >= 90 THEN 12 ELSE 6 END;

    WITH pares AS (
        SELECT p.animal_id,
               p.data_pesagem,
               (p.peso - LAG(p.peso) OVER w)
                 / NULLIF((p.data_pesagem - LAG(p.data_pesagem) OVER w), 0)::NUMERIC AS gmd
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
         WHERE p.tenant_id = v_auth_tenant
           AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ),
    validos AS (
        SELECT animal_id, data_pesagem, gmd FROM pares
         WHERE gmd IS NOT NULL AND gmd BETWEEN -5 AND 5
    ),
    semanas AS (
        SELECT i, (v_hoje - 7 * (v_semanas - 1 - i)) AS fim
          FROM generate_series(0, v_semanas - 1) AS i
    )
    SELECT COALESCE(json_agg(q.item ORDER BY q.i), '[]'::json) INTO v_result
      FROM (
        SELECT s.i,
               json_build_object(
                   'label',   to_char(s.fim, 'DD/MM'),
                   'value',   ROUND(AVG(v.gmd)::NUMERIC, 3),
                   'animais', COUNT(DISTINCT v.animal_id)
               ) AS item
          FROM semanas s
          LEFT JOIN validos v
            ON v.data_pesagem >  s.fim - 7
           AND v.data_pesagem <= s.fim
         GROUP BY s.i, s.fim
      ) q;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_herd_weekly_performance(p_tenant_id uuid, p_fazenda_id uuid, p_days integer) from public, anon, authenticated, service_role;
grant execute on function public.get_herd_weekly_performance(p_tenant_id uuid, p_fazenda_id uuid, p_days integer) to authenticated, service_role;

