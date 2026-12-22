-- BOV-B-17 / BOV-B-18: dados nutricionais extras da dieta, parâmetros da nutrição e trato repetido
-- com motivo obrigatório (configurável por fazenda, desligado por padrão).

ALTER TABLE public.dietas ADD COLUMN IF NOT EXISTS nutricao jsonb;

CREATE TABLE IF NOT EXISTS public.nutricao_parametros (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  fazenda_id uuid REFERENCES public.fazendas(id) ON DELETE CASCADE,
  limites jsonb NOT NULL DEFAULT '{}'::jsonb,
  exigencias jsonb NOT NULL DEFAULT '[]'::jsonb,
  exigir_motivo_repetido boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT ux_nutricao_parametros UNIQUE NULLS NOT DISTINCT (tenant_id, fazenda_id)
);

ALTER TABLE public.nutricao_parametros ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.nutricao_parametros FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.nutricao_parametros TO authenticated;

DROP POLICY IF EXISTS nutricao_parametros_select ON public.nutricao_parametros;
CREATE POLICY nutricao_parametros_select ON public.nutricao_parametros FOR SELECT TO authenticated
  USING ((tenant_id = auth_helpers.get_auth_tenant()) OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS nutricao_parametros_insert ON public.nutricao_parametros;
CREATE POLICY nutricao_parametros_insert ON public.nutricao_parametros FOR INSERT TO authenticated
  WITH CHECK (auth_helpers.is_saas_admin() OR ((tenant_id = auth_helpers.get_auth_tenant()) AND fn_pode_modulo('bovinocultura_nutricao', 'write')));
DROP POLICY IF EXISTS nutricao_parametros_update ON public.nutricao_parametros;
CREATE POLICY nutricao_parametros_update ON public.nutricao_parametros FOR UPDATE TO authenticated
  USING (auth_helpers.is_saas_admin() OR ((tenant_id = auth_helpers.get_auth_tenant()) AND fn_pode_modulo('bovinocultura_nutricao', 'write'))) WITH CHECK (auth_helpers.is_saas_admin() OR ((tenant_id = auth_helpers.get_auth_tenant()) AND fn_pode_modulo('bovinocultura_nutricao', 'write')));
DROP POLICY IF EXISTS nutricao_parametros_delete ON public.nutricao_parametros;
CREATE POLICY nutricao_parametros_delete ON public.nutricao_parametros FOR DELETE TO authenticated
  USING (auth_helpers.is_saas_admin() OR ((tenant_id = auth_helpers.get_auth_tenant()) AND fn_pode_modulo('bovinocultura_nutricao', 'write')));
DROP POLICY IF EXISTS restricao_fazenda ON public.nutricao_parametros;
CREATE POLICY restricao_fazenda ON public.nutricao_parametros AS RESTRICTIVE FOR ALL TO authenticated
  USING ((fazenda_id IS NULL) OR ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL) OR (fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))) WITH CHECK ((fazenda_id IS NULL) OR ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL) OR (fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.nutricao_parametros;
CREATE POLICY suporte_restringe_super_admin ON public.nutricao_parametros AS RESTRICTIVE FOR ALL TO authenticated
  USING ((NOT (SELECT auth_helpers.is_saas_admin())) OR (tenant_id = (SELECT auth_helpers.get_auth_tenant())) OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))) WITH CHECK ((NOT (SELECT auth_helpers.is_saas_admin())) OR (tenant_id = (SELECT auth_helpers.get_auth_tenant())) OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])));
DROP POLICY IF EXISTS leitura_rebanho ON public.nutricao_parametros;
CREATE POLICY leitura_rebanho ON public.nutricao_parametros AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT fn_pode_ler_modulo_ou_tela('bovinocultura')));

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
    v_pv            NUMERIC;
    v_ms_dia        NUMERIC;
    v_pv_pct        NUMERIC;
    v_desvio        TEXT;
    v_exige_motivo  BOOLEAN;
    v_motivo_rep    TEXT;
    v_repetido      BOOLEAN;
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

    -- BOV-B-18: a regra da fazenda vale sobre a da empresa; sem parâmetro, só o aviso de sempre.
    SELECT np.exigir_motivo_repetido INTO v_exige_motivo
      FROM nutricao_parametros np
     WHERE np.tenant_id = v_auth_tenant AND (np.fazenda_id = p_fazenda_id OR np.fazenda_id IS NULL)
     ORDER BY np.fazenda_id NULLS LAST
     LIMIT 1;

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
        SELECT d.id, d.nome, d.tipo, d.status, d.data_vigencia, d.vigencia_bloqueante, d.ingredientes, d.percentual_ms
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

        v_repetido := FALSE;
        -- Mesmo trato do mesmo lote no mesmo dia: avisa; bloqueia sem motivo se a fazenda exigir (sal mineral junto com ração não conta).
        IF v_lote_id IS NOT NULL AND v_numero IS NOT NULL AND EXISTS (
            SELECT 1 FROM tratos t LEFT JOIN dietas d ON d.id = t.dieta_id
             WHERE t.tenant_id = v_auth_tenant AND t.lote_id = v_lote_id AND t.data = v_data AND t.numero_trato = v_numero
               AND (COALESCE(d.tipo, '') = 'Sal Mineral') = (COALESCE(v_dieta.tipo, '') = 'Sal Mineral')
        ) THEN
            v_avisos := v_avisos || jsonb_build_object('lote_id', v_lote_id, 'data', v_data, 'numero_trato', v_numero);
            v_repetido := TRUE;
        END IF;

        v_motivo_rep := NULLIF(left(btrim(item->>'motivo_repeticao'), 300), '');
        IF v_repetido AND COALESCE(v_exige_motivo, FALSE) AND v_motivo_rep IS NULL THEN
            RAISE EXCEPTION 'Trato repetido: o trato % de % já foi lançado para este lote. Informe o motivo para confirmar.',
                v_numero, to_char(v_data, 'DD/MM/YYYY');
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

        -- BOV-B-16: plausibilidade. Fora de ±30% do previsto, ou consumo de matéria seca do dia acima de 3,5% do
        -- peso vivo, só grava com confirmação ("confirmar_desvio": true), e o desvio fica registrado.
        v_desvio := NULL;
        IF v_previsto > 0 AND abs(v_total_kg - v_previsto) > 0.30 * v_previsto THEN
            v_desvio := format('fornecido %s kg x previsto %s kg', round(v_total_kg, 1), round(v_previsto, 1));
        END IF;
        SELECT avg(COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0))) INTO v_pv
          FROM animais a WHERE a.id = ANY (v_animal_ids);
        IF v_dieta.percentual_ms > 0 AND v_pv > 0 THEN
            SELECT COALESCE(sum(t.fornecido_kg * d.percentual_ms / 100.0 / NULLIF(t.cabecas, 0)), 0) INTO v_ms_dia
              FROM tratos t JOIN dietas d ON d.id = t.dieta_id
             WHERE t.tenant_id = v_auth_tenant AND t.data = v_data
               AND t.lote_id IS NOT DISTINCT FROM v_lote_id AND t.animal_id IS NOT DISTINCT FROM v_animal_id;
            v_ms_dia := v_ms_dia + v_total_kg * v_dieta.percentual_ms / 100.0 / v_num_animais;
            v_pv_pct := round(v_ms_dia / v_pv * 100, 1);
            IF v_pv_pct > 3.5 THEN
                v_desvio := concat_ws('; ', v_desvio, format('matéria seca do dia em %s%% do peso vivo (limite 3,5%%)', v_pv_pct));
            END IF;
        END IF;
        IF v_desvio IS NOT NULL AND COALESCE(item->>'confirmar_desvio', '') <> 'true' THEN
            RAISE EXCEPTION 'Trato fora do esperado: %. Confira a quantidade; se estiver certa, confirme o desvio.', v_desvio;
        END IF;

        IF v_repetido AND v_motivo_rep IS NOT NULL THEN
            v_desvio := concat_ws('; ', v_desvio, 'trato repetido: ' || v_motivo_rep);
        END IF;

        INSERT INTO tratos (
            id, tenant_id, fazenda_id, lote_id, animal_id, dieta_id, deposito_id, data, numero_trato, tratos_no_dia,
            horario, previsto_kg, fornecido_kg, cabecas, valor_total, observacao, desvio
        ) VALUES (
            v_trato_id, v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_dieta.id, v_deposito_id, v_data, v_numero, v_no_dia,
            v_horario, v_previsto, v_total_kg, v_num_animais, v_total_valor, NULLIF(btrim(item->>'observacoes'), ''), v_desvio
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
