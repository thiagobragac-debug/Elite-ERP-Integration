-- PCT-20g / REB-04 — trocar lote ou pasto do animal só pelas RPCs oficiais.
--
-- Hoje só há gatilhos AFTER de histórico (trg_animal_lote_historico, trg_animal_pasto_historico); um UPDATE direto
-- em animais.lote_id / pasto_id (tela antiga, SQL de manutenção, API) muda o lote ou o pasto e o histórico sai
-- "fora de ordem". Esta migration:
--   1. liga o sinal transação-local tauze.mover_animal (mesmo padrão de tauze.manter_custo e tauze.mover_lote_pasto)
--      no início das 12 funções que mudam animais.lote_id/pasto_id (definição VIVA + uma linha; segurança e search_path
--      intactos): assign_animals, conclude_romaneio, encerrar_ciclo_confinamento, estornar_conclusao_romaneio, estornar_movimentacao_lote, fn_mover_animais_pasto, iniciar_ciclo_confinamento, processar_lote_pendente, relocate_animals, rpc_baixar_animal, rpc_concluir_compra_animais, rpc_estornar_baixa;
--   2. só então cria o gatilho BEFORE UPDATE OF lote_id, pasto_id em animais, que recusa a troca sem o sinal
--      ("Para mudar o pasto/lote use Movimentar animais"). Não mexe nos gatilhos AFTER (nenhuma linha de histórico duplicada).
-- Quem chama por baixo das RPCs (mover_animais_de_pasto, mover_lote_de_pasto, relocate_animals_idem, registrar_desmama...)
-- passa pelas funções acima. INSERT não é afetado (compra, nascimento, importação).
-- Manutenção por SQL: antes do UPDATE, `SELECT set_config('tauze.mover_animal', '1', true);` na mesma transação.
-- GUARDA: cada função tem o md5 da definição de partida; qualquer divergência aborta a migration inteira.
-- ORDEM: vai DEPOIS de 20270419220000 (PCT-33), que também recria iniciar_ciclo_confinamento; a guarda dessa função é o md5 do
-- corpo que a 220000 deixa no banco (corpo do PCT-33 + a linha do sinal). As outras 11 partem da definição viva atual.
-- NUNCA aplicar com `supabase db push`.

DO $guarda$
DECLARE
    r record;
    v_md5 text;
    v_n int;
BEGIN
    FOR r IN SELECT * FROM (VALUES
        ('assign_animals', 'p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean', 'd07a1b56e84adb883eee9cfa8b2fc82e'),
        ('conclude_romaneio', 'p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb', '93385216832169b40c361a0195b30a8a'),
        ('encerrar_ciclo_confinamento', 'p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gta text, p_liberar_animais boolean', 'acde5236123d378207265a4a1d046ee7'),
        ('estornar_conclusao_romaneio', 'p_id uuid, p_tenant_id uuid, p_motivo text', '02a1794f6261aeb2efd8dcb5a33f8a09'),
        ('estornar_movimentacao_lote', 'p_historico_id uuid, p_motivo text, p_tenant_id uuid', '2eeba958855e2f721bc09429708e805e'),
        ('fn_mover_animais_pasto', 'p_tenant_id uuid, p_animal_ids uuid[], p_pasto_destino uuid, p_data date, p_motivo text', '36bd974437f7509fafeaff72a2bd0d62'),
        ('iniciar_ciclo_confinamento', 'p_tenant_id uuid, p_dados jsonb, p_remover_do_pasto boolean', '3f4b561f0a46f26fdc7f771a74841973'),
        ('processar_lote_pendente', 'p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean', '694549cc936b99f63648a6277dada2f3'),
        ('relocate_animals', 'p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean', '5dc8edffd214006c11a7a4de10c160bf'),
        ('rpc_baixar_animal', 'p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date, p_motivo text, p_causa text, p_peso_kg numeric, p_valor numeric, p_documento text', '53abb4914322c36dfdee60fbc97f73e1'),
        ('rpc_concluir_compra_animais', 'p_tenant_id uuid, p_lote_id uuid, p_data_chegada date, p_peso_chegada_kg numeric, p_pasto_id uuid, p_mortos uuid[], p_valor_final numeric', '904bddac98f334352b26ba30b3c3fcdb'),
        ('rpc_estornar_baixa', 'p_tenant_id uuid, p_animal_ids uuid[], p_motivo text', '83e4ab998c2f54a343b172b08bd7b9e6')
    ) AS t(nome, args, esperado) LOOP
        SELECT count(*), max(md5(pg_get_functiondef(p.oid))) INTO v_n, v_md5
          FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public' AND p.proname = r.nome
           AND pg_get_function_identity_arguments(p.oid) = r.args;
        IF v_n <> 1 OR v_md5 IS DISTINCT FROM r.esperado THEN
            RAISE EXCEPTION 'PCT-20g: a definição viva de %(%) mudou (md5 %, esperado %). Refazer a partir da definição viva.',
                r.nome, r.args, v_md5, r.esperado;
        END IF;
    END LOOP;
END
$guarda$;

-- assign_animals(p_animal_ids uuid[], p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean)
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
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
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

-- conclude_romaneio(p_id uuid, p_tipo_destino text, p_tenant_id uuid, p_chegada jsonb)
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
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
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

-- encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gta text, p_liberar_animais boolean)
CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gta text, p_liberar_animais boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
    v_f        jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, lote_id, data_inicio, status INTO v_ciclo
      FROM confinamento
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    IF v_ciclo.status = 'archived' THEN
        RAISE EXCEPTION 'Este curral não está mais ativo (já foi encerrado). Atualize a página.';
    END IF;

    IF p_data_fim IS NULL OR p_data_fim > v_hoje THEN
        RAISE EXCEPTION 'A data de saída não pode ser futura.';
    END IF;
    IF v_ciclo.data_inicio IS NOT NULL AND p_data_fim < v_ciclo.data_inicio THEN
        RAISE EXCEPTION 'A data de saída não pode ser anterior à entrada (%).', v_ciclo.data_inicio;
    END IF;
    IF p_peso_final IS NULL OR p_peso_final <= 0 OR p_peso_final > 1500 THEN
        RAISE EXCEPTION 'Peso médio de saída inválido (informe entre 1 e 1500 kg).';
    END IF;
    IF v_destino NOT IN ('ABATE', 'PASTO', 'VENDA', 'OUTRO') THEN
        RAISE EXCEPTION 'Destino inválido: %.', COALESCE(p_destino, '(vazio)');
    END IF;
    IF v_destino IN ('ABATE', 'VENDA') AND NULLIF(btrim(COALESCE(p_gta, '')), '') IS NULL THEN
        RAISE EXCEPTION 'A GTA é obrigatória para o destino selecionado.';
    END IF;

    -- Abate: animal em carência de abate na data de saída não pode sair (mesma regra do embarque).
    IF v_destino = 'ABATE' AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(DISTINCT a.id), max(c.liberacao) INTO v_bloq, v_lib
          FROM public.fn_animais_em_carencia_abate(v_tenant, p_data_fim) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE a.lote_id = v_ciclo.lote_id;
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Bloqueio sanitário: % animal(is) do lote estão em carência de abate (liberação em %). Aguarde a liberação ou escolha outro destino.',
                v_bloq, to_char(v_lib, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- Tudo calculado aqui: nenhum número vindo do navegador vale (CONF-01).
    v_f := public.fn_confinamento_fechamento(v_tenant, p_id, p_data_fim, p_peso_final);

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = (v_f->>'gmd_realizado')::numeric,
           dof_real = (v_f->>'dof_real')::int,
           arrobas_produzidas = (v_f->>'arrobas_produzidas')::numeric,
           custo_total_ciclo = (v_f->>'custo_total_ciclo')::numeric,
           cabecas_entrada = (v_f->>'cabecas_entrada')::int,
           cabecas_saida = (v_f->>'cabecas_saida')::int,
           mortes = (v_f->>'mortes')::int,
           mortalidade_pct = (v_f->>'mortalidade_pct')::numeric,
           animal_dias = (v_f->>'animal_dias')::numeric::int,
           custo_aquisicao = (v_f->>'custo_aquisicao')::numeric,
           custo_nutricao = (v_f->>'custo_nutricao')::numeric,
           custo_sanidade = (v_f->>'custo_sanidade')::numeric,
           custo_operacional = (v_f->>'custo_operacional')::numeric,
           custo_outros = (v_f->>'custo_outros')::numeric,
           gta = NULLIF(btrim(COALESCE(p_gta, '')), '')
     WHERE id = p_id;

    -- Recria/Pasto: só os animais VIVOS do lote saem do confinamento (vendido/morto/excluído ficam
    -- como estão). Abate e venda têm fluxo próprio (romaneio).
    IF v_destino = 'PASTO' AND COALESCE(p_liberar_animais, false) AND v_ciclo.lote_id IS NOT NULL THEN
        UPDATE animais SET lote_id = NULL
         WHERE tenant_id = v_tenant AND lote_id = v_ciclo.lote_id AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- Custo e margem só voltam para quem lê o Financeiro (a função é DEFINER).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_f := v_f - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_f || jsonb_build_object('success', true, 'animais_liberados', v_liberados);
END;
$function$;

-- estornar_conclusao_romaneio(p_id uuid, p_tenant_id uuid, p_motivo text)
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
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzr.fazenda_id FROM public.romaneios zzr WHERE zzr.id = p_id));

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

-- estornar_movimentacao_lote(p_historico_id uuid, p_motivo text, p_tenant_id uuid)
CREATE OR REPLACE FUNCTION public.estornar_movimentacao_lote(p_historico_id uuid, p_motivo text, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  h        public.historico_movimentacao_animal%ROWTYPE;
  a        public.animais%ROWTYPE;
  v_erro   text;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;
  IF btrim(coalesce(p_motivo, '')) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o motivo do estorno.');
  END IF;

  SELECT * INTO h FROM public.historico_movimentacao_animal
   WHERE id = p_historico_id AND tenant_id = p_tenant_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Movimentação não encontrada.');
  END IF;
  SELECT * INTO a FROM public.animais WHERE id = h.animal_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND OR a.deleted_at IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Animal não encontrado.');
  END IF;
  IF a.status NOT IN ('ATIVO', 'QUARENTENA') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Só se estorna movimentação de animal que está no rebanho.');
  END IF;
  IF h.lote_destino_id IS NULL OR h.lote_destino_id IS DISTINCT FROM a.lote_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'O animal não está mais no lote desta movimentação: só a última pode ser estornada.');
  END IF;
  IF EXISTS (SELECT 1 FROM public.historico_movimentacao_animal x
              WHERE x.animal_id = h.animal_id AND x.id <> h.id
                AND (x.data_movimentacao, x.created_at) > (h.data_movimentacao, h.created_at)) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Há movimentação mais recente deste animal: estorne a última primeiro.');
  END IF;
  IF h.requer_gta OR h.fazenda_origem_id IS DISTINCT FROM h.fazenda_id AND h.fazenda_origem_id IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Movimentação entre fazendas não se estorna aqui (use o romaneio).');
  END IF;
  IF h.lote_origem_id IS NOT NULL THEN
    v_erro := public.fn_lote_validar_entrada(h.lote_origem_id, p_tenant_id, ARRAY[a.id], a.status);
    IF v_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_erro);
    END IF;
  END IF;

  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  ) VALUES (
    a.id, h.lote_destino_id, h.lote_origem_id, now(), 'Estorno: ' || btrim(p_motivo),
    p_tenant_id, h.fazenda_origem_id, h.fazenda_id, false, false, auth.uid()
  );
  UPDATE public.animais SET lote_id = h.lote_origem_id, updated_at = now()
   WHERE id = a.id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('success', true, 'animal_id', a.id, 'lote_id', h.lote_origem_id);
END;
$function$;

-- fn_mover_animais_pasto(p_tenant_id uuid, p_animal_ids uuid[], p_pasto_destino uuid, p_data date, p_motivo text)
CREATE OR REPLACE FUNCTION public.fn_mover_animais_pasto(p_tenant_id uuid, p_animal_ids uuid[], p_pasto_destino uuid, p_data date, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_dest RECORD;
    v_res  jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    SELECT id, nome, fazenda_id, status INTO v_dest
      FROM public.pastos WHERE id = p_pasto_destino AND tenant_id = p_tenant_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pasto de destino não encontrado.';
    END IF;
    -- REB-17: pasto de outra fazenda não recebe o animal (troca de fazenda é só pelo romaneio).
    IF EXISTS (SELECT 1 FROM public.animais a
                WHERE a.id = ANY(p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                  AND a.fazenda_id IS NOT NULL AND v_dest.fazenda_id IS NOT NULL
                  AND a.fazenda_id <> v_dest.fazenda_id AND a.pasto_id IS DISTINCT FROM p_pasto_destino) THEN
        RAISE EXCEPTION 'FAZENDA_DIFERENTE: o pasto "%" é de outra fazenda. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência).', v_dest.nome;
    END IF;

    WITH antes AS (
        SELECT a.id, a.pasto_id FROM public.animais a
         WHERE a.id = ANY(p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
           AND a.pasto_id IS DISTINCT FROM p_pasto_destino
         FOR UPDATE),
    mov AS (
        UPDATE public.animais a SET pasto_id = p_pasto_destino, updated_at = now()
          FROM antes WHERE a.id = antes.id
        RETURNING a.id, antes.pasto_id AS origem),
    ins AS (
        INSERT INTO public.pasto_movimentacoes
            (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, data_saida, motivo, user_id)
        SELECT p_tenant_id, v_dest.fazenda_id, mov.id, mov.origem, p_pasto_destino, p_data, p_data, p_motivo, auth.uid()
          FROM mov
        RETURNING 1)
    SELECT jsonb_build_object(
               'movidos', count(*),
               'ids', COALESCE(jsonb_agg(mov.id), '[]'::jsonb),
               'origens', COALESCE(jsonb_agg(DISTINCT mov.origem) FILTER (WHERE mov.origem IS NOT NULL), '[]'::jsonb))
      INTO v_res FROM mov;

    -- Destino em descanso que recebeu animais volta a "Em pastejo" (só quem pode escrever em pastos).
    IF (v_res->>'movidos')::int > 0 AND v_dest.status = 'resting'
       AND (auth.uid() IS NULL OR public.fn_pode_modulo('bovinocultura_pastos', 'write')) THEN
        UPDATE public.pastos SET status = 'grazing' WHERE id = p_pasto_destino AND tenant_id = p_tenant_id;
    END IF;
    RETURN v_res;
END;
$function$;

-- iniciar_ciclo_confinamento(p_tenant_id uuid, p_dados jsonb, p_remover_do_pasto boolean)
CREATE OR REPLACE FUNCTION public.iniciar_ciclo_confinamento(p_tenant_id uuid, p_dados jsonb, p_remover_do_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_fazenda uuid := nullif(p_dados->>'fazenda_id', '')::uuid;
  v_lote uuid := nullif(p_dados->>'lote_id', '')::uuid;
  v_nome text := btrim(coalesce(p_dados->>'nome_curral', ''));
  v_inicio date := coalesce(nullif(p_dados->>'data_inicio', '')::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
  v_id uuid; v_movidos int := 0; v_outro text; v_curral uuid; v_plano jsonb := p_dados->'plano_dietas';
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar entrada no confinamento.' USING ERRCODE = '42501';
  END IF;
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
  END IF;
  IF v_fazenda IS NULL OR NOT EXISTS (SELECT 1 FROM fazendas f WHERE f.id = v_fazenda AND f.tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'Fazenda inválida para este cliente.';
  END IF;
  IF nullif(p_dados->>'curral_id', '') IS NOT NULL THEN
    -- curral cadastrado: o nome vem do cadastro
    SELECT k.id, k.nome INTO v_curral, v_nome FROM public.currais k
     WHERE k.id = (p_dados->>'curral_id')::uuid AND k.tenant_id = p_tenant_id AND k.fazenda_id = v_fazenda
       AND k.deleted_at IS NULL AND k.status = 'ativo';
    IF v_curral IS NULL THEN
      RAISE EXCEPTION 'Curral inválido ou inativo para esta fazenda.';
    END IF;
  ELSIF v_nome = '' THEN
    RAISE EXCEPTION 'Informe o nome do curral.';
  ELSE
    -- nome livre: acha o curral pelo nome ou cadastra um novo
    SELECT k.id INTO v_curral FROM public.currais k
     WHERE k.tenant_id = p_tenant_id AND k.fazenda_id = v_fazenda AND lower(btrim(k.nome)) = lower(v_nome) AND k.deleted_at IS NULL;
    IF v_curral IS NULL THEN
      INSERT INTO public.currais (tenant_id, fazenda_id, nome, capacidade)
      VALUES (p_tenant_id, v_fazenda, v_nome, nullif(p_dados->>'capacidade_animais', '')::int)
      RETURNING id INTO v_curral;
    END IF;
  END IF;
  IF v_plano IS NOT NULL AND jsonb_typeof(v_plano) = 'array' AND jsonb_array_length(v_plano) > 0 THEN
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_plano) AS x(dieta_id uuid, do_dia int, ate_dia int)
                WHERE x.dieta_id IS NULL OR x.do_dia IS NULL OR x.do_dia < 1 OR (x.ate_dia IS NOT NULL AND x.ate_dia < x.do_dia)
                   OR NOT EXISTS (SELECT 1 FROM public.dietas d WHERE d.id = x.dieta_id AND d.tenant_id = p_tenant_id)) THEN
      RAISE EXCEPTION 'Plano de dietas inválido: cada etapa precisa de dieta do cliente, dia inicial a partir de 1 e dia final não menor que o inicial.';
    END IF;
  END IF;
  IF v_lote IS NOT NULL AND NOT EXISTS (SELECT 1 FROM lotes l WHERE l.id = v_lote AND l.tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'Lote inválido para este cliente.';
  END IF;

  IF EXISTS (SELECT 1 FROM confinamento c WHERE c.tenant_id = p_tenant_id AND c.fazenda_id = v_fazenda
              AND lower(c.nome_curral) = lower(v_nome) AND c.status <> 'archived' AND c.deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Já existe um curral ativo com este nome nesta fazenda.';
  END IF;
  IF v_lote IS NOT NULL THEN
    SELECT c.nome_curral INTO v_outro FROM confinamento c
     WHERE c.tenant_id = p_tenant_id AND c.lote_id = v_lote AND c.status <> 'archived' AND c.deleted_at IS NULL LIMIT 1;
    IF v_outro IS NOT NULL THEN
      RAISE EXCEPTION 'Este lote já está confinado no curral "%".', v_outro;
    END IF;
  END IF;

  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, capacidade_animais, peso_entrada, dof_alvo, data_inicio,
                            lote_id, categoria, gmd_projetado, observacoes, especie_id, aptidao_id, curral_id, plano_dietas) VALUES (p_tenant_id, v_fazenda, v_nome,
          nullif(p_dados->>'capacidade_animais', '')::int, nullif(p_dados->>'peso_entrada', '')::numeric,
          nullif(p_dados->>'dof_alvo', '')::int, v_inicio, v_lote, nullif(p_dados->>'categoria', ''),
          nullif(p_dados->>'gmd_projetado', '')::numeric, nullif(btrim(coalesce(p_dados->>'observacoes', '')), ''),
          'bovino', 'corte', v_curral,
          CASE WHEN jsonb_typeof(v_plano) = 'array' AND jsonb_array_length(v_plano) > 0 THEN v_plano END)
  RETURNING id INTO v_id;

  IF v_lote IS NOT NULL AND p_remover_do_pasto THEN
    INSERT INTO pasto_movimentacoes (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_saida, motivo, user_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, NULL, v_inicio, 'Entrada em confinamento', auth.uid()
      FROM animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_id = v_lote AND a.deleted_at IS NULL
       AND a.status IN ('ATIVO', 'QUARENTENA') AND a.pasto_id IS NOT NULL;
    UPDATE animais a SET pasto_id = NULL
     WHERE a.tenant_id = p_tenant_id AND a.lote_id = v_lote AND a.deleted_at IS NULL
       AND a.status IN ('ATIVO', 'QUARENTENA') AND a.pasto_id IS NOT NULL;
    GET DIAGNOSTICS v_movidos = ROW_COUNT;
  END IF;

  RETURN jsonb_build_object('id', v_id, 'animais_removidos_do_pasto', v_movidos);
END
$function$;

-- processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean)
CREATE OR REPLACE FUNCTION public.processar_lote_pendente(p_lote_id uuid, p_animal_ids uuid[], p_peso_medio_entrada numeric, p_data_recebimento date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_fazenda_id uuid;
  v_elegiveis  uuid[];
  v_erro       text;
  v_activated  int := 0;
  v_pasto_lote        uuid;
  v_pasto_erro        text;
  v_pasto_mov         jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Selecione ao menos um animal.');
  END IF;
  IF p_data_recebimento IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe a data de recebimento.');
  END IF;
  IF p_peso_medio_entrada IS NOT NULL AND p_peso_medio_entrada <= 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Peso médio de entrada inválido.');
  END IF;

  -- Só animais ATIVOS, da empresa, ainda sem lote.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id IS NULL AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal válido: já estão em outro lote ou não estão ativos.');
  END IF;

  -- Lote precisa estar PENDENTE (aqui sim; reprocessar um lote ativo reiniciaria a data de início).
  v_erro := public.fn_lote_validar_entrada(p_lote_id, p_tenant_id, v_elegiveis, 'PENDENTE');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_fazenda_id
  FROM public.lotes WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  SELECT pasto_id INTO v_pasto_lote FROM public.lotes WHERE id = p_lote_id AND tenant_id = p_tenant_id;
  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_erro := public.fn_pasto_bloqueio(p_tenant_id, v_pasto_lote);
    IF v_pasto_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_pasto_erro);
    END IF;
  END IF;
  WITH vinculados AS (
    UPDATE public.animais
    SET lote_id    = p_lote_id,
        peso_atual = CASE WHEN peso_atual IS NULL OR peso_atual = 0
                          THEN p_peso_medio_entrada ELSE peso_atual END
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id IS NULL
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal
    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id,
     data_movimentacao, motivo, user_id)
  SELECT p_tenant_id, v_fazenda_id, id, NULL, p_lote_id,
         (p_data_recebimento::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         coalesce(auth.uid(), p_user_id)
  FROM vinculados;

  GET DIAGNOSTICS v_activated = ROW_COUNT;

  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    PERFORM public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_data_recebimento, p_motivo);
  END IF;

  UPDATE public.lotes
  SET status              = 'ATIVO',
      data_inicio         = p_data_recebimento,
      quantidade_recebida = v_activated,
      updated_at          = now()
  WHERE id = p_lote_id AND tenant_id = p_tenant_id;

  RETURN jsonb_build_object('success', true, 'activated', v_activated, 'lote_id', p_lote_id);

EXCEPTION WHEN OTHERS THEN
  RETURN jsonb_build_object('success', false, 'error', SQLERRM);
END;
$function$;

-- relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean, p_manter_pasto boolean)
CREATE OR REPLACE FUNCTION public.relocate_animals(p_animal_ids uuid[], p_source_lot_id uuid, p_target_lot_id uuid, p_date date, p_motivo text, p_tenant_id uuid, p_user_id uuid, p_gta_confirmada boolean DEFAULT false, p_manter_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_source_fazenda_id uuid;
  v_target_fazenda_id uuid;
  v_requer_gta        boolean := false;
  v_elegiveis         uuid[];
  v_erro              text;
  v_count             int;
  v_pasto_lote        uuid;
  v_pasto_erro        text;
  v_pasto_mov         jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_lotes', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre lotes.');
  END IF;

  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
  END IF;
  IF p_source_lot_id IS NULL OR p_target_lot_id IS NULL THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o lote de origem e o de destino.');
  END IF;
  IF p_source_lot_id = p_target_lot_id THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem e destino são iguais.');
  END IF;

  SELECT fazenda_id INTO v_source_fazenda_id
  FROM public.lotes WHERE id = p_source_lot_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Lote de origem não encontrado ou sem permissão.');
  END IF;

  -- Só animais ATIVOS que estão de fato no lote de origem.
  SELECT coalesce(array_agg(id), '{}') INTO v_elegiveis
  FROM public.animais
  WHERE id = ANY(p_animal_ids) AND tenant_id = p_tenant_id
    AND status = 'ATIVO' AND lote_id = p_source_lot_id AND deleted_at IS NULL;

  IF coalesce(array_length(v_elegiveis, 1), 0) = 0 THEN
    RETURN jsonb_build_object('success', false,
      'error', 'Nenhum animal ativo do lote de origem foi encontrado. Verifique a seleção.');
  END IF;

  v_erro := public.fn_lote_validar_entrada(p_target_lot_id, p_tenant_id, v_elegiveis, 'ATIVO');
  IF v_erro IS NOT NULL THEN
    RETURN jsonb_build_object('success', false, 'error', v_erro);
  END IF;

  SELECT fazenda_id INTO v_target_fazenda_id
  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;

  v_requer_gta := (v_source_fazenda_id IS DISTINCT FROM v_target_fazenda_id)
                  AND v_source_fazenda_id IS NOT NULL
                  AND v_target_fazenda_id IS NOT NULL;

  IF v_requer_gta THEN /*pct13-so-romaneio*/
    RETURN jsonb_build_object('success', false,
      'error', 'Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.',
      'requer_gta', true);
  END IF;

  SELECT pasto_id INTO v_pasto_lote FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;
  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_erro := public.fn_pasto_bloqueio(p_tenant_id, v_pasto_lote);
    IF v_pasto_erro IS NOT NULL THEN
      RETURN jsonb_build_object('success', false, 'error', v_pasto_erro);
    END IF;
  END IF;
  WITH movidos AS (
    UPDATE public.animais
    SET lote_id = p_target_lot_id, updated_at = now()
    WHERE id = ANY(v_elegiveis) AND tenant_id = p_tenant_id AND lote_id = p_source_lot_id
    RETURNING id
  )
  INSERT INTO public.historico_movimentacao_animal (
    animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo,
    tenant_id, fazenda_id, fazenda_origem_id, requer_gta, gta_confirmada, user_id
  )
  SELECT id, p_source_lot_id, p_target_lot_id, (p_date::text || ' 12:00:00-03:00')::timestamptz, p_motivo,
         p_tenant_id, v_target_fazenda_id, v_source_fazenda_id, v_requer_gta,
         coalesce(p_gta_confirmada, false), coalesce(auth.uid(), p_user_id)
  FROM movidos;

  GET DIAGNOSTICS v_count = ROW_COUNT;

  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN
    v_pasto_mov := public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_date, p_motivo);
  END IF;
  RETURN jsonb_build_object('success', true, 'transferred', v_count, 'requer_gta', v_requer_gta,
    'pasto_movidos', COALESCE((v_pasto_mov->>'movidos')::int, 0));
END;
$function$;

-- rpc_baixar_animal(p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date, p_motivo text, p_causa text, p_peso_kg numeric, p_valor numeric, p_documento text)
CREATE OR REPLACE FUNCTION public.rpc_baixar_animal(p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date, p_motivo text DEFAULT NULL::text, p_causa text DEFAULT NULL::text, p_peso_kg numeric DEFAULT NULL::numeric, p_valor numeric DEFAULT NULL::numeric, p_documento text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo    text := upper(btrim(coalesce(p_tipo, '')));
    v_status  text;
    v_n       int;
    v_achados int;
    v_fora    int;
    v_antes   int;
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_causa   text := nullif(btrim(coalesce(p_causa, '')), '');
    v_doc     text := nullif(btrim(coalesce(p_documento, '')), '');
    v_valor   numeric := p_valor;
    v_minima  date;
    v_brinco  text;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar baixa de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    v_status := CASE v_tipo
                  WHEN 'MORTE'          THEN 'MORTO'
                  WHEN 'ABATE_INTERNO'  THEN 'ABATIDO'
                  WHEN 'ROUBO_EXTRAVIO' THEN 'EXTRAVIADO'
                  WHEN 'DOACAO'         THEN 'VENDIDO'
                  ELSE NULL
                END;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Tipo de baixa inválido (use MORTE, ABATE_INTERNO, ROUBO_EXTRAVIO ou DOACAO). Descarte é uma marca no animal, não uma baixa.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Baixa limitada a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL THEN
        RAISE EXCEPTION 'Informe a data da baixa.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    -- Mortalidade sem causa não serve para análise sanitária nem para auditoria.
    IF v_tipo = 'MORTE' AND (v_causa IS NULL OR char_length(v_causa) < 3) THEN
        RAISE EXCEPTION 'Informe a causa da morte (ex.: timpanismo, picada de cobra, pneumonia, desconhecida).'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_peso_kg IS NOT NULL AND (p_peso_kg <= 0 OR p_peso_kg > 1500) THEN
        RAISE EXCEPTION 'Peso da baixa fora da faixa aceita (1 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;
    IF v_valor IS NOT NULL AND v_valor < 0 THEN
        RAISE EXCEPTION 'O valor da baixa não pode ser negativo.' USING ERRCODE = 'P0001';
    END IF;
    -- PCT-20f: indenização (morte/roubo/extravio) só se registra com o laudo ou B.O. que a sustenta.
    IF v_tipo IN ('MORTE', 'ROUBO_EXTRAVIO') AND v_valor > 0 AND (v_doc IS NULL OR char_length(v_doc) < 3) THEN
        RAISE EXCEPTION 'Indenização exige o nº do laudo ou B.O. (sem documento não há como reconhecer o ressarcimento).'
            USING ERRCODE = 'P0001';
    END IF;
    -- Abate para consumo é saída com peso (rancho de funcionários); doação não tem valor.
    IF v_tipo = 'ABATE_INTERNO' AND p_peso_kg IS NULL THEN
        RAISE EXCEPTION 'Informe o peso do animal abatido.' USING ERRCODE = 'P0001';
    END IF;
    IF v_tipo = 'DOACAO' THEN
        v_valor := 0;
    END IF;
    -- Em lote o peso e o valor valem por cabeça; uma baixa de vários animais com peso único não faz sentido.
    IF array_length(p_animal_ids, 1) > 1 AND (p_peso_kg IS NOT NULL OR v_doc IS NOT NULL) THEN
        IF (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x) > 1 THEN
            RAISE EXCEPTION 'Peso e documento são por animal: registre a baixa com esses campos animal por animal.'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Trava os animais e confere tenant/estado
    SELECT count(*) INTO v_achados
      FROM (SELECT a.id FROM public.animais a
             WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) selecionado(s) não podem receber baixa: já baixados, vendidos, abatidos ou em embarque/trânsito.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    -- Abate na fazenda para consumo respeita a carência de abate como qualquer outro abate.
    IF v_tipo = 'ABATE_INTERNO' THEN
        SELECT count(DISTINCT c.animal_id) INTO v_fora
          FROM public.fn_animais_em_carencia_abate(p_tenant_id, p_data) c
         WHERE c.animal_id = ANY (p_animal_ids);
        IF v_fora > 0 THEN
            RAISE EXCEPTION '% animal(is) estão em carência de abate (vacina/medicamento recente) e não podem ser abatidos para consumo em %.',
                v_fora, to_char(p_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    IF EXISTS (SELECT 1 FROM public.animais a
                WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
                  AND a.data_nascimento IS NOT NULL AND p_data < a.data_nascimento) THEN
        RAISE EXCEPTION 'A data da baixa é anterior ao nascimento de algum animal selecionado.'
            USING ERRCODE = 'P0001';
    END IF;

    -- A baixa não pode vir antes do último fato registrado do animal (entrada, pesagem, manejo, evento reprodutivo):
    -- brinco trocado e data errada são os erros mais comuns e deixam o histórico incoerente.
    SELECT x.brinco, x.ultima
      INTO v_brinco, v_minima
      FROM (
        SELECT a.brinco,
               greatest(
                 public.fn_data_entrada_animal(a.id),
                 (SELECT max(p.data_pesagem) FROM public.pesagens p
                   WHERE p.animal_id = a.id AND p.deleted_at IS NULL AND p.data_pesagem <= v_hoje),
                 (SELECT max(s.data_manejo) FROM public.sanidade s
                   WHERE s.animal_id = a.id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
                     AND s.data_manejo <= v_hoje),
                 (SELECT max(e.data_evento::date) FROM public.eventos_reprodutivos e
                   WHERE e.animal_id = a.id AND e.deleted_at IS NULL
                     AND coalesce(lower(e.status), 'completed') NOT IN ('cancelled', 'draft', 'scheduled', 'planned')
                     AND e.data_evento::date <= v_hoje)
               ) AS ultima
          FROM public.animais a
         WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id
      ) x
     WHERE x.ultima IS NOT NULL AND p_data < x.ultima
     ORDER BY x.ultima DESC
     LIMIT 1;
    IF v_minima IS NOT NULL THEN
        RAISE EXCEPTION 'A data da baixa (%) é anterior ao último registro do animal %: % (entrada, pesagem, manejo ou evento reprodutivo). Confira o brinco ou a data.',
            to_char(p_data, 'DD/MM/YYYY'), v_brinco, to_char(v_minima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- Histórico de movimentação (de onde o animal saiu), antes de limpar lote/pasto
    INSERT INTO public.historico_movimentacao_animal
        (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
         motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.lote_id, NULL,
           (p_data::timestamp AT TIME ZONE 'America/Sao_Paulo'),
           'BAIXA ' || v_tipo || coalesce(' — ' || v_motivo, ''),
           false, false, auth.uid(), a.fazenda_id
      FROM public.animais a
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;

    UPDATE public.animais a
       SET status          = v_status,
           baixa_pasto_id  = a.pasto_id,
           lote_id         = NULL,
           pasto_id        = NULL,
           baixa_data      = p_data,
           baixa_tipo      = v_tipo,
           baixa_motivo    = v_motivo,
           baixa_causa     = v_causa,
           baixa_peso_kg   = p_peso_kg,
           baixa_valor     = v_valor,
           baixa_documento = v_doc
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_antes = ROW_COUNT;

    -- Resumo da operação na auditoria (o trigger de animais já registra cada UPDATE)
    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'BAIXA', 'animais',
            'Baixa (' || v_tipo || ') de ' || v_antes || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
            jsonb_build_object('tipo', v_tipo, 'status', v_status, 'data', p_data, 'motivo', v_motivo,
                               'causa', v_causa, 'peso_kg', p_peso_kg, 'valor', v_valor, 'documento', v_doc,
                               'animais', to_jsonb(p_animal_ids)), now());

    RETURN jsonb_build_object('baixados', v_antes, 'status', v_status);
END;
$function$;

-- rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date, p_peso_chegada_kg numeric, p_pasto_id uuid, p_mortos uuid[], p_valor_final numeric)
CREATE OR REPLACE FUNCTION public.rpc_concluir_compra_animais(p_tenant_id uuid, p_lote_id uuid, p_data_chegada date DEFAULT NULL::date, p_peso_chegada_kg numeric DEFAULT NULL::numeric, p_pasto_id uuid DEFAULT NULL::uuid, p_mortos uuid[] DEFAULT NULL::uuid[], p_valor_final numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_status      text;
    v_exige       boolean;
    v_prev        date;
    v_data_compra date;
    v_peso_compra numeric;
    v_chegada     date;
    v_liberados   int := 0;
    v_n           int;
    v_base        numeric;
    v_quebra_pct  numeric := NULL;
    v_n_pes       int := 0;
    v_fator       numeric;
    -- mortes no transporte
    v_mortos      uuid[] := '{}';
    v_n_mortos    int := 0;
    v_ok          int;
    v_total       int;
    v_custo_total numeric;
    v_vivos       int;
    -- pasto
    v_pasto_faz   uuid;
    v_no_pasto    int := 0;
    -- PCT-18 (CPA-02): acerto pelo peso de chegada / morte por conta do vendedor
    v_forma       text;
    v_preco_neg   numeric;
    v_preco_arr   numeric;
    v_preco_kg    numeric;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
    v_val_ant     numeric;
    v_val_orig    numeric;
    v_desc        numeric;
    v_qtd_lote    int;
    v_peso_orig   numeric;
    v_forn        uuid;
    v_frete       numeric;
    v_frete_por   text;
    v_comissao    numeric;
    v_lote_dest   uuid;
    v_custo_apl   numeric;
    v_ret_ant     numeric;
    v_ret_novo    numeric;
    v_cheio       numeric;
    v_val_novo    numeric := NULL;
    v_recalc      boolean := false;
    v_vivos_fim   int;
    v_alvo        numeric;
    v_pago_np     numeric;
    v_baixado     numeric;
    v_aberto_tot  numeric;
    v_aberto_novo numeric;
    v_custo_novo  numeric;
    v_acum        numeric;
    v_novo        numeric;
    v_ult         uuid;
    -- PCT-25d: a nota de entrada gerada na compra acompanha o valor acertado
    v_nota_id     uuid;
    v_dif_nota    numeric;
    r             record;

BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar a chegada de compras.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status, coalesce(l.exige_quarentena, false), l.data_chegada, l.data_compra, l.peso_total_kg
      INTO v_status, v_exige, v_prev, v_data_compra, v_peso_compra
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) NOT IN ('PENDENTE', 'EM_TRANSITO') THEN
        RAISE EXCEPTION 'Só é possível registrar a chegada de compras Pendentes ou Em Trânsito (status atual: %).', v_status
            USING ERRCODE = 'P0001';
    END IF;

    -- A data informada na chegada prevalece sobre a "previsão" gravada na compra.
    v_chegada := coalesce(p_data_chegada, v_prev, v_hoje);
    IF v_chegada > v_hoje THEN
        RAISE EXCEPTION 'A data de chegada não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_compra IS NOT NULL AND v_chegada < v_data_compra THEN
        RAISE EXCEPTION 'A chegada não pode ser anterior à data da compra (%).',
            to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;

    -- ── Mortes no transporte ────────────────────────────────────────────────
    SELECT coalesce(array_agg(DISTINCT x), '{}') INTO v_mortos
      FROM unnest(coalesce(p_mortos, '{}'::uuid[])) AS x
     WHERE x IS NOT NULL;
    v_n_mortos := coalesce(array_length(v_mortos, 1), 0);

    IF v_n_mortos > 0 THEN
        SELECT count(*) INTO v_ok
          FROM public.animais a
         WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        IF v_ok <> v_n_mortos THEN
            RAISE EXCEPTION 'Há animal informado como morto que não pertence a esta compra (ou já foi baixado).'
                USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.valor_compra, 0)), 0)
          INTO v_total, v_custo_total
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        PERFORM public.rpc_baixar_animal(p_tenant_id, v_mortos, 'MORTE', v_chegada,
                                         'Morte no transporte da compra', 'Transporte');

        -- O que foi pago pelo lote é absorvido por quem chegou vivo.
        v_vivos := v_total - v_n_mortos;
        IF v_vivos > 0 AND v_custo_total > 0 THEN
            UPDATE public.animais a
               SET valor_compra = round(v_custo_total / v_vivos, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
            UPDATE public.animais a
               SET valor_compra = 0
             WHERE a.id = ANY (v_mortos) AND a.tenant_id = p_tenant_id;
        END IF;
    END IF;

    -- ── Peso de chegada (opcional): quebra de transporte + pesagem de chegada por animal ──
    IF p_peso_chegada_kg IS NOT NULL THEN
        IF p_peso_chegada_kg <= 0 THEN
            RAISE EXCEPTION 'O peso de chegada deve ser maior que zero.' USING ERRCODE = 'P0001';
        END IF;

        SELECT count(*), coalesce(sum(coalesce(a.peso_inicial, a.peso_atual, 0)), 0)
          INTO v_n, v_base
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

        IF v_n > 0 THEN
            IF p_peso_chegada_kg / v_n < 5 OR p_peso_chegada_kg / v_n > 1500 THEN
                RAISE EXCEPTION 'Peso de chegada incompatível com % animais (média de % kg).',
                    v_n, round(p_peso_chegada_kg / v_n, 1) USING ERRCODE = 'P0001';
            END IF;

            -- Base da quebra: peso da balança da compra; sem ele (ou com mortes, quando o peso
            -- da compra inclui quem não chegou), a soma dos pesos de entrada dos vivos.
            IF coalesce(v_peso_compra, 0) > 0 AND v_n_mortos = 0 THEN
                v_quebra_pct := round((v_peso_compra - p_peso_chegada_kg) / v_peso_compra * 100, 2);
            ELSIF v_base > 0 THEN
                v_quebra_pct := round((v_base - p_peso_chegada_kg) / v_base * 100, 2);
            END IF;

            v_fator := CASE WHEN v_base > 0 THEN p_peso_chegada_kg / v_base ELSE NULL END;

            -- Peso rateado pela proporção de cada animal na entrada (sem base: média igual).
            -- Mesmo dia da pesagem de entrada: atualiza a pesagem existente.
            INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
            SELECT p_tenant_id, a.fazenda_id, a.id,
                   least(1500, greatest(5, round(
                       CASE WHEN v_fator IS NOT NULL
                            THEN coalesce(a.peso_inicial, a.peso_atual, 0) * v_fator
                            ELSE p_peso_chegada_kg / v_n END, 1))),
                   v_chegada, 'Pesagem de chegada — compra'
              FROM public.animais a
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
            ON CONFLICT (tenant_id, animal_id, data_pesagem) WHERE deleted_at IS NULL
            DO UPDATE SET peso = EXCLUDED.peso, observacao = EXCLUDED.observacao;
            GET DIAGNOSTICS v_n_pes = ROW_COUNT;

            -- O peso de ENTRADA na fazenda é o de chegada: o desempenho (ganho, GMD) passa a ser
            -- medido a partir dele. O peso da balança do vendedor fica guardado em peso_origem_kg.
            UPDATE public.animais a
               SET peso_origem_kg = coalesce(a.peso_origem_kg, a.peso_inicial),
                   peso_inicial   = p.peso
              FROM public.pesagens p
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id
               AND p.data_pesagem = v_chegada AND p.deleted_at IS NULL
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

            -- A "pesagem de entrada" gerada na compra (balança do vendedor, outra data) sai do
            -- histórico: junto com a de chegada ela virava perda de peso e derrubava o GMD.
            UPDATE public.pesagens p
               SET deleted_at = now()
              FROM public.animais a
             WHERE p.animal_id = a.id AND p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
               AND p.observacao = 'Pesagem de entrada — compra'
               AND p.data_pesagem < v_chegada
               AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id;
        END IF;
    END IF;

    -- ── Pasto de destino (opcional) ─────────────────────────────────────────
    IF p_pasto_id IS NOT NULL THEN
        SELECT pa.fazenda_id INTO v_pasto_faz
          FROM public.pastos pa
         WHERE pa.id = p_pasto_id AND pa.tenant_id = p_tenant_id AND pa.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Pasto de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM public.animais a
                    WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
                      AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
                      AND a.fazenda_id IS DISTINCT FROM v_pasto_faz) THEN
            RAISE EXCEPTION 'O pasto escolhido é de outra fazenda: os animais desta compra entram na fazenda de destino.'
                USING ERRCODE = 'P0001';
        END IF;

        INSERT INTO public.pasto_movimentacoes
            (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
        SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, p_pasto_id, v_chegada, 'Chegada de compra', auth.uid()
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;

        -- O gatilho de animais recusa pasto em reforma/carência com a mensagem própria.
        UPDATE public.animais a
           SET pasto_id = p_pasto_id
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO')
           AND a.pasto_id IS DISTINCT FROM p_pasto_id;
        GET DIAGNOSTICS v_no_pasto = ROW_COUNT;
    END IF;

    IF NOT v_exige THEN
        UPDATE public.animais a
           SET status = 'ATIVO'
         WHERE a.tenant_id = p_tenant_id
           AND a.lote_compra_id = p_lote_id
           AND a.deleted_at IS NULL
           AND a.status = 'QUARENTENA';
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- ── PCT-18 (CPA-02): a quantidade recebida do lote de destino desconta os mortos ──
    SELECT l.forma_negociacao, l.preco_negociado, l.preco_arroba, l.base_peso, l.quebra_combinada_pct,
           l.morte_por_conta, coalesce(l.valor_total, 0), coalesce(l.valor_original, l.valor_total, 0),
           coalesce(l.valor_desconto, 0), coalesce(l.quantidade_cabecas, 0), coalesce(l.peso_total_kg, 0),
           l.fornecedor_id, coalesce(l.valor_frete, 0), l.frete_por_conta, coalesce(l.comissao_corretor, 0),
           l.lote_destino_id, coalesce(l.lote_custo_aplicado, 0), coalesce(l.funrural_retido, 0)
      INTO v_forma, v_preco_neg, v_preco_arr, v_base_peso, v_quebra_comb, v_morte_conta, v_val_ant, v_val_orig,
           v_desc, v_qtd_lote, v_peso_orig, v_forn, v_frete, v_frete_por, v_comissao, v_lote_dest, v_custo_apl, v_ret_ant
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
    v_base_peso   := coalesce(v_base_peso, 'ORIGEM');
    v_morte_conta := coalesce(v_morte_conta, 'COMPRADOR');

    SELECT count(*) INTO v_vivos_fim
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');

    IF v_n_mortos > 0 AND v_lote_dest IS NOT NULL THEN
        UPDATE public.lotes l
           SET quantidade_recebida = greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0),
               custo_por_cabeca    = round(coalesce(l.custo_total_aquisicao, 0)
                                           / nullif(greatest(coalesce(l.quantidade_recebida, 0) - v_n_mortos, 0), 0), 2)
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        UPDATE public.lotes_compra
           SET lote_qtd_aplicada = greatest(coalesce(lote_qtd_aplicada, 0) - v_n_mortos, 0)
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- ── PCT-18 (CPA-02): acerto do valor pela base de peso combinada e/ou morte por conta do vendedor ──
    IF v_base_peso = 'DESTINO' AND p_peso_chegada_kg IS NULL THEN
        RAISE EXCEPTION 'ACERTO_PESO: esta compra foi fechada pelo peso de chegada. Informe o peso total dos animais que chegaram.'
            USING ERRCODE = 'P0001';
    END IF;
    IF p_valor_final IS NOT NULL AND p_valor_final <= 0 THEN
        RAISE EXCEPTION 'O valor final da compra deve ser maior que zero.' USING ERRCODE = 'P0001';
    END IF;

    IF v_base_peso <> 'ORIGEM' OR (v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0) OR p_valor_final IS NOT NULL THEN
        v_preco_kg := CASE v_forma
                        WHEN 'KG'     THEN coalesce(v_preco_neg, v_preco_arr / 30)
                        WHEN 'ARROBA' THEN coalesce(v_preco_neg, v_preco_arr) / 30
                      END;
        IF p_valor_final IS NOT NULL THEN
            v_val_novo := round(p_valor_final, 2);
        ELSE
            IF v_base_peso = 'DESTINO' THEN
                IF v_vivos_fim <= 0 OR coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: sem animais vivos ou sem preço combinado para recalcular o valor da compra.'
                        USING ERRCODE = 'P0001';
                END IF;
                -- o peso de chegada é só dos vivos: a média por cabeça vale para o lote todo; se a morte
                -- for do vendedor, o valor volta a cobrir só os vivos (abaixo).
                v_cheio := v_preco_kg * (p_peso_chegada_kg / v_vivos_fim) * v_qtd_lote;
            ELSIF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
                IF coalesce(v_preco_kg, 0) <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_PESO: falta o preço combinado para recalcular o valor da compra.' USING ERRCODE = 'P0001';
                END IF;
                v_cheio := v_preco_kg * v_peso_orig * (1 - coalesce(v_quebra_comb, 0) / 100);
            ELSE
                v_cheio := v_val_orig;
            END IF;
            IF v_morte_conta = 'VENDEDOR' AND v_n_mortos > 0 AND v_qtd_lote > 0 THEN
                v_val_novo := round(v_cheio * v_vivos_fim / v_qtd_lote, 2);
            ELSE
                v_val_novo := round(v_cheio, 2);
            END IF;
        END IF;
        IF v_val_novo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_PESO: o valor recalculado da compra ficou zerado. Confira o peso e o preço.' USING ERRCODE = 'P0001';
        END IF;
        v_recalc := abs(v_val_novo - v_val_ant) >= 0.01;
    END IF;

    IF v_recalc THEN
        -- retenção de Funrural acompanha o valor (mesma proporção sobre valor − desconto)
        v_ret_novo := CASE WHEN v_ret_ant > 0 AND (v_val_ant - v_desc) > 0
                           THEN round(v_ret_ant * (v_val_novo - v_desc) / (v_val_ant - v_desc), 2) ELSE 0 END;
        v_alvo := (v_val_novo - v_desc) - v_ret_novo;
        IF v_alvo <= 0 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: o desconto e a retenção deixam o valor ao vendedor zerado. Confira o valor final.' USING ERRCODE = 'P0001';
        END IF;

        -- parcelas do vendedor: só as abertas são reescritas; o que já foi pago/baixado fica
        SELECT coalesce(sum(c.valor_total) FILTER (WHERE c.status <> 'PENDENTE'), 0),
               coalesce(sum(coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0),
               coalesce(sum(c.valor_total - coalesce(c.valor_baixado, 0)) FILTER (WHERE c.status = 'PENDENTE'), 0)
          INTO v_pago_np, v_baixado, v_aberto_tot
          FROM public.contas_pagar c
         WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id
           AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL;
        v_aberto_novo := v_alvo - v_pago_np - v_baixado;
        IF v_aberto_tot > 0 THEN
            IF v_aberto_novo <= 0 THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o novo valor ao vendedor (R$ %) é menor que o já pago (R$ %). Estorne o pagamento no Financeiro antes de registrar a chegada.',
                    v_alvo, v_pago_np + v_baixado USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            SELECT c.id INTO v_ult FROM public.contas_pagar c
             WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
               AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
             ORDER BY c.data_vencimento DESC, c.parcela_num DESC NULLS LAST, c.id DESC LIMIT 1;
            FOR r IN SELECT c.id, c.valor_total, coalesce(c.valor_baixado, 0) AS baix, c.valor_original
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.status = 'PENDENTE'
                        AND c.fornecedor_id IS NOT DISTINCT FROM v_forn AND c.parcela_num IS NOT NULL
                      ORDER BY c.data_vencimento, c.parcela_num, c.id
            LOOP
                IF r.id = v_ult THEN
                    v_novo := r.baix + (v_aberto_novo - v_acum);
                ELSE
                    v_novo := r.baix + round((r.valor_total - r.baix) * v_aberto_novo / v_aberto_tot, 2);
                    v_acum := v_acum + (v_novo - r.baix);
                END IF;
                IF v_novo <= 0 THEN
                    RAISE EXCEPTION 'ACERTO_VALOR: uma parcela do vendedor ficaria sem valor. Confira o valor final.' USING ERRCODE = 'P0001';
                END IF;
                UPDATE public.contas_pagar
                   SET valor_total    = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
        ELSIF abs(v_alvo - v_pago_np) > 0.01 THEN
            RAISE EXCEPTION 'ACERTO_VALOR: as parcelas do vendedor já foram pagas. Estorne o pagamento no Financeiro antes de registrar a chegada com acerto.'
                USING ERRCODE = 'P0001';
        END IF;

        -- títulos de Funrural/SENAR retidos acompanham a nova retenção
        IF v_ret_ant > 0 THEN
            IF EXISTS (SELECT 1 FROM public.contas_pagar c
                        WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                          AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                          AND c.status <> 'PENDENTE') THEN
                RAISE EXCEPTION 'ACERTO_VALOR: o Funrural desta compra já foi recolhido. Estorne o recolhimento antes de registrar a chegada com acerto.'
                    USING ERRCODE = 'P0001';
            END IF;
            v_acum := 0;
            FOR r IN SELECT c.id, c.valor_total, row_number() OVER (ORDER BY c.valor_total DESC, c.id) AS rn
                       FROM public.contas_pagar c
                      WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                        AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                      ORDER BY c.valor_total DESC, c.id
            LOOP
                v_novo := round(r.valor_total * v_ret_novo / v_ret_ant, 2);
                v_acum := v_acum + v_novo;
                UPDATE public.contas_pagar SET valor_total = v_novo,
                       valor_original = CASE WHEN valor_original IS NOT DISTINCT FROM r.valor_total THEN v_novo ELSE valor_original END
                 WHERE id = r.id;
            END LOOP;
            -- centavos de arredondamento ficam no maior título
            IF v_acum <> v_ret_novo THEN
                UPDATE public.contas_pagar SET valor_total = valor_total + (v_ret_novo - v_acum)
                 WHERE id = (SELECT c.id FROM public.contas_pagar c
                              WHERE c.tenant_id = p_tenant_id AND c.compra_id = p_lote_id AND c.fornecedor_id IS NULL
                                AND (c.descricao LIKE 'Funrural INSS/RAT retido - compra de gado%' OR c.descricao LIKE 'SENAR retido - compra de gado%')
                              ORDER BY c.valor_total DESC, c.id LIMIT 1);
            END IF;
        END IF;

        -- custo de aquisição: os que chegaram vivos absorvem o novo total (mortos ficam com zero)
        v_custo_novo := greatest(0, v_val_novo - v_desc)
                        + CASE WHEN v_frete_por = 'FOB' THEN v_frete ELSE 0 END + v_comissao;
        IF v_vivos_fim > 0 THEN
            UPDATE public.animais a
               SET valor_compra = round(v_custo_novo / v_vivos_fim, 2)
             WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id
               AND a.deleted_at IS NULL AND a.status IN ('QUARENTENA', 'ATIVO');
        END IF;
        IF v_lote_dest IS NOT NULL THEN
            UPDATE public.lotes l
               SET custo_total_aquisicao = greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0),
                   custo_por_cabeca      = round(greatest(coalesce(l.custo_total_aquisicao, 0) - v_custo_apl + v_custo_novo, 0)
                                                 / nullif(l.quantidade_recebida, 0), 2)
             WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;
        END IF;

        -- PCT-25d: a nota de entrada gerada na compra acompanha o novo valor (mesma diferenca no bruto e no liquido)
        SELECT l.nota_entrada_id INTO v_nota_id FROM public.lotes_compra l WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id;
        v_dif_nota := v_val_novo - v_val_ant;
        IF v_nota_id IS NOT NULL AND v_dif_nota <> 0 THEN
            UPDATE public.notas_entrada n
               SET valor_total   = n.valor_total + v_dif_nota,
                   valor_liquido = n.valor_liquido + v_dif_nota,
                   observacoes   = btrim(coalesce(n.observacoes, '') || E' \n' || 'Valor acertado na chegada (' || to_char(v_chegada, 'DD/MM/YYYY') || '): de R$ '
                                         || to_char(v_val_ant, 'FM999999990.00') || ' para R$ ' || to_char(v_val_novo, 'FM999999990.00') || '.', E' \n')
             WHERE n.id = v_nota_id AND n.tenant_id = p_tenant_id;
        END IF;

        UPDATE public.lotes_compra
           SET valor_total              = v_val_novo,
               valor_original           = coalesce(valor_original, v_val_ant),
               funrural_retido          = v_ret_novo,
               lote_custo_aplicado      = CASE WHEN v_lote_dest IS NOT NULL THEN v_custo_novo ELSE lote_custo_aplicado END,
               acerto_chegada_em        = now(),
               acerto_chegada_diferenca = v_val_novo - v_val_ant
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    UPDATE public.lotes_compra
       SET status                = 'CONCLUIDO',
           data_chegada          = v_chegada,
           peso_chegada_kg       = coalesce(p_peso_chegada_kg, peso_chegada_kg),
           quebra_transporte_pct = coalesce(v_quebra_pct, quebra_transporte_pct),
           pasto_destino_id      = coalesce(p_pasto_id, pasto_destino_id),
           mortos_transporte     = CASE WHEN v_n_mortos > 0 THEN v_n_mortos ELSE mortos_transporte END
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'animais_liberados', v_liberados,
        'mantidos_em_quarentena', v_exige,
        'peso_chegada_kg', p_peso_chegada_kg,
        'quebra_transporte_pct', v_quebra_pct,
        'pesagens', v_n_pes,
        'mortos', v_n_mortos,
        'no_pasto', v_no_pasto,
        'valor_anterior', v_val_ant,
        'valor_final', CASE WHEN v_recalc THEN v_val_novo ELSE v_val_ant END,
        'valor_recalculado', v_recalc
    );
END;
$function$;

-- rpc_estornar_baixa(p_tenant_id uuid, p_animal_ids uuid[], p_motivo text)
CREATE OR REPLACE FUNCTION public.rpc_estornar_baixa(p_tenant_id uuid, p_animal_ids uuid[], p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_motivo   text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_n        int;
    v_achados  int;
    v_invalidos int;
    a          record;
    v_lote     uuid;
    v_pasto    uuid;
    v_feitos   int := 0;
    v_sem_lote int := 0;
    v_antes_baixa jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para desfazer baixa de animais.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
    END IF;
    IF array_length(p_animal_ids, 1) > 2000 THEN
        RAISE EXCEPTION 'Estorno limitado a 2000 animais por operação.' USING ERRCODE = 'P0001';
    END IF;
    IF v_motivo IS NULL OR char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_achados
      FROM (SELECT x.id FROM public.animais x
             WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id AND x.deleted_at IS NULL
             FOR UPDATE) t;
    v_n := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);
    IF v_achados <> v_n THEN
        RAISE EXCEPTION '% animal(is) não encontrado(s) neste tenant (ou já excluídos).', v_n - v_achados
            USING ERRCODE = 'P0001';
    END IF;

    -- Só baixa manual: venda e abate de romaneio se desfazem pelo estorno do romaneio.
    SELECT count(*) INTO v_invalidos
      FROM public.animais x
     WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id
       AND NOT ( x.romaneio_id IS NULL
                 AND x.baixa_data IS NOT NULL
                 AND ( (upper(coalesce(x.status, '')) = 'MORTO'      AND x.baixa_tipo = 'MORTE')
                    OR (upper(coalesce(x.status, '')) = 'EXTRAVIADO' AND x.baixa_tipo = 'ROUBO_EXTRAVIO')
                    OR (upper(coalesce(x.status, '')) = 'ABATIDO'    AND x.baixa_tipo = 'ABATE_INTERNO')
                    OR (upper(coalesce(x.status, '')) = 'VENDIDO'    AND x.baixa_tipo = 'DOACAO') ) );
    IF v_invalidos > 0 THEN
        RAISE EXCEPTION '% animal(is) não têm baixa manual para desfazer (venda e abate de romaneio se desfazem pelo romaneio).', v_invalidos
            USING ERRCODE = 'P0001';
    END IF;

    -- PCT-20f: indenização já recebida é receita lançada; desfaz-se o recebimento antes do estorno.
    IF EXISTS (SELECT 1 FROM public.animais x
                WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id
                  AND x.baixa_indenizacao_recebida_em IS NOT NULL) THEN
        RAISE EXCEPTION 'Há animal com indenização já recebida: desfaça o recebimento da indenização antes de estornar a baixa.'
            USING ERRCODE = 'P0001';
    END IF;

    SELECT jsonb_agg(jsonb_build_object('animal_id', x.id, 'tipo', x.baixa_tipo, 'data', x.baixa_data,
                                        'peso_kg', x.baixa_peso_kg, 'valor', x.baixa_valor,
                                        'lote_id', x.lote_saida_id, 'pasto_id', x.baixa_pasto_id))
      INTO v_antes_baixa
      FROM public.animais x
     WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id;

    FOR a IN
        SELECT x.* FROM public.animais x
         WHERE x.id = ANY (p_animal_ids) AND x.tenant_id = p_tenant_id
         ORDER BY x.brinco
    LOOP
        -- Lote e pasto de antes só voltam se ainda existirem, forem da mesma fazenda e aceitarem o animal
        v_lote := NULL; v_pasto := NULL;
        IF a.lote_saida_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM public.lotes l
              WHERE l.id = a.lote_saida_id AND l.tenant_id = a.tenant_id AND l.deleted_at IS NULL
                AND upper(coalesce(l.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                AND (l.fazenda_id IS NULL OR l.fazenda_id IS NOT DISTINCT FROM a.fazenda_id)) THEN
            v_lote := a.lote_saida_id;
        END IF;
        IF a.baixa_pasto_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM public.pastos ps
              WHERE ps.id = a.baixa_pasto_id AND ps.tenant_id = a.tenant_id AND ps.deleted_at IS NULL
                AND (ps.fazenda_id IS NULL OR ps.fazenda_id IS NOT DISTINCT FROM a.fazenda_id)) THEN
            v_pasto := a.baixa_pasto_id;
        END IF;

        INSERT INTO public.historico_movimentacao_animal
            (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
             motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
        VALUES (a.tenant_id, a.fazenda_id, a.id, NULL, v_lote, now(),
                'ESTORNO DE BAIXA ' || coalesce(a.baixa_tipo, '') || ' — ' || v_motivo,
                false, false, auth.uid(), a.fazenda_id);

        BEGIN
            UPDATE public.animais x
               SET status = 'ATIVO', lote_id = v_lote, pasto_id = v_pasto,
                   baixa_data = NULL, baixa_tipo = NULL, baixa_motivo = NULL, baixa_causa = NULL,
                   baixa_peso_kg = NULL, baixa_valor = NULL, baixa_documento = NULL, baixa_pasto_id = NULL,
                   lote_saida_id = CASE WHEN v_lote IS NOT NULL THEN NULL ELSE x.lote_saida_id END
             WHERE x.id = a.id;
        EXCEPTION WHEN OTHERS THEN
            -- o lote ou o pasto de antes não aceitaram o animal de volta (capacidade, sexo, status): volta sem eles
            IF v_lote IS NULL AND v_pasto IS NULL THEN
                RAISE;
            END IF;
            v_lote := NULL; v_pasto := NULL;
            UPDATE public.animais x
               SET status = 'ATIVO', lote_id = NULL, pasto_id = NULL,
                   baixa_data = NULL, baixa_tipo = NULL, baixa_motivo = NULL, baixa_causa = NULL,
                   baixa_peso_kg = NULL, baixa_valor = NULL, baixa_documento = NULL, baixa_pasto_id = NULL
             WHERE x.id = a.id;
        END;
        IF v_lote IS NULL THEN v_sem_lote := v_sem_lote + 1; END IF;
        v_feitos := v_feitos + 1;
    END LOOP;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, old_data, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'ESTORNO_BAIXA', 'animais',
            'Estorno de baixa de ' || v_feitos || ' animal(is): ' || v_motivo,
            v_antes_baixa,
            jsonb_build_object('motivo', v_motivo, 'animais', to_jsonb(p_animal_ids), 'sem_lote', v_sem_lote), now());

    RETURN jsonb_build_object('estornados', v_feitos, 'sem_lote', v_sem_lote);
END;
$function$;

-- ── Gatilho: por último, depois que todas as funções acima ligam o sinal ─────
CREATE OR REPLACE FUNCTION public.trg_animal_lote_pasto_so_por_rpc()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF COALESCE(current_setting('tauze.mover_animal', true), '') = '1' THEN
        RETURN NEW;
    END IF;
    IF NEW.pasto_id IS DISTINCT FROM OLD.pasto_id AND NEW.lote_id IS DISTINCT FROM OLD.lote_id THEN
        RAISE EXCEPTION 'Para mudar o lote e o pasto do animal % use "Movimentar animais" (Remanejar/Associar); a troca direta não registra o histórico.', OLD.brinco
            USING ERRCODE = 'P0001';
    ELSIF NEW.pasto_id IS DISTINCT FROM OLD.pasto_id THEN
        RAISE EXCEPTION 'Para mudar o pasto do animal % use "Movimentar animais" (Remanejar/Associar pasto); a troca direta não registra o histórico.', OLD.brinco
            USING ERRCODE = 'P0001';
    ELSE
        RAISE EXCEPTION 'Para mudar o lote do animal % use "Movimentar animais" (Remanejar/Associar lote); a troca direta não registra o histórico.', OLD.brinco
            USING ERRCODE = 'P0001';
    END IF;
END;
$function$;

DROP TRIGGER IF EXISTS a01_animal_lote_pasto_so_por_rpc ON public.animais;
CREATE TRIGGER a01_animal_lote_pasto_so_por_rpc
    BEFORE UPDATE OF lote_id, pasto_id ON public.animais
    FOR EACH ROW
    WHEN (OLD.lote_id IS DISTINCT FROM NEW.lote_id OR OLD.pasto_id IS DISTINCT FROM NEW.pasto_id)
    EXECUTE FUNCTION public.trg_animal_lote_pasto_so_por_rpc();
