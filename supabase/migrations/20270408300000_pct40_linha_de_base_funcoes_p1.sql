-- PCT-40 / INT-29: LINHA DE BASE das funcoes (parte 1 de 1).
-- Recria, POR INTEIRO, o corpo VIVO (capturado do banco em 2026-12-17) de 28 funcoes cujo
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
    ('apply_nutrition_feed', 'json, uuid, uuid, text', '7f10fb91acc51013baf55002b423f26b'),
    ('cancelar_adiantamento', 'uuid, text, date', 'a0841d7172ef4db6f38753d2787b52be'),
    ('cancelar_nota_saida', 'uuid, text', '267551d5b12739bd695b17978fc2c0fa'),
    ('cancelar_protocolo_reprodutivo', 'uuid, uuid, text', '1c41de9e4d96a002eab1662dc2c508ee'),
    ('compensar_adiantamento', 'uuid, text, uuid, numeric, date', '699509fedc395f15c510989693e94034'),
    ('conclude_romaneio', 'uuid, text, uuid, jsonb', '93385216832169b40c361a0195b30a8a'),
    ('estornar_compensacao', 'uuid, text', '5102bf70dd60d7adb9ef3e85cd1813e9'),
    ('estornar_conclusao_romaneio', 'uuid, uuid, text', '02a1794f6261aeb2efd8dcb5a33f8a09'),
    ('financeiro_ajustar_saldo_conta', 'uuid, numeric, text', '6eb8c91627e4aeb02e1537ceab9083a0'),
    ('financeiro_baixar_parcial', 'text, uuid, uuid, date, numeric, numeric, numeric', '16676a0ce849762178447648975d723b'),
    ('financeiro_conciliar_linha_movimento', 'uuid, uuid', '501e01ebf51ba39f51081fe527ef945a'),
    ('financeiro_conciliar_linha_varios', 'uuid, uuid[]', '6e106380f37d0b3083f71dfda0f7f70d'),
    ('financeiro_conciliar_linha', 'uuid, uuid, boolean', 'bfd8983604336b9dfe1ff1f8d238c841'),
    ('financeiro_desfazer_linha', 'uuid', '52f3072a62c82f72d511d126d1da0632'),
    ('financeiro_estornar_transferencia', 'uuid, text, date', '99f4678919d07f79591574ad313beba6'),
    ('financeiro_extrato_confronto', 'uuid', '8d02116ab55f3e818a61d7b0e14a2280'),
    ('financeiro_extrato_saldo_gravar', 'uuid, date, numeric, text', '7bdd1d31b98b199a6cf51d353b2254d2'),
    ('financeiro_ignorar_linha', 'uuid, text', '93e08fefff0b195c686222a142414446'),
    ('financeiro_importar_extrato', 'uuid, text, jsonb', '28fb076a32eeb13680ed9738ce258123'),
    ('financeiro_transferir', 'uuid, uuid, numeric, date, text', '120a332c7f2c039cffcd922f120b78aa'),
    ('fn_custo_medio_em_info', 'uuid, uuid, uuid, date', '7e0a440c580ce6d591995f4b5c47d50e'),
    ('gerar_conta_pagar_ocorrencia', 'uuid, uuid, uuid, date, text, text', '49a2bf0d5bfcaf52e96a3916ef9a1a20'),
    ('get_dashboard_custeio', 'uuid, uuid, numeric, numeric, numeric, uuid', 'b57eb4f1a61550898f39b15a1da519e5'),
    ('get_paddock_lotation_summary', 'uuid, uuid', '99e52ff440afc44f9f4eb259ddfdd883'),
    ('registrar_acerto_romaneio', 'uuid, uuid, jsonb', 'b325edc3bdea4d787e99461e6d76a6e5'),
    ('registrar_nota_saida', 'jsonb, jsonb, jsonb', 'c3e3aa6548ca3128fd8f8741db61f4f7'),
    ('relatorio_extrato_conta', 'uuid, date, date', '32cc4f2c3223802a5f43cc2e9a654655'),
    ('rpc_excluir_nota_entrada', 'uuid, uuid', '791c76a645e1aae2b03a3b28d0fefa2d')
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

-- apply_nutrition_feed(p_payload json, p_tenant_id uuid, p_fazenda_id uuid, p_idempotency_key text)  [logica]  md5 vivo 7f10fb91acc51013baf55002b423f26b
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
    v_dep_insumo    UUID;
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

            /*pct33-dep-insumo*/
            v_dep_insumo := COALESCE(NULLIF(insumo->>'deposito_id', '')::UUID, v_deposito_id);
            IF v_dep_insumo <> v_deposito_id
               AND NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_dep_insumo AND tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION 'Acesso Negado: depósito do insumo "%" não pertence ao tenant da sessão.', v_prod.nome;
            END IF;
            SELECT s.quantidade INTO v_saldo_dep
              FROM saldos_estoque s
             WHERE s.produto_id = v_produto_id AND s.deposito_id = v_dep_insumo;
            -- D-10: custo médio do depósito NA DATA do trato (R$ por unidade do estoque); vale para o custo do
            -- animal e para a saída do estoque.
            v_custo_un := public.fn_trato_custo_em(v_auth_tenant, v_produto_id, v_dep_insumo, v_data);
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
                v_auth_tenant, p_fazenda_id, v_produto_id, v_dep_insumo, 'SAIDA',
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

-- cancelar_adiantamento(p_id uuid, p_motivo text, p_data_estorno date)  [logica]  md5 vivo a0841d7172ef4db6f38753d2787b52be
CREATE OR REPLACE FUNCTION public.cancelar_adiantamento(p_id uuid, p_motivo text, p_data_estorno date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    a        public.adiantamentos%ROWTYPE;
    m        public.movimentos_bancarios%ROWTYPE;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    v_data_mov date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos zza WHERE zza.id = p_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status = 'CANCELADO' THEN RAISE EXCEPTION 'Adiantamento já cancelado.' USING ERRCODE = '22023'; END IF;
    IF a.valor_utilizado > 0 THEN
        RAISE EXCEPTION 'Este adiantamento já foi compensado (R$ %). Estorne as compensações antes de cancelar.', public.fmt_brl(a.valor_utilizado) USING ERRCODE = '22023';
    END IF;
    IF a.origem = 'BARTER' THEN
        RAISE EXCEPTION 'Adiantamento de barter nasce do recebimento da contrapartida e não pode ser cancelado aqui.' USING ERRCODE = '22023';
    END IF;

    IF a.movimento_id IS NOT NULL THEN
        SELECT * INTO m FROM public.movimentos_bancarios WHERE id = a.movimento_id;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        -- FIN-16: hoje, ou a data do adiantamento original (erro de lançamento) se o mês dela estiver aberto
        IF p_data_estorno IS NOT NULL AND p_data_estorno <> v_hoje THEN
            IF p_data_estorno <> m.data THEN
                RAISE EXCEPTION 'Data do estorno inválida: use hoje ou a data do adiantamento original (%).', to_char(m.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            v_data_mov := p_data_estorno;
            PERFORM public.fn_periodo_contabil_exigir(v_tenant,
                (SELECT cb.fazenda_id FROM public.contas_bancarias cb WHERE cb.id = m.conta_bancaria_id), v_data_mov);
        END IF;
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_data_mov, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de adiantamento — ' || v_motivo, 300), 'ESTORNO', 'ADIANTAMENTO', a.id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    UPDATE public.adiantamentos SET status = 'CANCELADO', cancelado_motivo = v_motivo WHERE id = a.id;
    RETURN jsonb_build_object('cancelado', true);
END $function$;
revoke all on function public.cancelar_adiantamento(p_id uuid, p_motivo text, p_data_estorno date) from public, anon, authenticated, service_role;
grant execute on function public.cancelar_adiantamento(p_id uuid, p_motivo text, p_data_estorno date) to authenticated, service_role;

-- cancelar_nota_saida(p_nota_id uuid, p_motivo text)  [logica]  md5 vivo 267551d5b12739bd695b17978fc2c0fa
CREATE OR REPLACE FUNCTION public.cancelar_nota_saida(p_nota_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    v_origem  text;
    v_n       int;
    v_pend    int;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar notas de saída.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).';
    END IF;

    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota_id FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN
        RAISE EXCEPTION 'A nota já está cancelada.';
    END IF;
    IF n.estado_fiscal NOT IN ('INTERNA', 'RASCUNHO', 'REJEITADA') THEN
        RAISE EXCEPTION 'Nota com documento fiscal (%): o cancelamento é feito por evento na SEFAZ.', n.estado_fiscal;
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A nota tem título já recebido: estorne o recebimento no Financeiro antes de cancelar.';
    END IF;

    IF n.romaneio_id IS NOT NULL THEN
        -- O título pertence ao romaneio: apenas solta o vínculo.
        UPDATE public.contas_receber SET nota_saida_id = NULL WHERE nota_saida_id = n.id;
    ELSE
        SELECT count(*) INTO v_pend FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        UPDATE public.contas_receber SET status = 'CANCELADO'
         WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> v_pend THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não puderam ser cancelados (%/%). Nada foi alterado.', v_n, v_pend;
        END IF;
        v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);
        IF EXISTS (SELECT 1 FROM public.movimentacoes_estoque
                    WHERE tenant_id = n.tenant_id AND origem_destino = v_origem AND tipo = 'SAIDA') THEN
            -- O estorno é parte do cancelamento (permissão já checada acima: comercial_pedidos:write).
            PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
            PERFORM public.estornar_movimentacoes_por_origem(n.tenant_id, v_origem, 'SAIDA');
            PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        END IF;
    END IF;

    UPDATE public.notas_saida
       SET status = 'canceled', estado_fiscal = 'CANCELADA', cancelada_em = now(), cancelamento_motivo = trim(p_motivo)
     WHERE id = n.id;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'CANCELAMENTO', trim(p_motivo), auth.uid());

    IF n.pedido_id IS NOT NULL THEN
        UPDATE public.pedidos_venda
           SET status = CASE WHEN romaneio_id IS NOT NULL THEN 'canceled' ELSE 'pending' END
         WHERE id = n.pedido_id AND tenant_id = n.tenant_id AND status = 'delivered'
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida o
                            WHERE o.pedido_id = n.pedido_id AND o.id <> n.id AND o.status <> 'canceled');
        GET DIAGNOSTICS v_n = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('id', n.id, 'cancelada', true);
END
$function$;
revoke all on function public.cancelar_nota_saida(p_nota_id uuid, p_motivo text) from public, anon, authenticated, service_role;
grant execute on function public.cancelar_nota_saida(p_nota_id uuid, p_motivo text) to authenticated, service_role;

-- cancelar_protocolo_reprodutivo(p_protocolo_id uuid, p_tenant_id uuid, p_motivo text)  [logica]  md5 vivo 1c41de9e4d96a002eab1662dc2c508ee
CREATE OR REPLACE FUNCTION public.cancelar_protocolo_reprodutivo(p_protocolo_id uuid, p_tenant_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_status   text;
    v_eventos  int;
    v_sanidade int;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzp.fazenda_id FROM public.protocolos_reprodutivos zzp WHERE zzp.id = p_protocolo_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar protocolos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT status INTO v_status FROM protocolos_reprodutivos
     WHERE id = p_protocolo_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Protocolo não encontrado.';
    END IF;
    IF v_status NOT IN ('ativo', 'rascunho') THEN
        RAISE EXCEPTION 'Só protocolos ativos ou em rascunho podem ser cancelados (status atual: %).', v_status;
    END IF;

    UPDATE protocolos_reprodutivos
       SET status = 'cancelado', cancelado_em = now(),
           motivo_cancelamento = NULLIF(btrim(COALESCE(p_motivo, '')), '')
     WHERE id = p_protocolo_id;

    UPDATE protocolo_etapas SET status = 'cancelada'
     WHERE protocolo_id = p_protocolo_id AND status = 'pendente';

    UPDATE protocolo_animais SET status = 'cancelado'
     WHERE protocolo_id = p_protocolo_id AND status = 'ativo';

    -- Agenda reprodutiva ainda não realizada sai da lista.
    UPDATE eventos_reprodutivos SET deleted_at = now()
     WHERE tenant_id = v_tenant AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed'
       AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = p_protocolo_id);
    GET DIAGNOSTICS v_eventos = ROW_COUNT;

    -- Manejos sanitários agendados pelo protocolo (o que já foi REALIZADO fica no histórico).
    UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
     WHERE tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
       AND observacao LIKE '%[PROTOCOLO:' || p_protocolo_id || ']%';
    GET DIAGNOSTICS v_sanidade = ROW_COUNT;

    RETURN jsonb_build_object('success', true, 'eventos_cancelados', v_eventos, 'manejos_cancelados', v_sanidade);
END;
$function$;
revoke all on function public.cancelar_protocolo_reprodutivo(p_protocolo_id uuid, p_tenant_id uuid, p_motivo text) from public, anon, authenticated, service_role;
grant execute on function public.cancelar_protocolo_reprodutivo(p_protocolo_id uuid, p_tenant_id uuid, p_motivo text) to authenticated, service_role;

-- compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date)  [logica]  md5 vivo 699509fedc395f15c510989693e94034
CREATE OR REPLACE FUNCTION public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tt     text := upper(COALESCE(p_titulo_tipo, ''));
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    a        public.adiantamentos%ROWTYPE;
    t        record;
    v_resta  numeric;
    v_quita  boolean;
    v_parc   uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos zza WHERE zza.id = p_adiantamento));

    IF v_tt NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode compensar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor a compensar deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data da compensação não pode ser futura.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO a FROM public.adiantamentos WHERE id = p_adiantamento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status <> 'ABERTO' THEN RAISE EXCEPTION 'Este adiantamento não tem saldo (situação: %).', lower(a.status) USING ERRCODE = '22023'; END IF;
    IF (a.tipo = 'CLIENTE') <> (v_tt = 'RECEBER') THEN
        RAISE EXCEPTION 'Adiantamento de % só compensa título a %.', lower(a.tipo), CASE WHEN a.tipo = 'CLIENTE' THEN 'receber' ELSE 'pagar' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(a.valor - a.valor_utilizado, 2) THEN
        RAISE EXCEPTION 'O valor excede o saldo do adiantamento (saldo R$ %).', public.fmt_brl(a.valor - a.valor_utilizado) USING ERRCODE = '22023';
    END IF;

    IF v_tt = 'RECEBER' THEN
        SELECT id, descricao, valor_total, status, cliente_id AS parceiro INTO t FROM public.contas_receber WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT id, descricao, valor_total, status, fornecedor_id AS parceiro INTO t FROM public.contas_pagar WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título está % e não pode receber compensação.', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;
    IF t.parceiro IS DISTINCT FROM a.parceiro_id THEN
        RAISE EXCEPTION 'O título pertence a outro %.', CASE WHEN a.tipo = 'CLIENTE' THEN 'cliente' ELSE 'fornecedor' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(t.valor_total, 2) THEN
        RAISE EXCEPTION 'O valor excede o em aberto do título (R$ %).', public.fmt_brl(t.valor_total) USING ERRCODE = '22023';
    END IF;

    v_resta := round(t.valor_total - v_valor, 2);
    v_quita := v_resta = 0;

    INSERT INTO public.adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
    VALUES (v_tenant, a.id, v_tt, p_titulo, v_valor, v_quita, v_data) RETURNING id INTO v_parc;
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, valor_movimento, tipo, compensacao_id)
    VALUES (v_tenant, v_tt, p_titulo, v_data, v_valor, 0, 'COMPENSACAO', v_parc);
    PERFORM public.fn_titulo_recalcula_baixas(v_tt, p_titulo);
    UPDATE public.adiantamentos
       SET valor_utilizado = round(valor_utilizado + v_valor, 2),
           status = CASE WHEN round(valor_utilizado + v_valor, 2) >= valor THEN 'QUITADO' ELSE 'ABERTO' END
     WHERE id = a.id;
    RETURN jsonb_build_object('compensacao', v_parc, 'titulo_quitado', v_quita, 'resta_titulo', v_resta,
                              'saldo_adiantamento', round(a.valor - a.valor_utilizado - v_valor, 2));
END $function$;
revoke all on function public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date) from public, anon, authenticated, service_role;
grant execute on function public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date) to authenticated, service_role;

-- conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb)  [logica]  md5 vivo 93385216832169b40c361a0195b30a8a
CREATE OR REPLACE FUNCTION public.conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb DEFAULT NULL::jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant uuid;
    v_destino     text;
    v_data_emb    date;
    v_qtd         integer;
    novo_status   text;
    v_chegada     date;
    v_peso        numeric;
    v_obs         text;
    v_brincos     text;   -- PCT-13
    v_mortos      uuid[] := '{}';
    v_mortos_ok   integer := 0;
    -- financeiro / transferência
    v_rom         record;
    v_vivos       integer;
    v_valor       numeric;
    v_valor_cab   numeric;
    v_cliente     uuid;
    v_categoria   uuid;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT * INTO v_rom
    FROM romaneios
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Em Trânsito'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Em Trânsito.';
    END IF;
    v_destino  := v_rom.tipo_destino;
    v_data_emb := v_rom.data;
    v_qtd      := v_rom.animais_qtd;

    -- p_tipo_destino (vindo do navegador) é ignorado: vale o que foi gravado no embarque.
    IF v_destino IS NULL THEN
        RAISE EXCEPTION 'Este romaneio é anterior ao campo "Tipo de destino". Edite o romaneio e informe o destino (Abate, Venda ou Transferência) antes de concluir.';
    END IF;

    -- Dados da chegada (todos opcionais; sem eles vale o comportamento antigo).
    v_chegada := coalesce(nullif(p_chegada->>'data_chegada', '')::date, public.fn_hoje());
    IF v_chegada > public.fn_hoje() THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.';
    END IF;
    IF v_data_emb IS NOT NULL AND v_chegada < v_data_emb THEN
        RAISE EXCEPTION 'A data de chegada não pode ser anterior à data do embarque (%).', to_char(v_data_emb, 'DD/MM/YYYY');
    END IF;

    v_peso := nullif(p_chegada->>'peso_chegada_kg', '')::numeric;
    IF v_peso IS NOT NULL AND (v_peso <= 0 OR v_peso > 1500 * greatest(coalesce(v_qtd, 1), 1)) THEN
        RAISE EXCEPTION 'Peso na chegada inválido: informe o peso total do lote em kg (maior que zero).';
    END IF;

    v_obs := nullif(btrim(coalesce(p_chegada->>'observacao', '')), '');
    IF v_obs IS NOT NULL AND char_length(v_obs) > 300 THEN
        RAISE EXCEPTION 'A observação da chegada deve ter no máximo 300 caracteres.';
    END IF;

    IF jsonb_typeof(p_chegada->'animais_mortos') = 'array' THEN
        SELECT coalesce(array_agg(DISTINCT e::uuid), '{}') INTO v_mortos
        FROM jsonb_array_elements_text(p_chegada->'animais_mortos') AS t(e);
    END IF;

    IF coalesce(array_length(v_mortos, 1), 0) > 0 THEN
        SELECT count(*) INTO v_mortos_ok
        FROM animais
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
        IF v_mortos_ok <> array_length(v_mortos, 1) THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a este romaneio (ou já foi baixado).';
        END IF;
        IF v_mortos_ok >= coalesce(v_qtd, 0) AND coalesce(v_qtd, 0) > 0 THEN
            RAISE NOTICE 'Todos os animais do romaneio foram informados como mortos.';
        END IF;
    END IF;

    novo_status := CASE v_destino
        WHEN 'TRANSFERENCIA' THEN 'TRANSFERIDO'
        WHEN 'VENDA'         THEN 'VENDIDO'
        ELSE 'ABATIDO'
    END;

    -- Transferência com destino informado: o animal continua no rebanho (ATIVO),
    -- agora na fazenda destino.
    IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM fazendas f
                        WHERE f.id = v_rom.fazenda_destino_id AND f.tenant_id = v_auth_tenant) THEN
            RAISE EXCEPTION 'Fazenda de destino inválida para este tenant.';
        END IF;
        v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant,
            ARRAY(SELECT a.id FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                   AND a.status = 'EM_TRANSITO' AND a.id <> ALL (v_mortos)), v_rom.fazenda_destino_id);
        IF v_brincos IS NOT NULL THEN
            RAISE EXCEPTION 'Já existe animal com o mesmo brinco na fazenda de destino: %. Edite o brinco em Animais antes de confirmar a chegada.', left(v_brincos, 300);
        END IF;
        novo_status := 'ATIVO';
    END IF;

    UPDATE romaneios
    SET status = 'Concluído',
        data_chegada = v_chegada,
        peso_chegada_kg = v_peso,
        mortos_qtd = v_mortos_ok,
        observacao_chegada = v_obs
    WHERE id = p_id AND tenant_id = v_auth_tenant;

    -- Histórico de movimentação (de que lote o animal saiu), antes de limpar lote/pasto.
    IF NOT (v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL) THEN
        INSERT INTO historico_movimentacao_animal
            (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
             motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
        SELECT v_auth_tenant, a.fazenda_id, a.id, a.lote_id, NULL,
               (v_chegada::timestamp AT TIME ZONE 'America/Sao_Paulo'),
               'SAÍDA ' || v_destino || ' — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8)),
               false, false, auth.uid(), a.fazenda_id
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = 'EM_TRANSITO'
           AND a.lote_id IS NOT NULL;
    END IF;

    -- Primeiro os mortos; depois os demais recebem o status final do destino.
    -- Todo animal que sai ganha data e tipo de saída e deixa lote e pasto (antes o vendido seguia
    -- ocupando lote e lotação, e o morto no caminhão ficava sem data nem causa).
    IF v_mortos_ok > 0 THEN
        UPDATE animais
           SET status = 'MORTO', lote_id = NULL, pasto_id = NULL,
               baixa_data = v_chegada, baixa_tipo = 'MORTE', baixa_causa = 'Transporte',
               baixa_motivo = 'Morte no transporte — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        WHERE id = ANY (v_mortos) AND romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    IF v_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        /*pct33-pesagem-chegada*/
        IF v_peso IS NOT NULL THEN
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT v_auth_tenant, v_rom.fazenda_destino_id, b.id,
                   least(1500, greatest(5, round(v_peso * b.w / nullif(sum(b.w) OVER (), 0), 1))),
                   v_chegada, 'Pesagem de chegada — transferência'
              FROM (SELECT a.id,
                           CASE WHEN bool_or(coalesce(nullif(ra.peso_embarque, 0), nullif(a.peso_atual, 0)) IS NULL) OVER ()
                                THEN 1::numeric
                                ELSE coalesce(nullif(ra.peso_embarque, 0), nullif(a.peso_atual, 0)) END AS w
                      FROM animais a
                      LEFT JOIN romaneios_animais ra ON ra.romaneio_id = p_id AND ra.animal_id = a.id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                       AND a.status = 'EM_TRANSITO' AND a.id <> ALL (v_mortos)) b;
        END IF;
        UPDATE animais
        SET status = 'ATIVO',
            fazenda_id = v_rom.fazenda_destino_id,
            romaneio_id = NULL,
            lote_id = NULL,
            pasto_id = NULL
        WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    ELSE
        UPDATE animais
        SET status = novo_status,
            lote_id = NULL,
            pasto_id = NULL,
            baixa_data = v_chegada,
            baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' WHEN 'ABATE' THEN 'ABATE' ELSE 'TRANSFERENCIA' END,
            baixa_motivo = CASE v_destino WHEN 'VENDA' THEN 'Venda' WHEN 'ABATE' THEN 'Abate' ELSE 'Transferência' END
                           || ' — Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
    END IF;

    -- ── Financeiro: venda/abate gera a conta a receber e o valor por animal ──
    IF v_destino IN ('ABATE', 'VENDA') AND coalesce(v_rom.valor_estimado, 0) > 0 THEN
        v_vivos := greatest(coalesce(v_qtd, 0) - v_mortos_ok, 0);
        IF v_vivos > 0 AND coalesce(v_qtd, 0) > 0 THEN
            v_valor     := round(v_rom.valor_estimado * v_vivos / v_qtd, 2);
            v_valor_cab := round(v_valor / v_vivos, 2);

            UPDATE animais
            SET valor_venda = v_valor_cab
            WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = novo_status;

            -- Cliente: parceiro do tenant pelo CNPJ ou, na falta, pelo nome do comprador.
            SELECT pa.id INTO v_cliente
            FROM parceiros pa
            WHERE pa.tenant_id = v_auth_tenant
              AND (
                    (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                     AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                         = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
                 OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
              )
            ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
            LIMIT 1;

            SELECT c.id INTO v_categoria
            FROM categorias_sistema c
            WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
              AND lower(c.nome) IN ('venda de animais', 'receita operacional')
            ORDER BY (lower(c.nome) = 'venda de animais') DESC
            LIMIT 1;

            INSERT INTO contas_receber (
                tenant_id, fazenda_id, cliente_id, descricao, valor_total,
                data_vencimento, status, categoria_id, romaneio_id
            ) VALUES (
                v_auth_tenant, v_rom.fazenda_id, v_cliente,
                'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
                    || ' (' || CASE v_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
                    || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
                    || ' - ' || v_vivos || ' cab. (valor estimado; ajuste após o acerto)',
                v_valor, v_chegada + 30, 'PENDENTE', v_categoria, p_id
            )
            ON CONFLICT (romaneio_id) WHERE romaneio_id IS NOT NULL DO NOTHING;

            -- PCT-15: lote, emissão, documento e parcela do título (rateado se o romaneio sai de mais de um lote).
            PERFORM public.fn_romaneio_vincula_lote(p_id);
        END IF;
    END IF;
END;
$function$;
revoke all on function public.conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb) from public, anon, authenticated, service_role;
grant execute on function public.conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb) to authenticated, service_role;

-- estornar_compensacao(p_id uuid, p_motivo text)  [logica]  md5 vivo 5102bf70dd60d7adb9ef3e85cd1813e9
CREATE OR REPLACE FUNCTION public.estornar_compensacao(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    c        public.adiantamentos_compensacoes%ROWTYPE;
    a        public.adiantamentos%ROWTYPE;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zza.fazenda_id FROM public.adiantamentos_compensacoes zzk JOIN public.adiantamentos zza ON zza.id = zzk.adiantamento_id WHERE zzk.id = p_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar compensações.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO c FROM public.adiantamentos_compensacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Compensação não encontrada.' USING ERRCODE = '23503'; END IF;
    IF c.estornada THEN RAISE EXCEPTION 'Compensação já estornada.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = c.adiantamento_id FOR UPDATE;

    IF c.titulo_tipo = 'RECEBER' THEN
        PERFORM 1 FROM public.contas_receber WHERE id = c.titulo_id FOR UPDATE;
    ELSE
        PERFORM 1 FROM public.contas_pagar WHERE id = c.titulo_id FOR UPDATE;
    END IF;

    PERFORM set_config('app.adiant_estorno', '1', true);
    UPDATE public.adiantamentos_compensacoes SET estornada = true, estornada_motivo = v_motivo WHERE id = c.id;
    UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE compensacao_id = c.id;
    PERFORM public.fn_titulo_recalcula_baixas(c.titulo_tipo, c.titulo_id);
    PERFORM set_config('app.adiant_estorno', '', true);

    UPDATE public.adiantamentos SET valor_utilizado = round(valor_utilizado - c.valor, 2), status = 'ABERTO' WHERE id = a.id AND status <> 'CANCELADO';
    RETURN jsonb_build_object('estornada', true, 'valor', c.valor);
END $function$;
revoke all on function public.estornar_compensacao(p_id uuid, p_motivo text) from public, anon, authenticated, service_role;
grant execute on function public.estornar_compensacao(p_id uuid, p_motivo text) to authenticated, service_role;

-- estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text)  [logica]  md5 vivo 02a1794f6261aeb2efd8dcb5a33f8a09
CREATE OR REPLACE FUNCTION public.estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_motivo  text := btrim(coalesce(p_motivo, ''));
    v_rom     public.romaneios%ROWTYPE;
    v_cod     text;
    v_ids     uuid[];
    v_tits    uuid[];
    t         record;
    v_animais int := 0;
    v_mortos  int := 0;
    v_sem_lote int := 0;
    v_fretes  text;
    v_transf  uuid[] := '{}';
    v_total   int;
    v_anexos  text[];
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para estornar a conclusão de romaneios.' USING ERRCODE = '42501';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo de 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    IF char_length(v_motivo) > 300 THEN
        RAISE EXCEPTION 'O motivo do estorno deve ter no máximo 300 caracteres.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_rom FROM public.romaneios WHERE id = p_id AND tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'Só se estorna a conclusão de romaneio Concluído (situação atual: %).', coalesce(v_rom.status, '—')
            USING ERRCODE = '22023';
    END IF;
    v_cod := coalesce(v_rom.codigo, left(p_id::text, 8));

    -- Nota de saída ligada e não cancelada: o documento fiscal manda no que foi vendido.
    IF EXISTS (SELECT 1 FROM public.notas_saida n
                WHERE n.romaneio_id = p_id AND n.tenant_id = p_tenant_id AND coalesce(n.status, '') <> 'canceled') THEN
        RAISE EXCEPTION 'Este romaneio tem nota de saída. Cancele a nota antes de estornar a conclusão.' USING ERRCODE = '22023';
    END IF;

    -- Título do romaneio: precisa estar sem recebimento, sem baixa parcial e sem adiantamento compensado.
    FOR t IN SELECT c.id, c.status, c.valor_pago, c.valor_baixado FROM public.contas_receber c
              WHERE c.romaneio_id = p_id AND c.tenant_id = p_tenant_id FOR UPDATE
    LOOP
        IF upper(coalesce(t.status, '')) NOT IN ('PENDENTE', 'CANCELADO')
           OR coalesce(t.valor_pago, 0) > 0 OR coalesce(t.valor_baixado, 0) > 0
           OR EXISTS (SELECT 1 FROM public.titulos_baixas b WHERE b.titulo_tipo = 'RECEBER' AND b.titulo_id = t.id AND NOT b.estornada)
           OR EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes ac WHERE ac.titulo_tipo = 'RECEBER' AND ac.titulo_id = t.id AND NOT ac.estornada)
        THEN
            RAISE EXCEPTION 'O título a receber deste romaneio já tem recebimento ou adiantamento compensado. Estorne o recebimento no Financeiro antes de estornar a conclusão.'
                USING ERRCODE = '22023';
        END IF;
        v_tits := array_append(coalesce(v_tits, '{}'), t.id);
    END LOOP;

    -- Animais da venda/abate (e os mortos no caminhão), sempre pelo vínculo com este romaneio.
    SELECT coalesce(array_agg(a.id), '{}') INTO v_ids
      FROM public.animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = p_tenant_id
       AND (upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO')
            OR (upper(coalesce(a.status, '')) = 'MORTO' AND a.baixa_motivo = 'Morte no transporte — Romaneio ' || v_cod));
    -- Transferência para outra fazenda: os animais já são da fazenda de destino (ATIVO, sem romaneio). Só voltam se ainda
    -- estão lá, sem lote nem pasto, e todos os embarcados estão contabilizados (vivos no destino ou mortos no caminhão).
    IF v_rom.tipo_destino = 'TRANSFERENCIA' AND v_rom.fazenda_destino_id IS NOT NULL THEN
        SELECT coalesce(array_agg(a.id), '{}') INTO v_transf
          FROM public.animais a JOIN public.romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.tenant_id = p_tenant_id AND a.romaneio_id IS NULL AND upper(coalesce(a.status, '')) = 'ATIVO'
           AND a.fazenda_id = v_rom.fazenda_destino_id AND a.deleted_at IS NULL AND a.lote_id IS NULL AND a.pasto_id IS NULL;
        SELECT count(*) INTO v_total FROM public.romaneios_animais ra WHERE ra.romaneio_id = p_id;
        IF coalesce(array_length(v_transf, 1), 0) + coalesce(array_length(v_ids, 1), 0) <> v_total THEN
            RAISE EXCEPTION 'Há animal desta transferência que já foi alocado em lote ou pasto, movido ou baixado na fazenda de destino. Devolva-o por uma nova transferência.'
                USING ERRCODE = '22023';
        END IF;
    END IF;
    IF coalesce(array_length(v_ids, 1), 0) + coalesce(array_length(v_transf, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Nenhum animal deste romaneio está baixado pela conclusão: não há o que estornar.' USING ERRCODE = '22023';
    END IF;

    SELECT count(*) FILTER (WHERE upper(coalesce(a.status, '')) = 'MORTO') INTO v_mortos
      FROM public.animais a WHERE a.id = ANY (v_ids);

    -- Os animais voltam para a carga (EM_TRANSITO), com o lote de origem; sem pasto (a realocar depois).
    PERFORM set_config('app.romaneio_estorno', '1', true);
    WITH origem AS (
        SELECT a.id,
               (SELECT l.id FROM public.lotes l
                 WHERE l.tenant_id = a.tenant_id
                   AND l.id = coalesce(a.lote_saida_id,
                                       (SELECT h.lote_origem_id FROM public.historico_movimentacao_animal h
                                         WHERE h.animal_id = a.id
                                           AND h.motivo = 'SAÍDA ' || coalesce(v_rom.tipo_destino, '') || ' — Romaneio ' || v_cod
                                         ORDER BY h.data_movimentacao DESC LIMIT 1))) AS lote
          FROM public.animais a WHERE a.id = ANY (v_ids) OR a.id = ANY (v_transf)
    )
    UPDATE public.animais a
       SET status = 'EM_TRANSITO', romaneio_id = p_id,
           fazenda_id = CASE WHEN a.id = ANY (v_transf) THEN v_rom.fazenda_id ELSE a.fazenda_id END, baixa_data = NULL, baixa_tipo = NULL, baixa_causa = NULL, baixa_motivo = NULL,
           valor_venda = NULL, pasto_id = NULL, lote_id = coalesce(a.lote_id, o.lote)
      FROM origem o
     WHERE a.id = o.id;
    GET DIAGNOSTICS v_animais = ROW_COUNT;
    PERFORM set_config('app.romaneio_estorno', '', true);
    SELECT count(*) INTO v_sem_lote FROM public.animais a WHERE (a.id = ANY (v_ids) OR a.id = ANY (v_transf)) AND a.lote_id IS NULL;

    -- A linha de saída gravada na conclusão deixa de valer.
    DELETE FROM public.historico_movimentacao_animal h
     WHERE h.animal_id = ANY (v_ids) AND h.tenant_id = p_tenant_id
       AND h.motivo = 'SAÍDA ' || coalesce(v_rom.tipo_destino, '') || ' — Romaneio ' || v_cod;

    -- Título a receber do romaneio: sai (a conclusão cria outro). O rateio por lote vai junto.
    IF v_tits IS NOT NULL THEN
        DELETE FROM public.titulos_rateio_lotes WHERE titulo_tipo = 'RECEBER' AND titulo_id = ANY (v_tits);
        -- anexos do título: as linhas saem aqui; a tela apaga os arquivos do Storage com os caminhos devolvidos
        SELECT array_agg(x.caminho) INTO v_anexos FROM public.titulos_anexos x
         WHERE x.titulo_tipo = 'RECEBER' AND x.titulo_id = ANY (v_tits) AND x.tenant_id = p_tenant_id;
        DELETE FROM public.titulos_anexos WHERE titulo_tipo = 'RECEBER' AND titulo_id = ANY (v_tits) AND tenant_id = p_tenant_id;
        PERFORM set_config('app.origem_titulo', '1', true);
        DELETE FROM public.contas_receber WHERE id = ANY (v_tits) AND tenant_id = p_tenant_id;
        PERFORM set_config('app.origem_titulo', '', true);
    END IF;

    -- Romaneio volta a "Em Trânsito", sem chegada nem acerto (o histórico ganha o motivo).
    PERFORM set_config('app.romaneio_obs', left('Conclusão estornada: ' || v_motivo, 400), true);
    UPDATE public.romaneios
       SET status = 'Em Trânsito', data_chegada = NULL, peso_chegada_kg = NULL, mortos_qtd = 0, observacao_chegada = NULL,
           acerto_data = NULL, acerto_base = NULL, peso_carcaca_kg = NULL, peso_vivo_acerto_kg = NULL, rendimento_real_pct = NULL,
           preco_acerto = NULL, valor_bruto = NULL, valor_bonificacoes = NULL, valor_descontos = NULL, funrural_pct = NULL,
           valor_funrural = NULL, valor_liquido = NULL, acerto_vencimento = NULL, acerto_observacao = NULL,
           acerto_por = NULL, acerto_em = NULL
     WHERE id = p_id AND tenant_id = p_tenant_id;
    PERFORM set_config('app.romaneio_obs', '', true);

    -- Frete ligado (Frota): só avisa, nunca apaga.
    SELECT string_agg(coalesce(nullif(btrim(f.documento), ''), f.origem || ' → ' || f.destino, left(f.id::text, 8)), ', ') INTO v_fretes
      FROM public.frota_fretes f WHERE f.romaneio_id = p_id AND f.tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais', v_animais,
        'mortos_no_transporte', v_mortos,
        'sem_lote', v_sem_lote,
        'pasto_a_realocar', v_animais,
        'titulo_removido', v_tits IS NOT NULL,
        'frete_vinculado', v_fretes,
        'transferidos_de_volta', coalesce(array_length(v_transf, 1), 0),
        'anexos', to_jsonb(coalesce(v_anexos, '{}'::text[]))
    );
END;
$function$;
revoke all on function public.estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text) from public, anon, authenticated, service_role;
grant execute on function public.estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text) to authenticated, service_role;

-- financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text)  [logica]  md5 vivo 6eb8c91627e4aeb02e1537ceab9083a0
CREATE OR REPLACE FUNCTION public.financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    c        record;
    v_dif    numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ajustar saldo de conta.' USING ERRCODE = '42501';
    END IF;
    IF p_novo_saldo IS NULL THEN
        RAISE EXCEPTION 'Informe o novo saldo.' USING ERRCODE = '22023';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do ajuste (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO c FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Conta bancária não encontrada.' USING ERRCODE = '23503';
    END IF;
    v_dif := round(p_novo_saldo, 2) - round(COALESCE(c.saldo_atual, 0), 2);
    IF v_dif = 0 THEN
        RETURN jsonb_build_object('ajustado', false, 'saldo_conta', c.saldo_atual);
    END IF;
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
    VALUES (v_tenant, p_conta_id, v_hoje, CASE WHEN v_dif > 0 THEN 'CREDITO' ELSE 'DEBITO' END, abs(v_dif),
            left('Ajuste de saldo: ' || btrim(p_motivo), 300), 'AJUSTE');
    UPDATE public.contas_bancarias SET saldo_atual = round(p_novo_saldo, 2) WHERE id = p_conta_id;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('ajustado', true, 'diferenca', v_dif, 'saldo_conta', round(p_novo_saldo, 2));
END $function$;
revoke all on function public.financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text) to authenticated, service_role;

-- financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date, p_valor_principal numeric, p_juros numeric, p_desconto numeric)  [logica]  md5 vivo 16676a0ce849762178447648975d723b
CREATE OR REPLACE FUNCTION public.financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date, p_valor_principal numeric, p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_princ  numeric := round(COALESCE(p_valor_principal, 0), 2);
    v_juros  numeric := round(COALESCE(p_juros, 0), 2);
    v_desc   numeric := round(COALESCE(p_desconto, 0), 2);
    v_mov_v  numeric;
    v_conta  record;
    t        record;
    v_mov    uuid;
    v_baixa  uuid;
    v_saldo  numeric;
    v_novo   record;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura (hoje é %).', to_char(v_hoje, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_data < DATE '2000-01-01' THEN RAISE EXCEPTION 'Data da baixa inválida.' USING ERRCODE = '22023'; END IF;
    IF v_princ < 0 OR v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Valor pago, juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    v_mov_v := round(v_princ + v_juros, 2);
    IF v_mov_v <= 0 THEN RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO v_conta FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) da baixa.' USING ERRCODE = '22023'; END IF;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título "%" está % e não pode ser baixado.', COALESCE(t.descricao, '—'), lower(COALESCE(t.status, 'sem situação'))
            USING ERRCODE = '22023';
    END IF;
    v_saldo := round(t.valor_total, 2);
    IF round(v_princ + v_desc, 2) > v_saldo THEN
        RAISE EXCEPTION 'O valor (R$ % + desconto R$ %) é maior que o saldo em aberto do título (R$ %).',
            public.fmt_brl(v_princ), public.fmt_brl(v_desc), public.fmt_brl(v_saldo) USING ERRCODE = '22023';
    END IF;
    IF round(v_princ + v_desc, 2) <= 0 THEN
        RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_tenant, p_conta_id, v_data, CASE WHEN v_tipo = 'PAGAR' THEN 'DEBITO' ELSE 'CREDITO' END, v_mov_v,
            left(CASE WHEN v_tipo = 'PAGAR' THEN 'Pagamento' ELSE 'Recebimento' END
                 || CASE WHEN round(v_princ + v_desc, 2) < v_saldo THEN ' parcial' ELSE '' END
                 || ': ' || COALESCE(t.descricao, 'título'), 200), v_tipo, v_tipo, p_id)
    RETURNING id INTO v_mov;
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'PAGAR' THEN -v_mov_v ELSE v_mov_v END, 2)
     WHERE id = p_conta_id;

    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto,
                                       valor_movimento, conta_bancaria_id, movimento_id, tipo)
    VALUES (v_tenant, v_tipo, p_id, v_data, v_princ, v_juros, v_desc, v_mov_v, p_conta_id, v_mov, 'DINHEIRO')
    RETURNING id INTO v_baixa;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('baixa', v_baixa, 'movimento', v_mov, 'valor_movimento', v_mov_v,
        'quitado', v_novo.status <> 'PENDENTE',
        'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;
revoke all on function public.financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date, p_valor_principal numeric, p_juros numeric, p_desconto numeric) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date, p_valor_principal numeric, p_juros numeric, p_desconto numeric) to authenticated, service_role;

-- financeiro_conciliar_linha_movimento(p_linha_id uuid, p_movimento_id uuid)  [logica]  md5 vivo 501e01ebf51ba39f51081fe527ef945a
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_movimento(p_linha_id uuid, p_movimento_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    m        public.movimentos_bancarios%ROWTYPE;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;
    SELECT * INTO m FROM public.movimentos_bancarios WHERE id = p_movimento_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Movimento do sistema não encontrado.' USING ERRCODE = '23503';
    END IF;

    IF m.conta_bancaria_id <> l.conta_bancaria_id THEN
        RAISE EXCEPTION 'O movimento é de outra conta bancária.' USING ERRCODE = '22023';
    END IF;
    IF m.origem IN ('ESTORNO', 'SALDO_INICIAL') OR m.estorno_de IS NOT NULL
       OR EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id) THEN
        RAISE EXCEPTION 'Este movimento é um estorno, o saldo inicial ou já foi estornado: não serve para conciliar.' USING ERRCODE = '22023';
    END IF;
    IF (l.valor < 0 AND m.tipo <> 'DEBITO') OR (l.valor > 0 AND m.tipo <> 'CREDITO') THEN
        RAISE EXCEPTION 'O sentido não confere: o extrato tem % e o movimento é %.',
            CASE WHEN l.valor < 0 THEN 'saída' ELSE 'entrada' END, CASE WHEN m.tipo = 'DEBITO' THEN 'saída' ELSE 'entrada' END
            USING ERRCODE = '22023';
    END IF;
    IF round(m.valor, 2) <> round(abs(l.valor), 2) THEN
        RAISE EXCEPTION 'O valor não confere: o extrato tem R$ % e o movimento R$ %.',
            to_char(abs(l.valor), 'FM999G999G990D00'), to_char(m.valor, 'FM999G999G990D00') USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.extrato_linhas o WHERE o.movimento_id = m.id) THEN
        RAISE EXCEPTION 'Este movimento já está conciliado com outra linha do extrato.' USING ERRCODE = '22023';
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', movimento_id = m.id, titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false,
           observacao = left('Já lançado no sistema: ' || coalesce(m.descricao, 'movimento'), 200), resolvido_em = now()
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'movimento_id', m.id);
END;
$function$;
revoke all on function public.financeiro_conciliar_linha_movimento(p_linha_id uuid, p_movimento_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_conciliar_linha_movimento(p_linha_id uuid, p_movimento_id uuid) to authenticated, service_role;

-- financeiro_conciliar_linha_varios(p_linha_id uuid, p_titulos uuid[])  [logica]  md5 vivo 6e106380f37d0b3083f71dfda0f7f70d
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_varios(p_linha_id uuid, p_titulos uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_tipo   text;
    v_ids    uuid[];
    v_id     uuid;
    v_valor  numeric;
    v_status text;
    v_soma   numeric := 0;
    v_mov    uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT array_agg(DISTINCT x) INTO v_ids FROM unnest(COALESCE(p_titulos, '{}'::uuid[])) x WHERE x IS NOT NULL;
    IF v_ids IS NULL OR cardinality(v_ids) < 2 THEN
        RAISE EXCEPTION 'Escolha ao menos dois títulos (para um só, use a conciliação normal).' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 50 THEN
        RAISE EXCEPTION 'Concilie no máximo 50 títulos por lançamento.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;
    v_tipo := CASE WHEN l.valor < 0 THEN 'PAGAR' ELSE 'RECEBER' END;

    FOREACH v_id IN ARRAY v_ids LOOP
        IF v_tipo = 'PAGAR' THEN
            SELECT valor_total, status INTO v_valor, v_status FROM public.contas_pagar WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        ELSE
            SELECT valor_total, status INTO v_valor, v_status FROM public.contas_receber WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        END IF;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Título não encontrado (saída do banco concilia com conta a pagar; entrada, com conta a receber).' USING ERRCODE = '23503';
        END IF;
        IF upper(COALESCE(v_status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'Um dos títulos já está % e não pode ser conciliado.', lower(COALESCE(v_status, '—')) USING ERRCODE = '22023';
        END IF;
        v_soma := v_soma + v_valor;
    END LOOP;
    IF round(v_soma, 2) <> round(abs(l.valor), 2) THEN
        RAISE EXCEPTION 'SOMA: os títulos somam R$ % e o extrato tem R$ %. Escolha títulos que somem exatamente o valor do lançamento.',
            to_char(v_soma, 'FM999G999G990D00'), to_char(abs(l.valor), 'FM999G999G990D00') USING ERRCODE = '22023';
    END IF;

    PERFORM public.financeiro_baixar_titulos(v_tipo, v_ids, l.conta_bancaria_id, l.data, 0, 0);
    FOREACH v_id IN ARRAY v_ids LOOP
        SELECT m.id INTO v_mov FROM public.movimentos_bancarios m
         WHERE m.tenant_id = v_tenant AND m.titulo_id = v_id AND m.origem IN ('PAGAR', 'RECEBER')
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id)
         ORDER BY m.created_at DESC LIMIT 1;
        INSERT INTO public.extrato_linha_titulos (tenant_id, linha_id, titulo_tipo, titulo_id, movimento_id, valor)
        VALUES (v_tenant, p_linha_id, v_tipo, v_id, v_mov,
                (SELECT CASE WHEN v_tipo = 'PAGAR' THEN (SELECT valor_original FROM public.contas_pagar WHERE id = v_id)
                             ELSE (SELECT valor_original FROM public.contas_receber WHERE id = v_id) END));
    END LOOP;
    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', titulo_tipo = v_tipo, titulo_id = NULL, movimento_id = NULL, resolvido_em = now(),
           observacao = 'Conciliado com ' || cardinality(v_ids) || ' títulos'
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'tipo', v_tipo, 'titulos', cardinality(v_ids));
END $function$;
revoke all on function public.financeiro_conciliar_linha_varios(p_linha_id uuid, p_titulos uuid[]) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_conciliar_linha_varios(p_linha_id uuid, p_titulos uuid[]) to authenticated, service_role;

-- financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean)  [logica]  md5 vivo bfd8983604336b9dfe1ff1f8d238c841
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_tipo   text;
    v_valor  numeric;
    v_status text;
    v_dif    numeric;
    v_mov    uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;

    v_tipo := CASE WHEN l.valor < 0 THEN 'PAGAR' ELSE 'RECEBER' END;
    IF v_tipo = 'PAGAR' THEN
        SELECT valor_total, status INTO v_valor, v_status FROM public.contas_pagar WHERE id = p_titulo_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT valor_total, status INTO v_valor, v_status FROM public.contas_receber WHERE id = p_titulo_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Título não encontrado (saída do banco concilia com conta a pagar; entrada, com conta a receber).' USING ERRCODE = '23503';
    END IF;
    IF upper(COALESCE(v_status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título já está % e não pode ser conciliado.', lower(COALESCE(v_status, '—')) USING ERRCODE = '22023';
    END IF;

    v_dif := round(abs(l.valor) - v_valor, 2);   -- >0 o banco movimentou a mais (juros/multa); <0 a menos (desconto)
    IF v_dif <> 0 AND NOT COALESCE(p_aceitar_diferenca, false) THEN
        RAISE EXCEPTION 'DIFERENCA: o extrato tem R$ % e o título R$ %. Confirme para registrar a diferença como %.',
            to_char(abs(l.valor), 'FM999G999G990D00'), to_char(v_valor, 'FM999G999G990D00'),
            CASE WHEN v_dif > 0 THEN 'juros/multa' ELSE 'desconto' END USING ERRCODE = '22023';
    END IF;

    PERFORM public.financeiro_baixar_titulos(v_tipo, ARRAY[p_titulo_id], l.conta_bancaria_id, l.data,
                                             greatest(v_dif, 0), greatest(-v_dif, 0));
    SELECT m.id INTO v_mov FROM public.movimentos_bancarios m
     WHERE m.tenant_id = v_tenant AND m.titulo_id = p_titulo_id AND m.origem IN ('PAGAR', 'RECEBER')
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id)
     ORDER BY m.created_at DESC LIMIT 1;

    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', titulo_tipo = v_tipo, titulo_id = p_titulo_id, movimento_id = v_mov, resolvido_em = now()
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'tipo', v_tipo, 'diferenca', v_dif);
END $function$;
revoke all on function public.financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean) to authenticated, service_role;

-- financeiro_desfazer_linha(p_linha_id uuid)  [logica]  md5 vivo 52f3072a62c82f72d511d126d1da0632
CREATE OR REPLACE FUNCTION public.financeiro_desfazer_linha(p_linha_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_t      record;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR l.status = 'PENDENTE' THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou ainda pendente.' USING ERRCODE = '22023';
    END IF;

    IF l.status = 'CONCILIADA' AND l.titulo_id IS NOT NULL THEN
        PERFORM public.financeiro_estornar_baixa(l.titulo_tipo, l.titulo_id, 'Conciliação desfeita');
        IF l.titulo_criado THEN
            -- o título só existia por causa desta linha: não deixa lançamento órfão em aberto
            IF l.titulo_tipo = 'PAGAR' THEN
                DELETE FROM public.contas_pagar WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            ELSE
                DELETE FROM public.contas_receber WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            END IF;
        END IF;
    ELSIF l.status = 'CONCILIADA' THEN
        -- PCT-17b: lançamento conciliado com vários títulos: estorna a baixa de cada um
        FOR v_t IN SELECT titulo_tipo, titulo_id FROM public.extrato_linha_titulos WHERE linha_id = p_linha_id AND tenant_id = v_tenant LOOP
            PERFORM public.financeiro_estornar_baixa(v_t.titulo_tipo, v_t.titulo_id, 'Conciliação desfeita');
        END LOOP;
        DELETE FROM public.extrato_linha_titulos WHERE linha_id = p_linha_id AND tenant_id = v_tenant;
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'PENDENTE', titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false, movimento_id = NULL,
           observacao = NULL, resolvido_em = NULL
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('desfeita', true);
END $function$;
revoke all on function public.financeiro_desfazer_linha(p_linha_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_desfazer_linha(p_linha_id uuid) to authenticated, service_role;

-- financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text, p_data_estorno date)  [logica]  md5 vivo 99f4678919d07f79591574ad313beba6
CREATE OR REPLACE FUNCTION public.financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text, p_data_estorno date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    m        record;
    n        int := 0;
    v_data_mov date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(zzc.fazenda_id) FROM public.movimentos_bancarios zzm JOIN public.contas_bancarias zzc ON zzc.id = zzm.conta_bancaria_id WHERE zzm.transferencia_id = p_transferencia_id;

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar transferências.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (
        SELECT conta_bancaria_id FROM public.movimentos_bancarios WHERE transferencia_id = p_transferencia_id AND tenant_id = v_tenant)
        ORDER BY id FOR UPDATE;
    PERFORM set_config('app.fin_saldo', '1', true);
    FOR m IN SELECT * FROM public.movimentos_bancarios mv
              WHERE mv.tenant_id = v_tenant AND mv.transferencia_id = p_transferencia_id AND mv.origem = 'TRANSFERENCIA'
                AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id) LOOP
        -- FIN-16: hoje, ou a data da transferência original (erro de lançamento) se o mês dela estiver aberto
        v_data_mov := v_hoje;
        IF p_data_estorno IS NOT NULL AND p_data_estorno <> v_hoje THEN
            IF p_data_estorno <> m.data THEN
                RAISE EXCEPTION 'Data do estorno inválida: use hoje ou a data da transferência original (%).', to_char(m.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
            END IF;
            v_data_mov := p_data_estorno;
            PERFORM public.fn_periodo_contabil_exigir(v_tenant,
                (SELECT cb.fazenda_id FROM public.contas_bancarias cb WHERE cb.id = m.conta_bancaria_id), v_data_mov);
        END IF;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, estorno_de, transferencia_id)
        VALUES (v_tenant, m.conta_bancaria_id, v_data_mov, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de transferência — ' || btrim(p_motivo), 300), 'ESTORNO', m.id, p_transferencia_id);
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        n := n + 1;
    END LOOP;
    PERFORM set_config('app.fin_saldo', '', true);
    IF n = 0 THEN
        RAISE EXCEPTION 'Transferência não encontrada ou já estornada.' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object('estornada', true, 'movimentos', n);
END $function$;
revoke all on function public.financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text, p_data_estorno date) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text, p_data_estorno date) to authenticated, service_role;

-- financeiro_extrato_confronto(p_conta_id uuid)  [logica]  md5 vivo 8d02116ab55f3e818a61d7b0e14a2280
CREATE OR REPLACE FUNCTION public.financeiro_extrato_confronto(p_conta_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    s        public.extrato_saldos%ROWTYPE;
    v_atual  numeric;
    v_pos    numeric;
    v_sis    numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a conciliação.' USING ERRCODE = '42501';
    END IF;
    SELECT saldo_atual INTO v_atual FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    SELECT * INTO s FROM public.extrato_saldos WHERE conta_bancaria_id = p_conta_id AND tenant_id = v_tenant ORDER BY data DESC LIMIT 1;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    SELECT coalesce(sum(CASE WHEN m.tipo = 'CREDITO' THEN m.valor ELSE -m.valor END), 0) INTO v_pos
      FROM public.movimentos_bancarios m
     WHERE m.conta_bancaria_id = p_conta_id AND m.tenant_id = v_tenant AND m.data > s.data;
    v_sis := round(v_atual - v_pos, 2);
    RETURN jsonb_build_object('data', s.data, 'saldo_extrato', s.saldo, 'saldo_sistema', v_sis, 'diferenca', round(s.saldo - v_sis, 2));
END $function$;
revoke all on function public.financeiro_extrato_confronto(p_conta_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_extrato_confronto(p_conta_id uuid) to authenticated, service_role;

-- financeiro_extrato_saldo_gravar(p_conta_id uuid, p_data date, p_saldo numeric, p_arquivo text)  [logica]  md5 vivo 7bdd1d31b98b199a6cf51d353b2254d2
CREATE OR REPLACE FUNCTION public.financeiro_extrato_saldo_gravar(p_conta_id uuid, p_data date, p_saldo numeric, p_arquivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode importar extrato.' USING ERRCODE = '42501';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Conta bancária não encontrada.' USING ERRCODE = '22023';
    END IF;
    IF p_data IS NULL OR p_saldo IS NULL OR p_data > (now() AT TIME ZONE 'America/Sao_Paulo')::date + 1 THEN
        RAISE EXCEPTION 'Saldo ou data do extrato inválidos.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.extrato_saldos (tenant_id, conta_bancaria_id, data, saldo, arquivo)
    VALUES (v_tenant, p_conta_id, p_data, round(p_saldo, 2), left(p_arquivo, 200))
    ON CONFLICT (conta_bancaria_id, data) DO UPDATE SET saldo = EXCLUDED.saldo, arquivo = EXCLUDED.arquivo, created_at = now();
END $function$;
revoke all on function public.financeiro_extrato_saldo_gravar(p_conta_id uuid, p_data date, p_saldo numeric, p_arquivo text) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_extrato_saldo_gravar(p_conta_id uuid, p_data date, p_saldo numeric, p_arquivo text) to authenticated, service_role;

-- financeiro_ignorar_linha(p_linha_id uuid, p_motivo text)  [logica]  md5 vivo 93e08fefff0b195c686222a142414446
CREATE OR REPLACE FUNCTION public.financeiro_ignorar_linha(p_linha_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 3 THEN
        RAISE EXCEPTION 'Informe o motivo (ex.: transferência entre contas minhas).' USING ERRCODE = '22023';
    END IF;
    UPDATE public.extrato_linhas SET status = 'IGNORADA', observacao = left(btrim(p_motivo), 200), resolvido_em = now()
     WHERE id = p_linha_id AND tenant_id = v_tenant AND status = 'PENDENTE';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou já tratado.' USING ERRCODE = '22023';
    END IF;
END $function$;
revoke all on function public.financeiro_ignorar_linha(p_linha_id uuid, p_motivo text) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_ignorar_linha(p_linha_id uuid, p_motivo text) to authenticated, service_role;

-- financeiro_importar_extrato(p_conta_id uuid, p_arquivo text, p_linhas jsonb)  [logica]  md5 vivo 28fb076a32eeb13680ed9738ce258123
CREATE OR REPLACE FUNCTION public.financeiro_importar_extrato(p_conta_id uuid, p_arquivo text, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_total  int;
    v_ins    int;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta_id));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode importar extrato.' USING ERRCODE = '42501';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Escolha a conta bancária do extrato.' USING ERRCODE = '22023';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'O arquivo não tem lançamentos.' USING ERRCODE = '22023';
    END IF;
    v_total := jsonb_array_length(p_linhas);
    IF v_total > 3000 THEN
        RAISE EXCEPTION 'Importe no máximo 3000 lançamentos por arquivo (este tem %).', v_total USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo)
    SELECT v_tenant, p_conta_id, l.data, left(btrim(COALESCE(NULLIF(l.descricao, ''), 'Sem descrição')), 300),
           round(l.valor, 2), btrim(l.chave), left(p_arquivo, 200)
      FROM jsonb_to_recordset(p_linhas) AS l(data date, descricao text, valor numeric, chave text)
     WHERE l.data IS NOT NULL AND l.data BETWEEN DATE '2000-01-01' AND v_hoje + 1
       AND l.valor IS NOT NULL AND round(l.valor, 2) <> 0
       AND COALESCE(btrim(l.chave), '') <> ''
    ON CONFLICT (conta_bancaria_id, chave) DO NOTHING;
    GET DIAGNOSTICS v_ins = ROW_COUNT;

    RETURN jsonb_build_object('lidas', v_total, 'inseridas', v_ins, 'ja_importadas_ou_invalidas', v_total - v_ins);
END $function$;
revoke all on function public.financeiro_importar_extrato(p_conta_id uuid, p_arquivo text, p_linhas jsonb) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_importar_extrato(p_conta_id uuid, p_arquivo text, p_linhas jsonb) to authenticated, service_role;

-- financeiro_transferir(p_origem uuid, p_destino uuid, p_valor numeric, p_data date, p_descricao text)  [logica]  md5 vivo 120a332c7f2c039cffcd922f120b78aa
CREATE OR REPLACE FUNCTION public.financeiro_transferir(p_origem uuid, p_destino uuid, p_valor numeric, p_data date, p_descricao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_id     uuid := gen_random_uuid();
    o        record;
    d        record;
    v_txt    text := left(btrim(COALESCE(p_descricao, '')), 150);
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_origem)); PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_destino));

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode transferir entre contas.' USING ERRCODE = '42501';
    END IF;
    IF p_origem IS NULL OR p_destino IS NULL OR p_origem = p_destino THEN
        RAISE EXCEPTION 'Escolha duas contas diferentes.' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'Informe um valor maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje OR v_data < DATE '2000-01-01' THEN
        RAISE EXCEPTION 'A data da transferência não pode ser futura.' USING ERRCODE = '22023';
    END IF;
    -- trava as duas contas sempre na mesma ordem (sem impasse entre transferências opostas)
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (p_origem, p_destino) AND tenant_id = v_tenant ORDER BY id FOR UPDATE;
    SELECT * INTO o FROM public.contas_bancarias WHERE id = p_origem AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta de origem não encontrada.' USING ERRCODE = '23503'; END IF;
    SELECT * INTO d FROM public.contas_bancarias WHERE id = p_destino AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta de destino não encontrada.' USING ERRCODE = '23503'; END IF;

    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, transferencia_id)
    VALUES (v_tenant, p_origem, v_data, 'DEBITO', v_valor,
            left('Transferência para ' || COALESCE(d.descricao, d.banco) || COALESCE(' — ' || NULLIF(v_txt, ''), ''), 300), 'TRANSFERENCIA', v_id);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, transferencia_id)
    VALUES (v_tenant, p_destino, v_data, 'CREDITO', v_valor,
            left('Transferência de ' || COALESCE(o.descricao, o.banco) || COALESCE(' — ' || NULLIF(v_txt, ''), ''), 300), 'TRANSFERENCIA', v_id);
    UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual - v_valor, 2) WHERE id = p_origem;
    UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = p_destino;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('transferencia_id', v_id, 'valor', v_valor);
END $function$;
revoke all on function public.financeiro_transferir(p_origem uuid, p_destino uuid, p_valor numeric, p_data date, p_descricao text) from public, anon, authenticated, service_role;
grant execute on function public.financeiro_transferir(p_origem uuid, p_destino uuid, p_valor numeric, p_data date, p_descricao text) to authenticated, service_role;

-- fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)  [logica]  md5 vivo 7e0a440c580ce6d591995f4b5c47d50e
CREATE OR REPLACE FUNCTION public.fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date)
 RETURNS TABLE(custo_medio numeric, tem_historico boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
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
BEGIN /*pct05-fazenda*/ IF p_deposito_id IS NOT NULL THEN PERFORM auth_helpers.exige_deposito(p_deposito_id); END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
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
           AND ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR EXISTS (SELECT 1 FROM public.depositos dz WHERE dz.id = m.deposito_id AND auth_helpers.pode_fazenda(dz.fazenda_id)))
           AND (p_deposito_id IS NOT NULL OR NOT public.fn_deposito_de_terceiros(m.deposito_id))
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
                IF v_qtd <= 0 THEN
                    -- PCT-34: saldo anterior zerado ou negativo (mesma regra do rebuild_kardex_fn): a média recomeça pela entrada
                    IF v_nova > 0 THEN
                        v_cm := COALESCE(r.custo_unitario, 0);
                    END IF;
                ELSIF v_nova > 0 THEN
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
revoke all on function public.fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date) from public, anon, authenticated, service_role;
grant execute on function public.fn_custo_medio_em_info(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_data date) to authenticated, service_role;

-- gerar_conta_pagar_ocorrencia(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text, p_documento text)  [logica]  md5 vivo 49a2bf0d5bfcaf52e96a3916ef9a1a20
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_ocorrencia(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text DEFAULT NULL::text, p_documento text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_o record;
    v_nome text;
    v_fazenda uuid;
    v_conta uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzq.fazenda_id FROM public.frota_ocorrencias zzo JOIN public.maquinas zzq ON zzq.id = zzo.maquina_id WHERE zzo.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar da frota.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;
    SELECT o.* INTO v_o FROM public.frota_ocorrencias o WHERE o.id = p_id AND o.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ocorrência não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(v_o.valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o valor da ocorrência antes de gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT m.nome, m.fazenda_id INTO v_nome, v_fazenda FROM public.maquinas m WHERE m.id = v_o.maquina_id;
    v_conta := public.fn_frota_titulo_grava(
        v_o.conta_pagar_id, p_tenant_id, v_fazenda, p_fornecedor_id,
        left(initcap(lower(v_o.tipo)) || ' — ' || COALESCE(v_nome, 'frota'), 200),
        v_o.valor, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Multas e Sinistros de Frota'),
        'Frota: ' || COALESCE(v_nome, 'frota'), NULLIF(btrim(COALESCE(p_documento, '')), ''), v_o.data);
    UPDATE public.frota_ocorrencias SET fornecedor_id = p_fornecedor_id, conta_pagar_id = v_conta WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(v_o.valor, 2));
END;
$function$;
revoke all on function public.gerar_conta_pagar_ocorrencia(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text, p_documento text) from public, anon, authenticated, service_role;
grant execute on function public.gerar_conta_pagar_ocorrencia(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text, p_documento text) to authenticated, service_role;

-- get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid, p_rendimento_pct numeric, p_preco_arroba numeric, p_custo_fixo_dia numeric, p_lote_id uuid)  [logica]  md5 vivo b57eb4f1a61550898f39b15a1da519e5
CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_pfixo NUMERIC;
    v_sem BOOLEAN;
    v_result JSONB;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_pfixo := public.fn_pecuaria_parametro(v_auth_tenant, 'custoFixoCabDia', 0, 1000, 0);
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), v_pfixo, 0);
    v_sem := public.fn_pecuaria_parametro(v_auth_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    WITH custo AS (
        -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id
          FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               (l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365)) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - a.created_at::date), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          LEFT JOIN public.lotes l ON l.id = a.lote_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, (peso * v_rend / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
          FROM public.fn_resultado_lotes_calc(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   p_fazenda_id) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM base), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round((CASE WHEN v_sem THEN ps ELSE pc END + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round((pc + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round((ps + ex) / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'cabeca_dias',       (SELECT round(cd, 0) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round((pc + ex) / cd, 2) END FROM rl),
        'animais_engorda',   (SELECT COUNT(*) FROM base WHERE engorda),
        'custo_fixo_cab_dia', v_fixo,
        'custos_extra_lotes', (SELECT round(ex, 2) FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid, p_rendimento_pct numeric, p_preco_arroba numeric, p_custo_fixo_dia numeric, p_lote_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid, p_rendimento_pct numeric, p_preco_arroba numeric, p_custo_fixo_dia numeric, p_lote_id uuid) to authenticated, service_role;

-- get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid)  [logica]  md5 vivo 99e52ff440afc44f9f4eb259ddfdd883
CREATE OR REPLACE FUNCTION public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de pastagem.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH pastos_ativos AS (
      SELECT p.id, p.area, p.status, p.capacidade_ua
      FROM public.pastos p
      WHERE p.tenant_id = v_auth_tenant
        AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        AND p.deleted_at IS NULL
    ),
    animais_ativos AS (
      SELECT a.pasto_id,
             CASE WHEN COALESCE(a.peso_atual, 0) > 0 THEN a.peso_atual / 450.0
                  ELSE COALESCE(
                    (SELECT AVG(r.peso_atual) / 450.0 FROM public.animais r
                      WHERE r.tenant_id = v_auth_tenant AND r.deleted_at IS NULL AND COALESCE(r.peso_atual, 0) > 0
                        AND r.categoria IS NOT DISTINCT FROM a.categoria),
                    CASE WHEN a.categoria ILIKE 'bezerr%' THEN 0.3
                         WHEN a.categoria ILIKE 'garrote%' OR a.categoria ILIKE 'novilh%' THEN 0.6
                         WHEN a.categoria ILIKE 'touro%' THEN 1.25
                         ELSE 1.0 END) END AS ua,
             (COALESCE(a.peso_atual, 0) <= 0) AS sem_peso
      FROM public.animais a
      WHERE a.tenant_id = v_auth_tenant
        AND a.deleted_at IS NULL
        AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
        AND a.pasto_id IN (SELECT id FROM pastos_ativos)
    )
    SELECT jsonb_build_object(
      'pastos_total',    (SELECT COUNT(*) FROM pastos_ativos),
      'area_total',      COALESCE((SELECT SUM(area) FROM pastos_ativos), 0),
      'ua_total',        COALESCE((SELECT SUM(ua) FROM animais_ativos), 0),
      'cabecas_total',   (SELECT COUNT(*) FROM animais_ativos),
      'animais_sem_peso', (SELECT COUNT(*) FROM animais_ativos WHERE sem_peso),
      'media_lotacao',   COALESCE((SELECT SUM(ua) FROM animais_ativos)
                                  / NULLIF((SELECT SUM(area) FROM pastos_ativos WHERE area > 0), 0), 0),
      'capacidade_total', COALESCE((SELECT SUM(area * COALESCE(NULLIF(capacidade_ua, 0), 1.0)) FROM pastos_ativos), 0),
      'pastos_descanso', (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'resting'),
      'pastos_reforma',  (SELECT COUNT(*) FROM pastos_ativos WHERE status = 'em_reforma')
    ) INTO v_result;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.get_paddock_lotation_summary(p_tenant_id uuid, p_fazenda_id uuid) to authenticated, service_role;

-- registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb)  [logica]  md5 vivo b325edc3bdea4d787e99461e6d76a6e5
CREATE OR REPLACE FUNCTION public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid;
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_rom           record;
    v_status_final  text;
    v_vivos         integer;
    v_peso_emb      numeric;
    v_todos_peso    boolean;
    v_base          text;
    v_data          date;
    v_venc          date;
    v_preco         numeric;
    v_carcaca       numeric;
    v_peso_vivo     numeric;
    v_bruto         numeric;
    v_bonus         numeric;
    v_desc          numeric;
    v_funrural      numeric;
    v_funrural_pct  numeric;
    v_liquido       numeric;
    v_rend          numeric;
    v_arrobas       numeric;
    v_obs           text;
    v_titulo        record;
    v_cliente       uuid;
    v_categoria     uuid;
    v_descricao     text;
    v_dif           numeric;
    v_ajuste        uuid;
    v_titulo_novo   boolean := false;
    -- PCT-18 (ROM-04 / VIVO-09)
    v_ajustes       jsonb;
    v_g_bonus       numeric;
    v_g_desc        numeric;
    v_own_bonus     numeric := 0;
    v_own_desc      numeric := 0;
    v_calc          jsonb := '[]'::jsonb;
    v_cat           record;
    v_n_cat         int;
    v_cab_inf       int;
    v_motivo_div    text;
    v_funrural_base numeric;
    v_base_cfg      text;
    v_base_esperada numeric;
    v_n_ani         int;
    r               record;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar o acerto de romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_acerto IS NULL OR jsonb_typeof(p_acerto) <> 'object' THEN
        RAISE EXCEPTION 'Informe os dados do acerto.';
    END IF;

    SELECT * INTO v_rom
      FROM romaneios
     WHERE id = p_id AND tenant_id = v_auth_tenant
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_rom.status IS DISTINCT FROM 'Concluído' THEN
        RAISE EXCEPTION 'O acerto só pode ser lançado depois da chegada (romaneio Concluído). Status atual: %.', coalesce(v_rom.status, '—');
    END IF;
    IF v_rom.tipo_destino IS NULL OR v_rom.tipo_destino NOT IN ('ABATE', 'VENDA') THEN
        RAISE EXCEPTION 'Só romaneios de abate ou venda têm acerto (transferência entre fazendas não gera receita).';
    END IF;
    v_status_final := CASE v_rom.tipo_destino WHEN 'VENDA' THEN 'VENDIDO' ELSE 'ABATIDO' END;

    -- Animais que chegaram vivos (os mortos no transporte ficaram como MORTO) e o peso de embarque.
    SELECT count(*), coalesce(sum(coalesce(ra.peso_embarque, 0)), 0), coalesce(bool_and(coalesce(ra.peso_embarque, 0) > 0), false)
      INTO v_vivos, v_peso_emb, v_todos_peso
      FROM animais a
      LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_vivos = 0 THEN
        RAISE EXCEPTION 'Este romaneio não tem animais % para acertar.', lower(v_status_final);
    END IF;

    -- ── Dados informados ─────────────────────────────────────────────────────
    v_base := upper(btrim(coalesce(p_acerto->>'base', '')));
    IF v_base NOT IN ('CARCACA', 'PESO_VIVO', 'CABECA', 'VALOR', 'CATEGORIA', 'ANIMAL') THEN
        RAISE EXCEPTION 'Forma de apuração inválida. Use carcaça do lote, por categoria, por animal, peso vivo, por cabeça ou valor fechado.';
    END IF;

    v_data := coalesce(nullif(p_acerto->>'data_acerto', '')::date, v_hoje);
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data do acerto não pode ser futura.';
    END IF;
    IF v_rom.data_chegada IS NOT NULL AND v_data < v_rom.data_chegada THEN
        RAISE EXCEPTION 'A data do acerto não pode ser anterior à chegada (%).', to_char(v_rom.data_chegada, 'DD/MM/YYYY');
    END IF;

    v_venc := nullif(p_acerto->>'data_vencimento', '')::date;
    IF v_venc IS NOT NULL AND v_rom.data IS NOT NULL AND v_venc < v_rom.data THEN
        RAISE EXCEPTION 'O vencimento não pode ser anterior ao embarque (%).', to_char(v_rom.data, 'DD/MM/YYYY');
    END IF;

    v_preco        := nullif(p_acerto->>'preco', '')::numeric;
    v_carcaca      := nullif(p_acerto->>'peso_carcaca_kg', '')::numeric;
    v_peso_vivo    := nullif(p_acerto->>'peso_vivo_kg', '')::numeric;
    v_bonus        := coalesce(nullif(p_acerto->>'bonificacoes', '')::numeric, 0);
    v_desc         := coalesce(nullif(p_acerto->>'descontos', '')::numeric, 0);
    v_funrural     := coalesce(nullif(p_acerto->>'funrural', '')::numeric, 0);
    v_funrural_pct := nullif(p_acerto->>'funrural_pct', '')::numeric;
    v_obs          := nullif(btrim(coalesce(p_acerto->>'observacao', '')), '');

    IF v_bonus < 0 OR v_desc < 0 OR v_funrural < 0 THEN
        RAISE EXCEPTION 'Bonificações, descontos e Funrural não podem ser negativos.';
    END IF;
    IF v_funrural_pct IS NOT NULL AND (v_funrural_pct < 0 OR v_funrural_pct > 10) THEN
        RAISE EXCEPTION 'Percentual de Funrural/Senar inválido (0 a 10%%).';
    END IF;
    IF v_obs IS NOT NULL AND char_length(v_obs) > 500 THEN
        RAISE EXCEPTION 'A observação do acerto deve ter no máximo 500 caracteres.';
    END IF;
    -- PCT-18 (ROM-04): bonificações e descontos em linhas nomeadas; quando vierem, a soma delas vale no lugar dos totais.
    v_ajustes := p_acerto->'ajustes';
    IF v_ajustes IS NOT NULL AND jsonb_typeof(v_ajustes) = 'array' AND jsonb_array_length(v_ajustes) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric)
                    WHERE upper(coalesce(j.tipo, '')) NOT IN ('BONIFICACAO', 'DESCONTO')
                       OR coalesce(j.valor, 0) <= 0 OR nullif(btrim(coalesce(j.descricao, '')), '') IS NULL) THEN
            RAISE EXCEPTION 'Cada bonificação ou desconto precisa de descrição e valor maior que zero.';
        END IF;
        SELECT coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'BONIFICACAO'), 0),
               coalesce(sum(j.valor) FILTER (WHERE upper(j.tipo) = 'DESCONTO'), 0)
          INTO v_bonus, v_desc
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        v_ajustes := NULL;
    END IF;
    v_g_bonus := v_bonus;
    v_g_desc  := v_desc;
    v_funrural_base := nullif(p_acerto->>'funrural_base', '')::numeric;
    v_cab_inf := nullif(p_acerto->>'cabecas_abatidas', '')::int;
    v_motivo_div := nullif(btrim(coalesce(p_acerto->>'divergencia_motivo', '')), '');


    -- ── Valor bruto conforme a forma de apuração ─────────────────────────────
    IF v_base = 'CARCACA' THEN
        IF coalesce(v_carcaca, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de carcaça total do lote (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço da arroba no acerto.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_bruto   := round(v_arrobas * v_preco, 2);
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'Rendimento de % %% fora do plausível (35 a 70%%): peso de carcaça % kg para % kg embarcados. Informe o peso de carcaça TOTAL do lote, em kg.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
    ELSIF v_base = 'PESO_VIVO' THEN
        IF coalesce(v_peso_vivo, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso vivo total de balança (kg).';
        END IF;
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por kg vivo.';
        END IF;
        IF v_peso_vivo > 1500 * v_vivos THEN
            RAISE EXCEPTION 'Peso vivo de % kg é incompatível com % animal(is).', round(v_peso_vivo), v_vivos;
        END IF;
        v_arrobas := v_peso_vivo / 30;
        v_bruto   := round(v_peso_vivo * v_preco, 2);
        v_carcaca := NULL;
    ELSIF v_base = 'CABECA' THEN
        IF coalesce(v_preco, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o preço por cabeça.';
        END IF;
        v_bruto     := round(v_preco * v_vivos, 2);
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    ELSIF v_base = 'CATEGORIA' THEN
        IF p_acerto->'categorias' IS NULL OR jsonb_typeof(p_acerto->'categorias') <> 'array'
           OR jsonb_array_length(p_acerto->'categorias') = 0 THEN
            RAISE EXCEPTION 'Informe ao menos uma categoria no acerto (cabeças, kg de carcaça e preço da arroba).';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_n_cat := 0; v_cab_inf := 0;
        FOR v_cat IN SELECT btrim(c.categoria) AS categoria, c.cabecas, c.peso_carcaca_kg, c.preco_arroba
                       FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric)
        LOOP
            IF coalesce(v_cat.categoria, '') = '' OR coalesce(v_cat.cabecas, 0) <= 0
               OR coalesce(v_cat.peso_carcaca_kg, 0) <= 0 OR coalesce(v_cat.preco_arroba, 0) <= 0 THEN
                RAISE EXCEPTION 'Cada categoria precisa de nome, cabeças, kg de carcaça e preço da arroba maiores que zero.';
            END IF;
            v_bruto   := v_bruto + round(v_cat.peso_carcaca_kg / 15 * v_cat.preco_arroba, 2);
            v_carcaca := v_carcaca + v_cat.peso_carcaca_kg;
            v_cab_inf := v_cab_inf + v_cat.cabecas;
            v_n_cat   := v_n_cat + 1;
        END LOOP;
        IF (SELECT count(DISTINCT lower(btrim(c.categoria))) FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)) <> v_n_cat THEN
            RAISE EXCEPTION 'Há categoria repetida no acerto.';
        END IF;
        -- toda categoria do acerto existe entre os animais do romaneio e vice-versa
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                                         AND a.status = v_status_final
                                         AND lower(btrim(coalesce(a.categoria, 'Sem categoria'))) = lower(btrim(c.categoria)))) THEN
            RAISE EXCEPTION 'Há categoria no acerto que não existe entre os animais deste romaneio.';
        END IF;
        IF EXISTS (SELECT 1 FROM animais a
                    WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                      AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text)
                                       WHERE lower(btrim(c.categoria)) = lower(btrim(coalesce(a.categoria, 'Sem categoria'))))) THEN
            RAISE EXCEPTION 'Há animal de categoria que ficou fora do acerto. Inclua todas as categorias do romaneio.';
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);   -- preço médio da arroba
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
            IF v_rend < 35 OR v_rend > 70 THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: rendimento de % %% fora do plausível (35 a 70%%): % kg de carcaça para % kg embarcados.',
                    replace(v_rend::text, '.', ','), round(v_carcaca), round(v_peso_emb);
            END IF;
        END IF;
        v_peso_vivo := NULL;
        -- valor de cada animal = parte do valor da sua categoria, pelo peso de embarque
        SELECT coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'bruto', x.bruto, 'preco', x.preco)), '[]'::jsonb) INTO v_calc
          FROM (
            SELECT an.id, cats.preco,
                   round(cats.valor * CASE WHEN tot.sp > 0 THEN an.peso / tot.sp ELSE 1.0 / tot.n END, 2) AS bruto
              FROM (SELECT a.id, lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, coalesce(ra.peso_embarque, 0) AS peso
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final) an
              JOIN (SELECT lower(btrim(c.categoria)) AS cat, c.preco_arroba AS preco,
                           round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2) AS valor
                      FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, peso_carcaca_kg numeric, preco_arroba numeric)) cats
                ON cats.cat = an.cat
              JOIN (SELECT lower(btrim(coalesce(a.categoria, 'Sem categoria'))) AS cat, count(*) AS n, sum(coalesce(ra.peso_embarque, 0)) AS sp
                      FROM animais a LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
                     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
                     GROUP BY 1) tot
                ON tot.cat = an.cat
          ) x;
    ELSIF v_base = 'ANIMAL' THEN
        IF p_acerto->'animais' IS NULL OR jsonb_typeof(p_acerto->'animais') <> 'array' THEN
            RAISE EXCEPTION 'Informe o peso de carcaça de cada animal.';
        END IF;
        SELECT count(*), count(DISTINCT j.animal_id) INTO v_n_ani, v_n_cat
          FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid);
        IF v_n_ani <> v_n_cat THEN
            RAISE EXCEPTION 'Há animal repetido na lista do acerto.';
        END IF;
        IF v_n_ani <> v_vivos THEN
            RAISE EXCEPTION 'A lista do acerto tem % animal(is), mas o romaneio tem % para acertar. Informe todos.', v_n_ani, v_vivos;
        END IF;
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid)
                    WHERE NOT EXISTS (SELECT 1 FROM animais a WHERE a.id = j.animal_id AND a.romaneio_id = p_id
                                         AND a.tenant_id = v_auth_tenant AND a.status = v_status_final)) THEN
            RAISE EXCEPTION 'Há animal na lista do acerto que não pertence a este romaneio.';
        END IF;
        v_bruto := 0; v_carcaca := 0; v_own_bonus := 0; v_own_desc := 0;
        FOR r IN SELECT j.animal_id, j.peso_carcaca_kg AS kg, j.preco_arroba AS preco, coalesce(j.bonificacao, 0) AS bon,
                        coalesce(j.desconto, 0) AS des, coalesce(ra.peso_embarque, 0) AS pe, a.brinco,
                        jsonb_strip_nulls(jsonb_build_object('acabamento', nullif(btrim(coalesce(j.acabamento, '')), ''),
                                'denticao', nullif(btrim(coalesce(j.denticao, '')), ''),
                                'conformacao', nullif(btrim(coalesce(j.conformacao, '')), ''),
                                'observacao', nullif(btrim(coalesce(j.observacao, '')), ''))) AS classif
                   FROM jsonb_to_recordset(p_acerto->'animais') AS j(animal_id uuid, peso_carcaca_kg numeric, preco_arroba numeric,
                            acabamento text, denticao text, conformacao text, observacao text, bonificacao numeric, desconto numeric)
                   JOIN animais a ON a.id = j.animal_id
                   LEFT JOIN romaneios_animais ra ON ra.animal_id = j.animal_id AND ra.romaneio_id = p_id
        LOOP
            IF coalesce(r.kg, 0) <= 0 OR coalesce(r.preco, 0) <= 0 OR r.bon < 0 OR r.des < 0 THEN
                RAISE EXCEPTION 'O animal % precisa de peso de carcaça e preço da arroba maiores que zero (bonificação e desconto não podem ser negativos).', r.brinco;
            END IF;
            IF r.pe > 0 AND (r.kg / r.pe * 100 < 35 OR r.kg / r.pe * 100 > 70) THEN
                RAISE EXCEPTION 'RENDIMENTO_PLAUSIVEL: animal %: % kg de carcaça para % kg embarcados dá % %% (aceito de 35 a 70%%).',
                    r.brinco, r.kg, r.pe, replace(round(r.kg / r.pe * 100, 1)::text, '.', ',');
            END IF;
            v_bruto     := v_bruto + round(r.kg / 15 * r.preco, 2);
            v_carcaca   := v_carcaca + r.kg;
            v_own_bonus := v_own_bonus + r.bon;
            v_own_desc  := v_own_desc + r.des;
            v_calc := v_calc || jsonb_build_object('id', r.animal_id, 'bruto', round(r.kg / 15 * r.preco, 2), 'preco', r.preco,
                        'kg', r.kg, 'bon', r.bon, 'des', r.des,
                        'rend', CASE WHEN r.pe > 0 THEN round(r.kg / r.pe * 100, 2) END, 'classif', r.classif);
        END LOOP;
        IF nullif(p_acerto->>'peso_carcaca_kg', '') IS NOT NULL
           AND abs((p_acerto->>'peso_carcaca_kg')::numeric - v_carcaca) > 0.5 THEN
            RAISE EXCEPTION 'CARCACA_SOMA: a soma dos animais (% kg) não bate com o peso de carcaça total informado (% kg).',
                v_carcaca, (p_acerto->>'peso_carcaca_kg')::numeric;
        END IF;
        v_arrobas := v_carcaca / 15;
        v_preco   := round(v_bruto / v_arrobas, 2);
        v_bonus   := v_bonus + v_own_bonus;
        v_desc    := v_desc + v_own_desc;
        v_cab_inf := v_n_ani;
        IF v_peso_emb > 0 AND v_todos_peso THEN
            v_rend := round(v_carcaca / v_peso_emb * 100, 2);
        END IF;
        v_peso_vivo := NULL;
    ELSE
        v_bruto := nullif(p_acerto->>'valor_bruto', '')::numeric;
        IF coalesce(v_bruto, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o valor bruto do acerto.';
        END IF;
        v_bruto     := round(v_bruto, 2);
        v_preco     := NULL;
        v_carcaca   := NULL;
        v_peso_vivo := NULL;
    END IF;

    v_bonus    := round(v_bonus, 2);
    v_desc     := round(v_desc, 2);
    v_funrural := round(v_funrural, 2);
    v_liquido  := v_bruto + v_bonus - v_desc - v_funrural;
    IF v_liquido <= 0 THEN
        RAISE EXCEPTION 'O valor líquido do acerto precisa ser maior que zero (bruto % + bonificações % - descontos % - Funrural %).',
            v_bruto, v_bonus, v_desc, v_funrural;
    END IF;

    -- PCT-18 (ROM-04): divergência entre cabeças que chegaram e cabeças abatidas/informadas pelo frigorífico
    IF v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN
        IF v_motivo_div IS NULL OR char_length(v_motivo_div) < 5 THEN
            RAISE EXCEPTION 'DIVERGENCIA_CABECAS: o frigorífico informou % cabeça(s), mas % chegaram vivas. Explique a diferença (mínimo 5 letras).',
                v_cab_inf, v_vivos;
        END IF;
    ELSE
        v_motivo_div := NULL;
    END IF;

    -- PCT-18 (VIVO-09): base do Funrural/Senar explícita e conforme a Configuração fiscal
    IF v_funrural_base IS NOT NULL THEN
        SELECT c.funrural_venda_base INTO v_base_cfg FROM public.tenant_config_fiscal c WHERE c.tenant_id = v_auth_tenant;
        v_base_cfg := coalesce(v_base_cfg, 'BRUTO_BONIF');
        v_base_esperada := v_bruto
            + CASE WHEN v_base_cfg IN ('BRUTO_BONIF', 'BRUTO_BONIF_DESC') THEN v_bonus ELSE 0 END
            - CASE WHEN v_base_cfg = 'BRUTO_BONIF_DESC' THEN v_desc ELSE 0 END;
        IF abs(v_funrural_base - v_base_esperada) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: a base do Funrural informada (R$ %) não é a da Configuração fiscal (R$ %).',
                v_funrural_base, round(v_base_esperada, 2);
        END IF;
        IF v_funrural_pct IS NOT NULL AND abs(v_funrural - round(v_funrural_base * v_funrural_pct / 100, 2)) > 0.02 THEN
            RAISE EXCEPTION 'FUNRURAL_BASE: o Funrural (R$ %) não confere com % %% sobre a base de R$ %.',
                v_funrural, v_funrural_pct, v_funrural_base;
        END IF;
    END IF;

    -- ── Conta a receber ──────────────────────────────────────────────────────
    v_descricao := 'Venda de animais - Romaneio ' || coalesce(v_rom.codigo, left(p_id::text, 8))
        || ' (' || CASE v_rom.tipo_destino WHEN 'ABATE' THEN 'abate' ELSE 'venda' END
        || ') - ' || coalesce(nullif(btrim(v_rom.comprador), ''), 'comprador não informado')
        || ' - ' || v_vivos || ' cab. (acerto de ' || to_char(v_data, 'DD/MM/YYYY') || ')';

    SELECT * INTO v_titulo
      FROM contas_receber
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant
     ORDER BY created_at
     LIMIT 1
       FOR UPDATE;

    IF FOUND THEN
        IF upper(coalesce(v_titulo.status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'A conta a receber deste romaneio já foi baixada (status %). Estorne o recebimento no Financeiro antes de lançar ou refazer o acerto.',
                coalesce(v_titulo.status, '—');
        END IF;
        UPDATE contas_receber
           SET valor_total     = v_liquido,
               data_vencimento = coalesce(v_venc, data_vencimento),
               descricao       = v_descricao
         WHERE id = v_titulo.id;
        v_venc := coalesce(v_venc, v_titulo.data_vencimento);
    ELSE
        -- Romaneio concluído sem valor estimado (ou com o título apagado): o acerto cria o título.
        SELECT pa.id INTO v_cliente
          FROM parceiros pa
         WHERE pa.tenant_id = v_auth_tenant
           AND (
                 (nullif(regexp_replace(coalesce(v_rom.comprador_cnpj, ''), '\D', '', 'g'), '') IS NOT NULL
                  AND regexp_replace(coalesce(pa.cnpj_cpf, ''), '\D', '', 'g')
                      = regexp_replace(v_rom.comprador_cnpj, '\D', '', 'g'))
              OR lower(btrim(pa.nome)) = lower(btrim(coalesce(v_rom.comprador, '')))
           )
         ORDER BY pa.is_customer DESC NULLS LAST, pa.created_at
         LIMIT 1;

        SELECT c.id INTO v_categoria
          FROM categorias_sistema c
         WHERE c.tenant_id = v_auth_tenant AND c.modulo = 'financeiro'
           AND lower(c.nome) IN ('venda de animais', 'receita operacional')
         ORDER BY (lower(c.nome) = 'venda de animais') DESC
         LIMIT 1;

        v_venc := coalesce(v_venc, v_data + 30);
        INSERT INTO contas_receber (
            tenant_id, fazenda_id, cliente_id, descricao, valor_total,
            data_vencimento, status, categoria_id, romaneio_id
        ) VALUES (
            v_auth_tenant, v_rom.fazenda_id, v_cliente, v_descricao, v_liquido,
            v_venc, 'PENDENTE', v_categoria, p_id
        );
        v_titulo_novo := true;
    END IF;

    -- PCT-15: lote, emissão, documento e parcela do título (também quando o acerto criou o título).
    PERFORM public.fn_romaneio_vincula_lote(p_id);

    -- ── Valor de venda por animal ────────────────────────────────────────────
    -- Proporcional ao peso de embarque (animal mais pesado vale mais). Venda por cabeça, ou
    -- romaneio antigo sem peso por animal, divide igualmente.
IF v_base IN ('CATEGORIA', 'ANIMAL') THEN
        -- PCT-18 (ROM-04): cada animal vale o seu bruto (categoria ou carcaça individual) + a parte dos ajustes gerais.
        UPDATE animais a
           SET valor_venda = round(c.bruto * (v_bruto + v_g_bonus - v_g_desc - v_funrural) / v_bruto, 2)
                             + coalesce(c.bon, 0) - coalesce(c.des, 0)
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, bon numeric, des numeric)
         WHERE a.id = c.id AND a.tenant_id = v_auth_tenant;
    ELSE
    WITH base AS (
        SELECT a.id, coalesce(ra.peso_embarque, 0) AS peso
          FROM animais a
          LEFT JOIN romaneios_animais ra ON ra.animal_id = a.id AND ra.romaneio_id = p_id
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
    )
    UPDATE animais a
       SET valor_venda = CASE
               WHEN v_base <> 'CABECA' AND v_todos_peso AND v_peso_emb > 0
                    THEN round(v_liquido * b.peso / v_peso_emb, 2)
               ELSE round(v_liquido / v_vivos, 2)
           END
      FROM base b
     WHERE a.id = b.id;
    END IF;

    -- Centavos do arredondamento vão para um animal (o de maior valor): a soma fecha com o título.
    SELECT v_liquido - coalesce(sum(a.valor_venda), 0) INTO v_dif
      FROM animais a
     WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final;
    IF v_dif <> 0 THEN
        SELECT a.id INTO v_ajuste
          FROM animais a
         WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant AND a.status = v_status_final
         ORDER BY a.valor_venda DESC, a.id
         LIMIT 1;
        UPDATE animais SET valor_venda = valor_venda + v_dif WHERE id = v_ajuste;
    END IF;

    -- PCT-18 (ROM-04): detalhe por animal, por categoria e as linhas de bonificação/desconto
    UPDATE romaneios_animais SET peso_carcaca_kg = NULL, rendimento_pct = NULL, preco_arroba = NULL, valor_bruto = NULL,
           bonificacao = NULL, desconto = NULL, classificacao = NULL
     WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        UPDATE romaneios_animais ra SET valor_bruto = c.bruto, preco_arroba = c.preco
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    ELSIF v_base = 'ANIMAL' THEN
        UPDATE romaneios_animais ra
           SET peso_carcaca_kg = c.kg, rendimento_pct = c.rend, preco_arroba = c.preco, valor_bruto = c.bruto,
               bonificacao = nullif(c.bon, 0), desconto = nullif(c.des, 0), classificacao = c.classif
          FROM jsonb_to_recordset(v_calc) AS c(id uuid, bruto numeric, preco numeric, kg numeric, bon numeric, des numeric, rend numeric, classif jsonb)
         WHERE ra.animal_id = c.id AND ra.romaneio_id = p_id AND ra.tenant_id = v_auth_tenant;
    END IF;
    DELETE FROM romaneio_acerto_categorias WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    DELETE FROM romaneio_acerto_ajustes WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
    IF v_base = 'CATEGORIA' THEN
        INSERT INTO romaneio_acerto_categorias (tenant_id, romaneio_id, categoria, cabecas, peso_carcaca_kg, preco_arroba, valor)
        SELECT v_auth_tenant, p_id, btrim(c.categoria), c.cabecas, c.peso_carcaca_kg, c.preco_arroba,
               round(c.peso_carcaca_kg / 15 * c.preco_arroba, 2)
          FROM jsonb_to_recordset(p_acerto->'categorias') AS c(categoria text, cabecas int, peso_carcaca_kg numeric, preco_arroba numeric);
    END IF;
    IF v_ajustes IS NOT NULL THEN
        INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor)
        SELECT v_auth_tenant, p_id, upper(j.tipo), btrim(j.descricao), round(j.valor, 2)
          FROM jsonb_to_recordset(v_ajustes) AS j(tipo text, descricao text, valor numeric);
    ELSE
        IF v_g_bonus > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'BONIFICACAO', 'Bonificações', v_g_bonus);
        END IF;
        IF v_g_desc > 0 THEN
            INSERT INTO romaneio_acerto_ajustes (tenant_id, romaneio_id, tipo, descricao, valor) VALUES (v_auth_tenant, p_id, 'DESCONTO', 'Descontos', v_g_desc);
        END IF;
    END IF;

    -- ── Romaneio ─────────────────────────────────────────────────────────────
    UPDATE romaneios
       SET acerto_data         = v_data,
           acerto_base         = v_base,
           peso_carcaca_kg     = v_carcaca,
           peso_vivo_acerto_kg = v_peso_vivo,
           rendimento_real_pct = v_rend,
           preco_acerto        = v_preco,
           valor_bruto         = v_bruto,
           valor_bonificacoes  = v_bonus,
           valor_descontos     = v_desc,
           funrural_pct        = v_funrural_pct,
           valor_funrural      = v_funrural,
           valor_liquido       = v_liquido,
           funrural_base       = v_funrural_base,
           cabecas_abatidas    = v_cab_inf,
           divergencia_cabecas = CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END,
           divergencia_motivo  = v_motivo_div,
           acerto_vencimento   = v_venc,
           acerto_observacao   = v_obs,
           acerto_por          = auth.uid(),
           acerto_em           = now()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    RETURN jsonb_build_object(
        'valor_bruto', v_bruto,
        'valor_liquido', v_liquido,
        'valor_estimado', v_rom.valor_estimado,
        'arrobas', round(coalesce(v_arrobas, 0), 2),
        'rendimento_real_pct', v_rend,
        'animais', v_vivos,
        'vencimento', v_venc,
        'titulo_criado', v_titulo_novo,
        'base', v_base,
        'divergencia_cabecas', CASE WHEN v_cab_inf IS NOT NULL AND v_cab_inf <> v_vivos THEN v_cab_inf - v_vivos END
    );
END;
$function$;
revoke all on function public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb) from public, anon, authenticated, service_role;
grant execute on function public.registrar_acerto_romaneio(p_id uuid, p_tenant_id uuid, p_acerto jsonb) to authenticated, service_role;

-- registrar_nota_saida(p_nota jsonb, p_itens jsonb, p_titulos jsonb)  [logica]  md5 vivo c3e3aa6548ca3128fd8f8741db61f4f7
CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
    v_cat     uuid;
    v_grupo   uuid := gen_random_uuid();
    v_q       numeric;
    v_u       text;
    v_pr      numeric;
    v_base    text;
    v_desc    text;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR (v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar notas de saída.' USING ERRCODE = '42501';
    END IF;
    -- Sem a RLS, tudo que vem no payload precisa ser do tenant da sessão.
    IF v_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = v_fazenda AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.parceiros c WHERE c.id = (p_nota->>'cliente_id')::uuid AND c.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Cliente inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
                WHERE (nullif(i->>'produto_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = (i->>'produto_id')::uuid AND pr.tenant_id = v_tenant))
                   OR (nullif(i->>'deposito_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.depositos dp WHERE dp.id = (i->>'deposito_id')::uuid AND dp.tenant_id = v_tenant))) THEN
        RAISE EXCEPTION 'Produto ou depósito inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;

    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > public.fn_hoje()), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    IF v_total_titulos > 0 AND v_romaneio IS NULL THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, public.fn_hoje()),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio;

        -- PCT-26 (VEN-01): a nota do romaneio grava UM item na unidade em que o acerto foi fechado
        -- (@ de carcaça, kg vivo ou cabeça): é dele que o contrato tira o volume entregue.
        -- Fica fora do bloco BEGIN..EXCEPTION do pedido, para não sumir junto com ele.
        SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
        SELECT h.quantidade, h.unidade, h.base_peso, h.preco_unitario, h.descricao
          INTO v_q, v_u, v_base, v_pr, v_desc
          FROM public.fn_romaneio_item_nota(v_romaneio, (p_nota->>'valor_total')::numeric) h;
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, quantidade,
                                              unidade, base_peso, preco_unitario, desconto, despesa_adicional, total)
        VALUES (v_tenant, v_id, NULL, NULL, v_desc, v_q, v_u, v_base, v_pr, 0, 0, (p_nota->>'valor_total')::numeric);

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_pedido IS NULL THEN
            BEGIN
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, public.fn_hoje()), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido: o mesmo da nota (unidade em que o acerto foi fechado).
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                VALUES (v_tenant, v_pedido, v_desc, v_q, v_u, v_pr, 0, (p_nota->>'valor_total')::numeric);
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, public.fn_hoje()), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        -- PCT-16 (FIN-08): categoria de receita ligada à categoria do produto de maior valor; sem ela, Receita Operacional.
        SELECT COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) INTO v_cat
          FROM public.notas_saida_itens i
          JOIN public.produtos pr ON pr.id = i.produto_id
          LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
          LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
         WHERE i.nota_id = v_id ORDER BY i.total DESC, i.id LIMIT 1;
        -- a mesma ligação serve à compra: aqui só vale se for categoria de receita
        IF v_cat IS NULL OR NOT EXISTS (SELECT 1 FROM public.categorias_sistema x
                                         WHERE x.id = v_cat AND x.tenant_id = v_tenant AND x.tipo_financeiro = 'RECEITA') THEN
            v_cat := public.fn_categoria_financeira(v_tenant, 'Receita Operacional', '#10b981');
        END IF;

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento,
                categoria_id, data_emissao, documento, parcela_num, parcela_total, grupo_parcelas)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto'),
               v_cat, COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()),
               v_num || COALESCE('/' || nullif(btrim(p_nota->>'serie'), ''), ''), x.ord::int,
               jsonb_array_length(p_titulos), v_grupo
          FROM jsonb_array_elements(p_titulos) WITH ORDINALITY AS x(t, ord);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok);
END
$function$;
revoke all on function public.registrar_nota_saida(p_nota jsonb, p_itens jsonb, p_titulos jsonb) from public, anon, authenticated, service_role;
grant execute on function public.registrar_nota_saida(p_nota jsonb, p_itens jsonb, p_titulos jsonb) to authenticated, service_role;

-- relatorio_extrato_conta(p_conta uuid, p_inicio date, p_fim date)  [logica]  md5 vivo 32cc4f2c3223802a5f43cc2e9a654655
CREATE OR REPLACE FUNCTION public.relatorio_extrato_conta(p_conta uuid, p_inicio date, p_fim date)
 RETURNS TABLE(r_conta text, r_seq bigint, r_data date, r_linha text, r_descricao text, r_origem text, r_credito numeric, r_debito numeric, r_saldo numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo(); v_hoje date := public.fn_hoje_tenant();
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.contas_bancarias zzc WHERE zzc.id = p_conta));

    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 1100 THEN
        RAISE EXCEPTION 'Informe o período (até 3 anos).' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
    WITH contas AS (
        SELECT c.id AS cid, trim(COALESCE(c.banco, '') || ' ' || COALESCE(c.descricao, '')) AS nome, c.saldo_atual AS cadastro
          FROM public.contas_bancarias c
         WHERE c.tenant_id = v_t AND (p_conta IS NULL OR c.id = p_conta)
    ), ab AS (
        SELECT c.cid, COALESCE(sum(CASE m.tipo WHEN 'CREDITO' THEN m.valor ELSE -m.valor END), 0) AS saldo
          FROM contas c LEFT JOIN public.movimentos_bancarios m
            ON m.conta_bancaria_id = c.cid AND m.tenant_id = v_t AND m.data < p_inicio
         GROUP BY c.cid
    ), mv AS (
        SELECT c.cid, m.data AS d, m.descricao AS descr, m.origem AS orig, m.tipo, m.valor,
               row_number() OVER (PARTITION BY c.cid ORDER BY m.data, m.created_at, m.id) AS seq,
               sum(CASE m.tipo WHEN 'CREDITO' THEN m.valor ELSE -m.valor END)
                   OVER (PARTITION BY c.cid ORDER BY m.data, m.created_at, m.id) AS acum
          FROM contas c JOIN public.movimentos_bancarios m ON m.conta_bancaria_id = c.cid AND m.tenant_id = v_t
         WHERE m.data BETWEEN p_inicio AND p_fim
    ), tot AS (
        SELECT mv.cid, COALESCE(sum(CASE WHEN mv.tipo = 'CREDITO' THEN mv.valor END), 0) AS cr,
               COALESCE(sum(CASE WHEN mv.tipo = 'DEBITO' THEN mv.valor END), 0) AS db, max(mv.seq) AS n
          FROM mv GROUP BY mv.cid
    )
    SELECT c.nome, 0::bigint, p_inicio, 'SALDO INICIAL'::text, NULL::text, NULL::text, NULL::numeric, NULL::numeric, ab.saldo
      FROM contas c JOIN ab ON ab.cid = c.cid
    UNION ALL
    SELECT c.nome, mv.seq, mv.d, 'MOVIMENTO', mv.descr, mv.orig,
           CASE WHEN mv.tipo = 'CREDITO' THEN mv.valor END, CASE WHEN mv.tipo = 'DEBITO' THEN mv.valor END, ab.saldo + mv.acum
      FROM mv JOIN contas c ON c.cid = mv.cid JOIN ab ON ab.cid = c.cid
    UNION ALL
    SELECT c.nome, COALESCE(t.n, 0) + 1, p_fim, 'SALDO FINAL', NULL, NULL,
           COALESCE(t.cr, 0), COALESCE(t.db, 0), ab.saldo + COALESCE(t.cr, 0) - COALESCE(t.db, 0)
      FROM contas c JOIN ab ON ab.cid = c.cid LEFT JOIN tot t ON t.cid = c.cid
    UNION ALL
    -- só quando o período vai até hoje: avisa se o saldo cadastrado na conta não bate com o extrato
    SELECT c.nome, COALESCE(t.n, 0) + 2, p_fim, 'CONFERÊNCIA',
           'O saldo cadastrado na conta (R$ ' || to_char(c.cadastro, 'FM999G999G990D00') || ') difere do extrato (R$ '
             || to_char(ab.saldo + COALESCE(t.cr, 0) - COALESCE(t.db, 0), 'FM999G999G990D00') || ').',
           NULL, NULL, NULL, c.cadastro
      FROM contas c JOIN ab ON ab.cid = c.cid LEFT JOIN tot t ON t.cid = c.cid
     WHERE p_fim >= v_hoje AND c.cadastro IS DISTINCT FROM (ab.saldo + COALESCE(t.cr, 0) - COALESCE(t.db, 0))
    ORDER BY 1, 2;
END
$function$;
revoke all on function public.relatorio_extrato_conta(p_conta uuid, p_inicio date, p_fim date) from public, anon, authenticated, service_role;
grant execute on function public.relatorio_extrato_conta(p_conta uuid, p_inicio date, p_fim date) to authenticated, service_role;

-- rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)  [logica]  md5 vivo 791c76a645e1aae2b03a3b28d0fefa2d
CREATE OR REPLACE FUNCTION public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_prods uuid[];
  v_contas uuid[];
  v_pref text;
  v_mesmo_forn int;
  v_mesmo_num int;
  v_p uuid;
  v_c numeric;
  v_res jsonb;
  v_estornos int := 0;
begin /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zze.fazenda_id FROM public.notas_entrada zze WHERE zze.id = p_nota_id));

  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'delete'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode excluir notas fiscais de entrada.';
  end if;

  select * into v_nota from notas_entrada
   where id = p_nota_id and tenant_id = p_tenant_id for update;
  if not found then
    raise exception 'Nota fiscal não encontrada.';
  end if;

  -- PCT-38/INT-30: a nota que nasceu de uma compra de animais não tem itens de estoque; apagá-la aqui deixaria a
  -- compra de pé sem a nota. A compra cancelada já desfez seus efeitos, então a nota dela pode sair.
  if exists (
    select 1 from lotes_compra l
     where l.tenant_id = p_tenant_id and l.nota_entrada_id = p_nota_id and upper(coalesce(l.status, '')) <> 'CANCELADO'
  ) then
    raise exception 'NOTA_DE_COMPRA_DE_ANIMAIS: esta nota foi gerada por uma compra de animais. Para desfazê-la, exclua (ou cancele) a compra em Bovinocultura > Compras.'
      using errcode = '22023';
  end if;

  select array_agg(distinct produto_id) into v_prods
    from notas_entrada_itens where nota_id = p_nota_id and produto_id is not null;

  -- Parcelas: pelo vínculo; notas antigas (sem vínculo) pelo texto da descrição, só quando o
  -- número não se repete para o mesmo fornecedor.
  v_pref := 'NF ' || v_nota.numero_nota || ' - Parcela';
  select count(*) into v_mesmo_forn from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.fornecedor_id is not distinct from v_nota.fornecedor_id
     and n2.numero_nota = v_nota.numero_nota;
  select array_agg(c.id) into v_contas from contas_pagar c
   where c.tenant_id = p_tenant_id
     and (
       c.nota_entrada_id = p_nota_id
       or (c.nota_entrada_id is null
           and c.fornecedor_id is not distinct from v_nota.fornecedor_id
           and left(c.descricao, length(v_pref)) = v_pref
           and v_mesmo_forn = 1)
     );

  if exists (
    select 1 from contas_pagar c where c.id = any(v_contas) and upper(coalesce(c.status, '')) = 'PAGO'
  ) then
    raise exception 'Não é possível excluir a nota: existem parcelas já pagas. Cancele o pagamento no financeiro primeiro.';
  end if;

  if exists (
    select 1 from adiantamentos_compensacoes c
     where c.tenant_id = p_tenant_id and c.titulo_tipo = 'PAGAR'
       and c.titulo_id = any(v_contas) and not c.estornada
  ) then
    raise exception 'NOTA_COM_COMPENSACAO: há adiantamento compensado nas parcelas desta nota. Estorne a compensação em Financeiro > Adiantamentos antes de excluir.'
      using errcode = '22023';
  end if;

  -- o estoque sai porque a nota está sendo excluída (INT-19)
  perform set_config('tauze.estorno_pelo_documento', '1', true);
  -- Estoque: contra-lançamento. Se já foi consumido, o servidor recusa e nada é excluído.
  v_res := estornar_movimentacoes_por_origem(
    p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota || ' #' || left(p_nota_id::text, 8), 'ENTRADA');
  v_estornos := coalesce((v_res->>'movimentacoes_estornadas')::int, 0);

  -- Formato antigo (sem o id na origem) só quando o número é único no tenant.
  select count(*) into v_mesmo_num from notas_entrada n2
   where n2.tenant_id = p_tenant_id and n2.numero_nota = v_nota.numero_nota;
  if v_mesmo_num <= 1 then
    v_res := estornar_movimentacoes_por_origem(
      p_tenant_id, 'Nota Fiscal ' || v_nota.numero_nota, 'ENTRADA');
    v_estornos := v_estornos + coalesce((v_res->>'movimentacoes_estornadas')::int, 0);
  end if;

  perform set_config('tauze.estorno_pelo_documento', '', true);

  delete from contas_pagar where id = any(v_contas) and tenant_id = p_tenant_id;
  delete from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;

  -- O pedido volta a "liberado" (sem notas) ou "recebido parcial", conforme o que restou.
  if v_nota.pedido_id is not null then
    perform public.fn_pedido_recalcula_status(p_tenant_id, v_nota.pedido_id);
  end if;

  -- "Custo da última compra" volta para a compra anterior (ou para o custo médio).
  foreach v_p in array coalesce(v_prods, '{}'::uuid[]) loop
    select i.custo_unitario_estoque into v_c
      from notas_entrada_itens i join notas_entrada n on n.id = i.nota_id
     where i.tenant_id = p_tenant_id and i.produto_id = v_p
     order by n.data_entrada desc nulls last, n.created_at desc
     limit 1;
    if v_c is null then
      select nullif(custo_medio, 0) into v_c from produtos where id = v_p and tenant_id = p_tenant_id;
    end if;
    if v_c is not null then
      update produtos set custo_ultima_compra = v_c, custo_padrao = v_c
       where id = v_p and tenant_id = p_tenant_id;
    end if;
  end loop;

  return jsonb_build_object(
    'success', true,
    'movimentacoes_estornadas', v_estornos,
    'parcelas_removidas', coalesce(array_length(v_contas, 1), 0)
  );
end;
$function$;
revoke all on function public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid) from public, anon, authenticated, service_role;
grant execute on function public.rpc_excluir_nota_entrada(p_tenant_id uuid, p_nota_id uuid) to authenticated, service_role;

