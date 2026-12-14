-- SAN-09 — Calendário sanitário trava o embarque (PCT-21, pendência fechada depois).
-- Item do calendário com "bloqueia_embarque" e pendente (NUNCA, VENCIDA ou FORA_DO_PRAZO) impede criar o romaneio e
-- dar a saída (Em Trânsito). Quem tem permissão de escrita em sanidade libera com justificativa (>= 10 caracteres),
-- gravada no romaneio e em audit_logs. A regra vive no servidor: a tela só mostra o motivo e oferece a liberação.
--  * fn_sanidade_pendencias_core: a mesma conta do calendário, sem checagem de sessão (uso interno, REVOKE do público);
--    com lista de animais ignora o status do animal (no transit o animal já está EM_EMBARQUE).
--  * sanidade_calendario_pendencias vira um invólucro (mesma assinatura): sessão, permissão e fazendas permitidas.
--  * Partiu das definições vivas de process_romaneio_embarque e transit_romaneio (preservado /*pct05-fazenda*/).
-- Aplicar com: npx supabase db query --linked -f supabase/migrations/20261231140000_san09_trava_embarque_calendario.sql

ALTER TABLE public.romaneios
    ADD COLUMN IF NOT EXISTS sanidade_liberacao_motivo text,
    ADD COLUMN IF NOT EXISTS sanidade_liberacao_por uuid,
    ADD COLUMN IF NOT EXISTS sanidade_liberacao_em timestamptz;

DROP FUNCTION IF EXISTS public.sanidade_calendario_pendencias(integer);
CREATE OR REPLACE FUNCTION public.fn_sanidade_pendencias_core(p_tenant uuid, p_dias_aviso integer, p_animal_ids uuid[] DEFAULT NULL)
RETURNS TABLE (item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid,
               lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer,
               agendado_para date, bloqueia_embarque boolean, fazenda_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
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
                        OR public.fn_sanidade_norm(s.titulo) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%'
                        OR public.fn_sanidade_norm(s.produto) LIKE '%' || public.fn_sanidade_norm(c.titulo_busca) || '%')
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
END $function$;

REVOKE ALL ON FUNCTION public.fn_sanidade_pendencias_core(uuid, integer, uuid[]) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.sanidade_calendario_pendencias(p_dias_aviso integer DEFAULT 30)
RETURNS TABLE (item_id uuid, item_nome text, obrigatoria boolean, animal_id uuid, brinco text, lote_id uuid,
               lote_nome text, ultima_aplicacao date, vencimento date, situacao text, idade_meses integer,
               agendado_para date, bloqueia_embarque boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a sanidade.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT k.item_id, k.item_nome, k.obrigatoria, k.animal_id, k.brinco, k.lote_id, k.lote_nome, k.ultima_aplicacao,
           k.vencimento, k.situacao, k.idade_meses, k.agendado_para, k.bloqueia_embarque
      FROM public.fn_sanidade_pendencias_core(v_tenant, p_dias_aviso, NULL) k
     WHERE auth_helpers.pode_fazenda(k.fazenda_id);
END $function$;

REVOKE ALL ON FUNCTION public.sanidade_calendario_pendencias(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_calendario_pendencias(integer) TO authenticated;

-- Só o que bloqueia embarque, para os animais informados.
CREATE OR REPLACE FUNCTION public.fn_sanidade_bloqueios_embarque(p_tenant uuid, p_animal_ids uuid[])
RETURNS TABLE (animal_id uuid, brinco text, item_nome text, situacao text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
    SELECT k.animal_id, k.brinco, k.item_nome, k.situacao
      FROM public.fn_sanidade_pendencias_core(p_tenant, 0, p_animal_ids) k
     WHERE k.bloqueia_embarque AND k.situacao IN ('NUNCA', 'VENCIDA', 'FORA_DO_PRAZO');
$$;
REVOKE ALL ON FUNCTION public.fn_sanidade_bloqueios_embarque(uuid, uuid[]) FROM PUBLIC, anon, authenticated;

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

        IF v_tipo_destino IN ('ABATE', 'VENDA') AND EXISTS (
            SELECT 1 FROM sanidade s
            WHERE s.tenant_id = v_auth_tenant
              AND s.deleted_at IS NULL
              AND s.status = 'REALIZADO'
              AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
              AND s.data_manejo
                  + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
                  >= CURRENT_DATE
              AND (
                    s.animal_id = v_animal_id
                 OR EXISTS (SELECT 1 FROM sanidade_animais sa
                            WHERE sa.sanidade_id = s.id AND sa.animal_id = v_animal_id)
                 OR (s.animal_id IS NULL
                     AND s.lote_id IS NOT NULL AND s.lote_id = v_animal_row.lote_id
                     AND NOT EXISTS (SELECT 1 FROM sanidade_animais sa2 WHERE sa2.sanidade_id = s.id))
              )
        ) THEN
            RAISE EXCEPTION 'Bloqueio sanitário: o animal % (Brinco: %) está em período de carência de abate ativo e não pode ser embarcado.',
                v_animal_id, v_animal_row.brinco;
        END IF;
    END LOOP;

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

    -- codigo fica por conta do default da coluna (RM-AAAA-NNNN); a GTA vai em gta_numero.
    INSERT INTO romaneios (
        tenant_id, fazenda_id, comprador, comprador_cnpj, destino,
        data, status, animais_qtd, valor_estimado, nfe, gta_numero, gta_serie,
        placa, motorista, preco_por_arroba, tipo_veiculo, observacoes,
        especie_id, aptidao_id, tipo_destino
    ) VALUES (
        v_auth_tenant,
        p_fazenda_id,
        v_comprador,
        nullif(btrim(p_payload->'formData'->>'comprador_cnpj'), ''),
        v_destino,
        COALESCE((p_payload->'formData'->>'data_embarque')::DATE, CURRENT_DATE),
        'Pendente',
        v_qtd,
        v_valor,
        nullif(btrim(p_payload->'formData'->>'nfe_numero'), ''),
        v_gta,
        v_serie,
        nullif(btrim(p_payload->'formData'->>'placa_veiculo'), ''),
        nullif(btrim(p_payload->'formData'->>'motorista'), ''),
        v_preco,
        COALESCE(nullif(p_payload->'formData'->>'tipo_veiculo', ''), 'TRUCK'),
        nullif(btrim(p_payload->'formData'->>'observacoes'), ''),
        p_payload->>'especie_id',
        p_payload->>'aptidao_id',
        v_tipo_destino
    ) RETURNING id INTO v_romaneio_id;

    IF v_just IS NOT NULL THEN
        UPDATE romaneios
           SET sanidade_liberacao_motivo = v_just, sanidade_liberacao_por = auth.uid(), sanidade_liberacao_em = now()
         WHERE id = v_romaneio_id;
        PERFORM public.fn_alcada_audita(v_auth_tenant, 'romaneios', v_romaneio_id, 'LIBERACAO_SANITARIA',
            'Embarque liberado com pendência sanitária: ' || left(v_bloq, 300) || ' — ' || v_just,
            NULL, jsonb_build_object('animais', v_bloq_qtd, 'justificativa', v_just));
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

CREATE OR REPLACE FUNCTION public.transit_romaneio(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar a saída de romaneios.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- SAN-09: a pendência pode ter surgido depois de criado o romaneio; sem liberação gravada, não sai.
    IF NOT EXISTS (SELECT 1 FROM romaneios WHERE id = p_id AND tenant_id = v_auth_tenant
                    AND sanidade_liberacao_motivo IS NOT NULL)
       AND EXISTS (SELECT 1 FROM public.fn_sanidade_bloqueios_embarque(
                       v_auth_tenant,
                       ARRAY(SELECT ra.animal_id FROM romaneios_animais ra WHERE ra.romaneio_id = p_id))) THEN
        RAISE EXCEPTION 'Bloqueio sanitário (calendário): há animal com manejo obrigatório pendente neste romaneio. Regularize o manejo ou cancele e refaça o embarque com justificativa.'
            USING ERRCODE = 'P0001', HINT = 'SANIDADE_BLOQUEIA_EMBARQUE';
    END IF;

    UPDATE romaneios
    SET status = 'Em Trânsito'
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Pendente';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Pendente.';
    END IF;

    UPDATE animais
    SET status = 'EM_TRANSITO'
    WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

REVOKE ALL ON FUNCTION public.process_romaneio_embarque(jsonb, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.process_romaneio_embarque(jsonb, uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.transit_romaneio(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.transit_romaneio(uuid, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
