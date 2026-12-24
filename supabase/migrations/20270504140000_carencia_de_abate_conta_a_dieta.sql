-- Lote 14 (ROM-03): insumo com carência dado na dieta ou no cocho (ionóforo, sal medicado) também segura o abate.
-- Antes só o manejo sanitário contava, e o animal embarcava com a carência correndo.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_animais_em_carencia_abate(uuid,date)', 'ffa9548d6cdf7e8ad065b044d9f18e13'),
    ('public.process_romaneio_embarque(jsonb,uuid,uuid)', '996ba6ed670c43babd1f9a417223d09b')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

CREATE INDEX IF NOT EXISTS ix_custos_animal_trato_produto ON public.custos_animal (tenant_id, produto_id, data_consumo) WHERE trato_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.fn_animais_em_carencia_abate(p_tenant_id uuid, p_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, liberacao date, manejo text)
 LANGUAGE sql
 STABLE
AS $function$
    WITH m AS (
        SELECT s.id, s.tenant_id, s.animal_id, s.lote_id,
               COALESCE(NULLIF(s.produto, ''), s.titulo) AS manejo,
               (s.data_manejo + GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)))::date AS liberacao
          FROM public.sanidade s
         WHERE s.deleted_at IS NULL
           AND s.status = 'REALIZADO'
           AND (p_tenant_id IS NULL OR s.tenant_id = p_tenant_id)
           AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
           AND s.data_manejo + GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0))
               >= COALESCE(p_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
    )
    SELECT m.animal_id, m.liberacao, m.manejo FROM m WHERE m.animal_id IS NOT NULL
    UNION ALL
    SELECT sa.animal_id, m.liberacao, m.manejo
      FROM m JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
     WHERE sa.animal_id IS NOT NULL
    UNION ALL
    SELECT a.id, m.liberacao, m.manejo
      FROM m
      JOIN public.animais a ON a.lote_id = m.lote_id AND a.tenant_id = m.tenant_id AND a.deleted_at IS NULL
     WHERE m.animal_id IS NULL
       AND m.lote_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    UNION ALL
    -- Dieta e suplemento: conta a partir do último dia em que o animal comeu o insumo.
    SELECT t.animal_id, (max(t.data_consumo) + p.dias)::date, 'Dieta: ' || p.nome
      FROM (SELECT pr.id, pr.tenant_id, pr.nome, GREATEST(COALESCE(pr.carencia_dias, 0), COALESCE(pr.carencia_abate_dias, 0)) AS dias
              FROM public.produtos pr
             WHERE (p_tenant_id IS NULL OR pr.tenant_id = p_tenant_id)
               AND GREATEST(COALESCE(pr.carencia_dias, 0), COALESCE(pr.carencia_abate_dias, 0)) > 0) p
      JOIN public.custos_animal t ON t.tenant_id = p.tenant_id AND t.produto_id = p.id AND t.trato_id IS NOT NULL
                                 AND t.quantidade_consumida > 0
                                 AND t.data_consumo + p.dias >= COALESCE(p_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
     WHERE t.animal_id IS NOT NULL
     GROUP BY t.animal_id, p.nome, p.dias;
$function$;

CREATE OR REPLACE FUNCTION public.process_romaneio_embarque(p_payload jsonb, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   UUID;
    v_romaneio_id   UUID;
    v_item          JSONB;
    v_animal_id     UUID;
    v_animal_row    RECORD;
    v_tipo_destino  TEXT;
    v_comprador     TEXT;
    v_destino       TEXT;
    v_gta           TEXT;
    v_serie         TEXT;
    v_qtd           INT;
    v_distintos     INT;
    v_peso          NUMERIC;
    v_valor         NUMERIC;
    v_preco         NUMERIC;
    v_ids           UUID[];
    v_bloq          TEXT;
    v_bloq_qtd      INT;
    v_just          TEXT;
    v_faz_destino   UUID;  -- PCT-13
    v_brincos       TEXT;  -- PCT-13
    v_carencia_bloqueia BOOLEAN := false;  -- PCT-18 (VIVO-07)
    v_car_venda     JSONB := NULL;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para criar romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    v_tipo_destino := upper(coalesce(p_payload->>'tipo_destino', ''));
    IF v_tipo_destino NOT IN ('VENDA', 'ABATE', 'TRANSFERENCIA') THEN
        RAISE EXCEPTION 'Informe o tipo de destino do embarque (Venda, Abate ou Transferência).';
    END IF;

    -- PCT-18 (VIVO-07, D-05): carência de abate só bloqueia VENDA de animal vivo se a fazenda escolheu "bloquear"
    -- (Configurações > Bovinocultura). Padrão: avisar e registrar. O ABATE continua sempre bloqueado.
    v_carencia_bloqueia := public.fn_pecuaria_parametro(v_auth_tenant, 'vendaVivaCarenciaBloqueia', 0, 1, 0) = 1;

    v_comprador := nullif(btrim(p_payload->'formData'->>'comprador'), '');
    v_destino   := nullif(btrim(p_payload->'formData'->>'destino'), '');
    v_gta       := nullif(btrim(p_payload->'formData'->>'gta_numero'), '');
    v_serie     := nullif(btrim(p_payload->'formData'->>'gta_serie'), '');
    IF v_comprador IS NULL THEN RAISE EXCEPTION 'Informe o comprador / destinatário.'; END IF;
    IF v_destino   IS NULL THEN RAISE EXCEPTION 'Informe o destino do embarque.'; END IF;
    IF v_gta       IS NULL THEN RAISE EXCEPTION 'O número da GTA é obrigatório para confirmar o embarque.'; END IF;

    IF jsonb_typeof(p_payload->'composicaoCarga') IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o embarque.';
    END IF;
    v_qtd := jsonb_array_length(p_payload->'composicaoCarga');
    IF v_qtd = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o embarque.';
    END IF;

    SELECT count(DISTINCT e->>'animal_id') INTO v_distintos
    FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e;
    IF v_distintos <> v_qtd THEN
        RAISE EXCEPTION 'A carga contém o mesmo animal mais de uma vez.';
    END IF;

    v_valor := (p_payload->>'valorTotal')::NUMERIC;
    v_preco := (p_payload->>'preco_por_arroba')::NUMERIC;
    IF v_valor IS NULL OR v_valor < 0 THEN
        RAISE EXCEPTION 'Valor estimado da carga inválido.';
    END IF;
    IF v_preco IS NULL OR v_preco < 0 THEN
        RAISE EXCEPTION 'Preço por arroba inválido.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM romaneios r
        WHERE r.tenant_id = v_auth_tenant
          AND r.gta_numero = v_gta
          AND coalesce(r.gta_serie, '') = coalesce(v_serie, '')
          AND r.status <> 'Cancelado'
    ) THEN
        RAISE EXCEPTION 'Já existe um romaneio ativo com a GTA % (série %). Cancele-o antes de reaproveitar o número.',
            v_gta, coalesce(v_serie, '—');
    END IF;

    -- Validação + trava dos animais (ordem por id evita deadlock entre embarques simultâneos).
    FOR v_item IN
        SELECT e FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e
        ORDER BY e->>'animal_id'
    LOOP
        v_animal_id := (v_item->>'animal_id')::UUID;
        v_peso := (v_item->>'peso_kg')::NUMERIC;
        IF v_peso IS NULL OR v_peso <= 0 OR v_peso > 1500 THEN
            RAISE EXCEPTION 'Peso inválido para o animal % (informe entre 1 e 1500 kg).', v_item->>'brinco';
        END IF;

        SELECT id, brinco, status, lote_id, fazenda_id INTO v_animal_row
        FROM animais
        WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Animal % não encontrado neste tenant.', v_animal_id;
        END IF;
        IF v_animal_row.fazenda_id IS DISTINCT FROM p_fazenda_id THEN
            RAISE EXCEPTION 'O animal % (Brinco: %) pertence a outra fazenda e não pode ser embarcado aqui.',
                v_animal_id, v_animal_row.brinco;
        END IF;
        IF v_animal_row.status <> 'ATIVO' THEN
            RAISE EXCEPTION 'Animal % (Brinco: %) está com status % e não pode ser embarcado — só animais ATIVOS.',
                v_animal_id, v_animal_row.brinco, v_animal_row.status;
        END IF;
    END LOOP;

    -- Carência de abate (manejo sanitário ou insumo da dieta/suplemento): a mesma regra da ficha e do confinamento.
    IF v_tipo_destino = 'ABATE' OR (v_tipo_destino = 'VENDA' AND v_carencia_bloqueia) THEN
        SELECT a.id, a.brinco, c.liberacao, c.manejo INTO v_animal_row
          FROM public.fn_animais_em_carencia_abate(v_auth_tenant, public.fn_hoje_tenant()) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_auth_tenant
         WHERE c.animal_id = ANY (SELECT (e->>'animal_id')::UUID FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e)
         ORDER BY c.liberacao DESC, a.brinco LIMIT 1;
        IF FOUND THEN
            RAISE EXCEPTION 'Bloqueio sanitário: o animal % (Brinco: %) está em período de carência de abate ativo e não pode ser embarcado (% — livre em %).',
                v_animal_row.id, v_animal_row.brinco, coalesce(v_animal_row.manejo, 'manejo sanitário'), to_char(v_animal_row.liberacao + 1, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- PCT-18 (VIVO-07): venda de animal vivo em carência — permitida com confirmação; a lista e a data de liberação ficam no romaneio.
    IF v_tipo_destino = 'VENDA' AND NOT v_carencia_bloqueia THEN
        SELECT jsonb_agg(jsonb_build_object('animal_id', x.animal_id, 'brinco', x.brinco, 'liberacao', x.liberacao, 'manejo', x.manejo)
                         ORDER BY x.brinco)
          INTO v_car_venda
          FROM (SELECT c.animal_id, a.brinco, max(c.liberacao) AS liberacao, string_agg(DISTINCT c.manejo, ', ') AS manejo
                  FROM public.fn_animais_em_carencia_abate(v_auth_tenant, public.fn_hoje_tenant()) c
                  JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_auth_tenant
                 WHERE c.animal_id = ANY (SELECT (e->>'animal_id')::UUID FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e)
                 GROUP BY c.animal_id, a.brinco) x;
        IF v_car_venda IS NOT NULL AND coalesce((p_payload->>'confirma_carencia_venda')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'CARENCIA_VENDA_CONFIRMAR: % animal(is) em carência de abate (ex.: brinco %, livre em %). Confirme a venda do animal vivo ou remova-os.',
                jsonb_array_length(v_car_venda), v_car_venda->0->>'brinco', to_char((v_car_venda->0->>'liberacao')::date, 'DD/MM/YYYY')
                USING ERRCODE = 'P0001', HINT = 'CARENCIA_VENDA_CONFIRMAR';
        END IF;
    END IF;

    -- SAN-09: item do calendário sanitário marcado "bloqueia embarque" e pendente (nunca feito, vencido ou fora do prazo)
    -- trava o embarque. Quem tem permissão de escrita em sanidade libera com justificativa, que fica gravada e auditada.
    SELECT array_agg((e->>'animal_id')::UUID) INTO v_ids FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e;
    SELECT count(DISTINCT b.animal_id),
           string_agg(DISTINCT '#' || b.brinco || ' (' || b.item_nome || ': ' || lower(replace(b.situacao, '_', ' ')) || ')', '; ')
      INTO v_bloq_qtd, v_bloq
      FROM public.fn_sanidade_bloqueios_embarque(v_auth_tenant, v_ids) b;
    v_just := nullif(btrim(p_payload->'override_sanitario'->>'justificativa'), '');
    IF v_bloq_qtd > 0 THEN
        IF v_just IS NULL THEN
            RAISE EXCEPTION 'Bloqueio sanitário (calendário): % animal(is) com manejo obrigatório pendente: %. Regularize o manejo ou libere com justificativa.',
                v_bloq_qtd, left(v_bloq, 400) USING ERRCODE = 'P0001', HINT = 'SANIDADE_BLOQUEIA_EMBARQUE';
        END IF;
        IF length(v_just) < 10 THEN
            RAISE EXCEPTION 'Informe uma justificativa de pelo menos 10 caracteres para liberar o embarque com pendência sanitária.';
        END IF;
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: só quem tem permissão de escrita em sanidade pode liberar embarque com pendência sanitária.';
        END IF;
    ELSE
        v_just := NULL;
    END IF;

    -- PCT-13 (ROM-02): fazenda do grupo que recebe; sem ela, a transferência é para propriedade de terceiro.
    IF v_tipo_destino = 'TRANSFERENCIA' THEN
        v_faz_destino := nullif(p_payload->'formData'->>'fazenda_destino_id', '')::UUID;
        IF v_faz_destino = p_fazenda_id THEN
            RAISE EXCEPTION 'A fazenda de destino é a mesma de origem.';
        END IF;
        IF v_faz_destino IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = v_faz_destino AND tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION 'Fazenda de destino não encontrada neste tenant.';
            END IF;
            v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant, v_ids, v_faz_destino);
            IF v_brincos IS NOT NULL THEN
                RAISE EXCEPTION 'Já existe animal com o mesmo brinco na fazenda de destino: %. Troque o brinco antes de transferir.', left(v_brincos, 300);
            END IF;
        END IF;
    END IF;

    -- codigo fica por conta do default da coluna (RM-AAAA-NNNN); a GTA vai em gta_numero.
    INSERT INTO romaneios (
        tenant_id, fazenda_id, comprador, comprador_cnpj, destino,
        data, status, animais_qtd, valor_estimado, nfe, gta_numero, gta_serie, gta_validade,
        placa, motorista, preco_por_arroba, tipo_veiculo, observacoes,
        especie_id, aptidao_id, fazenda_destino_id, tipo_destino, forma_preco, preco_negociado) VALUES (
        v_auth_tenant,
        p_fazenda_id,
        v_comprador,
        nullif(btrim(p_payload->'formData'->>'comprador_cnpj'), ''),
        v_destino,
        COALESCE((p_payload->'formData'->>'data_embarque')::DATE, public.fn_hoje_tenant()),
        'Pendente',
        v_qtd,
        v_valor,
        nullif(btrim(p_payload->'formData'->>'nfe_numero'), ''),
        v_gta,
        v_serie,
        nullif(p_payload->'formData'->>'gta_validade', '')::date,
        nullif(btrim(p_payload->'formData'->>'placa_veiculo'), ''),
        nullif(btrim(p_payload->'formData'->>'motorista'), ''),
        v_preco,
        COALESCE(nullif(p_payload->'formData'->>'tipo_veiculo', ''), 'TRUCK'),
        nullif(btrim(p_payload->'formData'->>'observacoes'), ''),
        p_payload->>'especie_id',
        p_payload->>'aptidao_id',
        v_faz_destino, v_tipo_destino, CASE WHEN upper(nullif(p_payload->>'forma_preco', '')) IN ('ARROBA','KG','CABECA','TOTAL') THEN upper(p_payload->>'forma_preco') END, nullif(p_payload->>'preco_negociado', '')::numeric) RETURNING id INTO v_romaneio_id;

    IF v_just IS NOT NULL THEN
        UPDATE romaneios
           SET sanidade_liberacao_motivo = v_just, sanidade_liberacao_por = auth.uid(), sanidade_liberacao_em = now()
         WHERE id = v_romaneio_id;
        PERFORM public.fn_alcada_audita(v_auth_tenant, 'romaneios', v_romaneio_id, 'LIBERACAO_SANITARIA',
            'Embarque liberado com pendência sanitária: ' || left(v_bloq, 300) || ' — ' || v_just,
            NULL, jsonb_build_object('animais', v_bloq_qtd, 'justificativa', v_just));
    END IF;

    IF v_car_venda IS NOT NULL THEN
        UPDATE romaneios SET carencia_venda = v_car_venda, carencia_venda_por = auth.uid(), carencia_venda_em = now()
         WHERE id = v_romaneio_id;
        PERFORM public.fn_alcada_audita(v_auth_tenant, 'romaneios', v_romaneio_id, 'VENDA_EM_CARENCIA',
            'Venda de animal vivo em carência de abate confirmada: ' || jsonb_array_length(v_car_venda) || ' animal(is).',
            NULL, jsonb_build_object('animais', v_car_venda));
    END IF;

    FOR v_item IN SELECT e FROM jsonb_array_elements(p_payload->'composicaoCarga') AS e
    LOOP
        INSERT INTO romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque)
        VALUES (v_auth_tenant, v_romaneio_id, (v_item->>'animal_id')::UUID, (v_item->>'peso_kg')::NUMERIC);

        UPDATE animais
        SET status = 'EM_EMBARQUE', romaneio_id = v_romaneio_id
        WHERE id = (v_item->>'animal_id')::UUID AND tenant_id = v_auth_tenant AND status = 'ATIVO';
    END LOOP;

    -- Composição agregada (categoria + raça) para o PDF e o painel de detalhes.
    UPDATE romaneios r
    SET composicao_carga = (
        SELECT jsonb_agg(
                   jsonb_build_object(
                       'categoria',  g.categoria,
                       'raca',       g.raca,
                       'qtd',        g.qtd,
                       'peso_medio', g.peso_medio,
                       'peso_total', g.peso_total
                   )
                   ORDER BY g.qtd DESC, g.categoria
               )
        FROM (
            SELECT coalesce(a.categoria, 'Sem categoria') AS categoria,
                   coalesce(a.raca, 'Não informada')      AS raca,
                   count(*)                               AS qtd,
                   round(avg(ra.peso_embarque), 1)        AS peso_medio,
                   round(sum(ra.peso_embarque), 1)        AS peso_total
            FROM romaneios_animais ra
            JOIN animais a ON a.id = ra.animal_id
            WHERE ra.romaneio_id = v_romaneio_id
            GROUP BY 1, 2
        ) g
    )
    WHERE r.id = v_romaneio_id;

    RETURN v_romaneio_id;
END;
$function$;
