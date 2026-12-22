-- BOV-B-19: ECC mínimo opcional para entrar em protocolo e calendário sanitário pelo vínculo de produto.
-- Gerado a partir de pg_get_functiondef do banco.

CREATE OR REPLACE FUNCTION public.iniciar_protocolo_reprodutivo(p_tenant_id uuid, p_farm_id uuid, p_template_id uuid, p_nome text, p_tipo text, p_data_inicio date, p_tecnico_resp text, p_touro_id text, p_data_fim_monta date, p_observacoes text, p_etapas jsonb, p_animais uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid := p_tenant_id;
    v_protocolo_id  uuid;
    v_etapa         jsonb;
    v_animal_id     uuid;
    v_etapa_id      uuid;
    v_tipo_evento   text;
    v_ref_label     text;
    v_farmacos      jsonb;
    v_f             jsonb;
    v_prod          RECORD;
    v_produto_id    uuid;
    v_dose          text;
    v_tecnico       text := NULL;
    v_invalidos     text;
    v_conflito      text;
    v_total_animais int;
    v_inaptas       text;
    v_publico       text;
    v_tem_diag      boolean := false;
    v_ecc_min       numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_farm_id);

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para iniciar protocolos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    IF p_farm_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_farm_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não pertence ao seu tenant.';
    END IF;

    -- PCT-32 (REP-14): protocolo é de UMA fazenda. Sem fazenda informada (modo "todas as fazendas"), vale a fazenda
    -- das matrizes, desde que seja a mesma; matrizes de fazendas diferentes são recusadas.
    IF p_farm_id IS NULL THEN
        IF (SELECT count(DISTINCT a.fazenda_id) FROM animais a
             WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant AND a.fazenda_id IS NOT NULL) > 1 THEN
            RAISE EXCEPTION 'As matrizes escolhidas são de fazendas diferentes: um protocolo é de uma fazenda só. Selecione a fazenda e refaça a seleção.'
                USING ERRCODE = 'P0001';
        END IF;
        SELECT a.fazenda_id INTO p_farm_id FROM animais a
         WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant AND a.fazenda_id IS NOT NULL LIMIT 1;
    ELSIF EXISTS (SELECT 1 FROM animais a WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant
                     AND a.fazenda_id IS NOT NULL AND a.fazenda_id <> p_farm_id) THEN
        RAISE EXCEPTION 'Há matrizes de outra fazenda na seleção: um protocolo é de uma fazenda só.' USING ERRCODE = 'P0001';
    END IF;

    v_tecnico := NULLIF(btrim(COALESCE(p_tecnico_resp, '')), '');
    p_etapas  := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' OR jsonb_array_length(p_etapas) = 0 THEN
        RAISE EXCEPTION 'Informe ao menos uma etapa para o protocolo.';
    END IF;

    -- Seleção sem repetição e sem nulos.
    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO p_animais
      FROM unnest(COALESCE(p_animais, ARRAY[]::uuid[])) AS x WHERE x IS NOT NULL;
    v_total_animais := COALESCE(array_length(p_animais, 1), 0);
    IF v_total_animais = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um animal para o protocolo.';
    END IF;

    -- Serializa a criação de protocolos do tenant (evita o mesmo animal em dois protocolos
    -- ativos por requisições simultâneas).
    PERFORM pg_advisory_xact_lock(hashtext('protocolo_animais:' || v_auth_tenant::text));

    -- Só fêmeas vivas (ATIVO), não excluídas.
    SELECT string_agg(COALESCE(a.brinco, sel.id::text), ', ' ORDER BY COALESCE(a.brinco, sel.id::text))
      INTO v_invalidos
      FROM unnest(p_animais) sel(id)
      LEFT JOIN animais a ON a.id = sel.id AND a.tenant_id = v_auth_tenant
     WHERE a.id IS NULL
        OR a.deleted_at IS NOT NULL
        OR upper(COALESCE(a.status, '')) <> 'ATIVO'
        OR upper(COALESCE(a.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA');
    IF v_invalidos IS NOT NULL THEN
        RAISE EXCEPTION 'Só fêmeas ATIVAS (não excluídas) entram no protocolo. Remova da seleção: %', v_invalidos;
    END IF;

    -- Já em outro protocolo ativo.
    SELECT string_agg(DISTINCT COALESCE(a.brinco, a.id::text), ', ')
      INTO v_conflito
      FROM protocolo_animais pa
      JOIN protocolos_reprodutivos p ON p.id = pa.protocolo_id
      JOIN animais a ON a.id = pa.animal_id
     WHERE pa.animal_id = ANY (p_animais)
       AND pa.status = 'ativo'
       AND p.status = 'ativo'
       AND p.tenant_id = v_auth_tenant;
    IF v_conflito IS NOT NULL THEN
        RAISE EXCEPTION 'Estes animais já participam de outro protocolo ativo: %', v_conflito;
    END IF;

    -- Aptidão reprodutiva: prenha, recém-parida ou novilha abaixo do mínimo não entra em
    -- protocolo hormonal (prostaglandina em fêmea prenha provoca aborto).
    v_inaptas := public.fn_matrizes_inaptas_mensagem(
        v_auth_tenant, p_animais,
        COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date),
        ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']);
    IF v_inaptas IS NOT NULL THEN
        RAISE EXCEPTION 'Estas fêmeas não podem entrar no protocolo. % Remova-as da seleção ou corrija o histórico reprodutivo delas (toque "Vazia", parto ou aborto).', v_inaptas;
    END IF;

    -- BOV-B-19: ECC mínimo opcional da fazenda (0 = desligado). Vale o último ECC lançado até o início
    -- (toque/IATF ou pesagem); matriz sem nenhum ECC registrado não é barrada.
    v_ecc_min := public.fn_pecuaria_parametro(v_auth_tenant, 'eccMinimoProtocolo', 0, 5, 0, p_farm_id);
    IF v_ecc_min > 0 THEN
        SELECT string_agg(COALESCE(a.brinco, a.id::text) || ' (ECC ' || u.ecc || ')', ', ' ORDER BY a.brinco)
          INTO v_inaptas
          FROM animais a
          JOIN LATERAL (
                SELECT x.ecc FROM (
                    SELECT e.ecc::numeric AS ecc, e.data_evento::date AS dia, e.created_at
                      FROM eventos_reprodutivos e
                     WHERE e.tenant_id = v_auth_tenant AND e.animal_id = a.id AND e.deleted_at IS NULL AND e.ecc > 0
                    UNION ALL
                    SELECT p.ecc::numeric, p.data_pesagem::date, p.created_at
                      FROM pesagens p
                     WHERE p.tenant_id = v_auth_tenant AND p.animal_id = a.id AND p.deleted_at IS NULL AND p.ecc > 0
                ) x
                 WHERE x.dia <= COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                 ORDER BY x.dia DESC, x.created_at DESC
                 LIMIT 1
          ) u ON true
         WHERE a.tenant_id = v_auth_tenant AND a.id = ANY (p_animais) AND u.ecc < v_ecc_min;
        IF v_inaptas IS NOT NULL THEN
            RAISE EXCEPTION 'ECC abaixo do mínimo de % para entrar em protocolo: %. Remova-as da seleção ou lance um ECC atualizado.', v_ecc_min, v_inaptas;
        END IF;
    END IF;

    INSERT INTO protocolos_reprodutivos (
        tenant_id, fazenda_id, template_id, nome, tipo, data_inicio, tecnico_resp,
        touro_id, data_fim_monta, observacoes, status
    ) VALUES (
        v_auth_tenant, p_farm_id, p_template_id, btrim(p_nome), COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'IATF'),
        COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date), v_tecnico,
        NULLIF(btrim(COALESCE(p_touro_id, '')), ''), p_data_fim_monta,
        NULLIF(btrim(COALESCE(p_observacoes, '')), ''), 'ativo'
    ) RETURNING id INTO v_protocolo_id;

    v_ref_label := '[PROTOCOLO:' || v_protocolo_id || ']';

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        IF btrim(COALESCE(v_etapa->>'nome_etapa', '')) = '' THEN
            RAISE EXCEPTION 'Toda etapa precisa de um nome.';
        END IF;
        IF (v_etapa->>'data_prevista') IS NULL THEN
            RAISE EXCEPTION 'A etapa "%" está sem data prevista.', v_etapa->>'nome_etapa';
        END IF;
        v_publico := COALESCE(NULLIF(v_etapa->>'publico', ''), 'TODAS');
        IF v_publico <> 'TODAS' AND NOT v_tem_diag THEN
            RAISE EXCEPTION 'A etapa "%" vale só para vazias ou prenhas: coloque um diagnóstico antes dela.', v_etapa->>'nome_etapa';
        END IF;
        v_tem_diag := v_tem_diag OR v_etapa->>'tipo_acao' = 'diagnostico';

        -- Fármacos planejados: normaliza e resolve o produto do estoque (id válido do tenant ou nome).
        SELECT COALESCE(jsonb_agg(jsonb_build_object(
                   'nome',       btrim(f->>'nome'),
                   'dose',       NULLIF(btrim(COALESCE(f->>'dose', '')), ''),
                   'unidade',    NULLIF(btrim(COALESCE(f->>'unidade', '')), ''),
                   'produto_id', COALESCE(
                        (SELECT pr.id FROM produtos pr
                          WHERE pr.tenant_id = v_auth_tenant AND pr.deleted_at IS NULL
                            AND pr.id = NULLIF(f->>'produto_id', '')::uuid),
                        (SELECT pr.id FROM produtos pr
                          WHERE pr.tenant_id = v_auth_tenant AND pr.deleted_at IS NULL
                            AND lower(pr.nome) = lower(btrim(f->>'nome'))
                          ORDER BY pr.created_at LIMIT 1))
               )), '[]'::jsonb)
          INTO v_farmacos
          FROM jsonb_array_elements(COALESCE(v_etapa->'farmacos', '[]'::jsonb)) f
         WHERE btrim(COALESCE(f->>'nome', '')) <> '';

        INSERT INTO protocolo_etapas (
            protocolo_id, nome_etapa, dia_relativo, data_prevista, tipo_acao,
            instrucao, obrigatorio, ordem, status, farmacos, publico, encerra_prenhas
        ) VALUES (
            v_protocolo_id,
            btrim(v_etapa->>'nome_etapa'),
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            (v_etapa->>'data_prevista')::date,
            v_etapa->>'tipo_acao',
            v_etapa->>'instrucao',
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            COALESCE((v_etapa->>'ordem')::int, 0),
            'pendente',
            v_farmacos,
            v_publico,
            v_etapa->>'tipo_acao' = 'diagnostico' AND COALESCE((v_etapa->>'encerra_prenhas')::boolean, false)
        ) RETURNING id INTO v_etapa_id;

        v_tipo_evento := CASE v_etapa->>'tipo_acao'
            WHEN 'ia' THEN 'IATF'
            WHEN 'diagnostico' THEN 'Palpação'
            ELSE NULL
        END;

        IF v_tipo_evento IS NOT NULL THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento,
                data_evento, status, observacoes, tecnico
            )
            SELECT v_auth_tenant, p_farm_id, a, v_etapa_id, v_tipo_evento,
                   (v_etapa->>'data_prevista')::date, 'pending',
                   (v_etapa->>'nome_etapa') || ' — ' || v_ref_label, v_tecnico
              FROM unnest(p_animais) a;
        END IF;

        IF v_etapa->>'tipo_acao' = 'farmaco' THEN
            IF jsonb_array_length(v_farmacos) > 0 THEN
                FOR v_f IN SELECT * FROM jsonb_array_elements(v_farmacos)
                LOOP
                    v_produto_id := NULLIF(v_f->>'produto_id', '')::uuid;
                    SELECT nome,
                           COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS abate,
                           COALESCE(carencia_leite_dias, 0) AS leite
                      INTO v_prod
                      FROM produtos WHERE id = v_produto_id;
                    v_dose := NULLIF(btrim(COALESCE(v_f->>'dose', '') || ' ' || COALESCE(v_f->>'unidade', '')), '');

                    INSERT INTO sanidade (
                        tenant_id, fazenda_id, animal_id, titulo, tipo, produto, produto_id, dose,
                        data_manejo, status, observacao, veterinario,
                        carencia_dias, carencia_abate_dias, carencia_leite_dias, origem
                    )
                    SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                           COALESCE(v_prod.nome, v_f->>'nome'), v_produto_id, v_dose,
                           (v_etapa->>'data_prevista')::date, 'PENDENTE',
                           'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                               || ' [ETAPA:' || v_etapa_id || ']',
                           v_tecnico,
                           COALESCE(v_prod.abate, 0), COALESCE(v_prod.abate, 0), COALESCE(v_prod.leite, 0),
                           'PROTOCOLO_REPRODUTIVO'
                      FROM unnest(p_animais) a;
                END LOOP;
            ELSE
                -- Sem fármaco informado: mantém o lembrete da etapa (a execução pede o produto).
                INSERT INTO sanidade (
                    tenant_id, fazenda_id, animal_id, titulo, tipo, produto, data_manejo,
                    status, observacao, veterinario, origem
                )
                SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                       NULLIF(SPLIT_PART(COALESCE(v_etapa->>'instrucao', ''), E'\n', 1), ''),
                       (v_etapa->>'data_prevista')::date, 'PENDENTE',
                       'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                           || ' [ETAPA:' || v_etapa_id || ']',
                       v_tecnico, 'PROTOCOLO_REPRODUTIVO'
                  FROM unnest(p_animais) a;
            END IF;
        END IF;
    END LOOP;

    INSERT INTO protocolo_animais (protocolo_id, animal_id, lote_id, status)
    SELECT v_protocolo_id, a.id, a.lote_id, 'ativo'
      FROM animais a
     WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant;

    -- Monta natural: entrar no protocolo é ser exposta ao touro, mesmo sem cobertura vista (REP-02).
    IF p_tipo = 'Monta' THEN
        FOREACH v_animal_id IN ARRAY p_animais LOOP
            PERFORM public.fn_estacao_monta_expor(
                v_auth_tenant, p_farm_id, v_animal_id,
                COALESCE(p_data_inicio, (now() AT TIME ZONE 'America/Sao_Paulo')::date), 'PROTOCOLO');
        END LOOP;
    END IF;

    RETURN jsonb_build_object('success', true, 'protocolo_id', v_protocolo_id, 'animais', v_total_animais);
END;
$function$
;

CREATE OR REPLACE FUNCTION public.fn_sanidade_pendencias_core(p_tenant uuid, p_dias_aviso integer, p_animal_ids uuid[] DEFAULT NULL::uuid[])
 RETURNS TABLE(item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid, lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer, agendado_para date, bloqueia_embarque boolean, fazenda_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := p_tenant;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    p_dias_aviso := GREATEST(0, LEAST(COALESCE(p_dias_aviso, 30), 365));

    RETURN QUERY
    WITH base AS (
        SELECT c.id AS cid, c.nome, c.obrigatoria AS obrig, c.intervalo_dias, c.idade_min_meses, c.idade_max_meses,
               c.mes_campanha, c.bloqueia_embarque AS bloq,
               a.id AS aid, a.fazenda_id AS fid, a.brinco AS br, a.lote_id AS lid, l.nome AS lnome, a.data_nascimento,
               CASE WHEN a.data_nascimento IS NULL THEN NULL
                    ELSE (extract(year FROM age(v_hoje, a.data_nascimento)) * 12
                          + extract(month FROM age(v_hoje, a.data_nascimento)))::int END AS idade_m,
               (SELECT max(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
                   AND (s.animal_id = a.id
                        OR EXISTS (SELECT 1 FROM sanidade_animais sa WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                        OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                            AND NOT EXISTS (SELECT 1 FROM sanidade_animais sb WHERE sb.sanidade_id = s.id)))
                   AND (s.calendario_item_id = c.id
                        OR (c.produto_id IS NOT NULL AND s.produto_id = c.produto_id)
                        -- BOV-B-19: o vínculo (item do calendário ou produto) manda; o texto do título só vale
                        -- para manejo sem vínculo comparável.
                        OR (s.calendario_item_id IS NULL AND (c.produto_id IS NULL OR s.produto_id IS NULL)
                            AND (public.fn_sanidade_norm(s.titulo) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%'
                                 OR public.fn_sanidade_norm(s.produto) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%')))
               ) AS ultima,
               (SELECT min(s.data_manejo)::date FROM sanidade s
                 WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND upper(s.status) = 'PENDENTE'
                   AND s.calendario_item_id = c.id
                   AND (s.animal_id = a.id OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id))
               ) AS agendado
          FROM calendario_sanitario c
          JOIN animais a ON a.tenant_id = c.tenant_id AND a.deleted_at IS NULL
                        AND (CASE WHEN p_animal_ids IS NOT NULL THEN a.id = ANY (p_animal_ids)
                                  ELSE upper(COALESCE(a.status, '')) IN ('ATIVO', 'QUARENTENA') END)
          LEFT JOIN lotes l ON l.id = a.lote_id
         WHERE c.tenant_id = v_tenant AND c.ativo
           AND (c.categoria IS NULL OR public.fn_sanidade_norm(a.categoria::text) = public.fn_sanidade_norm(c.categoria))
           AND (c.sexo IS NULL OR upper(left(COALESCE(a.sexo::text, ''), 1)) = c.sexo)
    ), calc AS (
        SELECT b.*,
               (b.idade_min_meses = 0 AND b.idade_max_meses IS NULL) AS sem_faixa,
               CASE
                 WHEN b.ultima IS NULL THEN NULL
                 WHEN b.intervalo_dias IS NOT NULL THEN b.ultima + b.intervalo_dias
                 WHEN b.mes_campanha IS NOT NULL THEN (
                     SELECT (m.d)::date
                       FROM generate_series(date_trunc('month', b.ultima)::date + interval '1 month',
                                            date_trunc('month', b.ultima)::date + interval '25 months',
                                            interval '1 month') AS m(d)
                      WHERE extract(month FROM m.d)::int = ANY (b.mes_campanha)
                        AND (b.idade_max_meses IS NULL
                             OR (b.data_nascimento IS NOT NULL
                                 AND (extract(year FROM age(m.d::date, b.data_nascimento)) * 12
                                      + extract(month FROM age(m.d::date, b.data_nascimento))) <= b.idade_max_meses))
                      ORDER BY m.d LIMIT 1)
               END AS venc
          FROM base b
    ), sit AS (
        SELECT k.*,
               CASE
                 WHEN k.ultima IS NULL THEN
                      CASE WHEN k.idade_max_meses IS NOT NULL AND k.idade_m IS NOT NULL AND k.idade_m > k.idade_max_meses
                                THEN 'FORA_DO_PRAZO'
                           WHEN k.sem_faixa OR (k.idade_m IS NOT NULL AND k.idade_m >= k.idade_min_meses) THEN 'NUNCA'
                           ELSE NULL END
                 WHEN k.venc IS NULL THEN NULL                 -- dose única já feita (ou sem campanha futura na faixa)
                 WHEN k.venc < v_hoje THEN 'VENCIDA'
                 WHEN k.venc <= v_hoje + p_dias_aviso THEN 'A_VENCER'
                 ELSE NULL END AS sit
          FROM calc k
    )
    SELECT s.cid, s.nome, s.obrig, s.aid, s.br, s.lid, s.lnome, s.ultima,
           CASE WHEN s.ultima IS NULL AND s.data_nascimento IS NOT NULL
                THEN (s.data_nascimento + make_interval(months => s.idade_min_meses))::date
                ELSE s.venc END,
           s.sit, s.idade_m, s.agendado, s.bloq, s.fid
      FROM sit s
     WHERE s.sit IS NOT NULL
     ORDER BY (s.sit = 'FORA_DO_PRAZO') DESC, s.obrig DESC, s.sit, 9 NULLS LAST, s.br;
END $function$
;
