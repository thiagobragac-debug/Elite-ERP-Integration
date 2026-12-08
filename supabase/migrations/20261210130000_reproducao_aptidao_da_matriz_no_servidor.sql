-- Reprodução: aptidão da matriz conferida no servidor.
--
-- iniciar_protocolo_reprodutivo só exigia "fêmea ATIVA". Uma vaca com toque positivo entrava no
-- lote de IATF, recebia benzoato no D0 e prostaglandina no D7/D8 e abortava. O único aviso de
-- "matriz prenha" ficava no formulário de evento avulso (navegador); o lançamento em lote e o
-- assistente de protocolos não tinham nenhuma trava.
--
-- Regras novas (uma função, usada pelo protocolo e pelo evento de cobertura):
--   PRENHA     último evento conclusivo até a data é um toque "Prenha" (parto, aborto ou toque
--              "Vazia" posteriores liberam). Toque positivo com mais de 330 dias sem desfecho
--              deixa de bloquear: a gestação já acabou e só falta lançar o parto.
--   POS_PARTO  parto ou aborto há menos de N dias (padrão 30: involução uterina).
--   IDADE      novilha abaixo de N meses (padrão 12), quando a data de nascimento é conhecida.
--   PESO       abaixo de N kg (padrão 0 = desligado; cada fazenda define conforme a raça,
--              em geral 60 a 65% do peso adulto).
--
-- Os três números ficam em fazendas.configuracoes.pecuaria da primeira fazenda do tenant, como os
-- demais parâmetros da pecuária: diasMinimosPosParto, idadeMinimaCoberturaMeses,
-- pesoMinimoCoberturaKg. Valor ausente ou fora da faixa usa o padrão.
--
-- Onde vale:
--   * iniciar_protocolo_reprodutivo: as quatro regras, na data de início do protocolo.
--   * register_reproduction_event (evento avulso e lançamento em lote), só em cobertura NOVA e
--     concluída: Monta recusa PRENHA; IATF recusa as quatro. Editar evento antigo continua livre.
--   * As etapas de protocolo não passam por register_reproduction_event: quem já foi aceito no
--     protocolo segue o fluxo dele.
--
-- As duas funções abaixo são a definição em produção (lida do banco em 2026-12-07) com o bloco
-- de conferência inserido; nada mais foi alterado nelas.
--
-- Atenção: NUNCA aplicar com "supabase db push".
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

-- ─── 1. Parâmetro numérico da pecuária (primeira fazenda do tenant) ──────────────────────────
CREATE OR REPLACE FUNCTION public.fn_pecuaria_parametro(
    p_tenant uuid, p_chave text, p_min numeric, p_max numeric, p_padrao numeric)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_txt text;
    v_num numeric;
BEGIN
    SELECT f.configuracoes->'pecuaria'->>p_chave INTO v_txt
      FROM fazendas f
     WHERE f.tenant_id = p_tenant
     ORDER BY f.created_at ASC, f.id ASC
     LIMIT 1;
    IF v_txt IS NULL OR v_txt !~ '^[0-9]+(\.[0-9]+)?$' THEN
        RETURN p_padrao;
    END IF;
    v_num := v_txt::numeric;
    IF v_num < p_min OR v_num > p_max THEN
        RETURN p_padrao;
    END IF;
    RETURN v_num;
END;
$function$;

-- ─── 2. Matrizes inaptas para cobertura numa data ────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_matrizes_inaptas_cobertura(
    p_tenant uuid, p_animais uuid[], p_data date,
    p_regras text[] DEFAULT ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO'])
RETURNS TABLE (animal_id uuid, brinco text, motivo text, detalhe text)
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $function$
#variable_conflict use_column
DECLARE
    v_pos_parto int     := public.fn_pecuaria_parametro(p_tenant, 'diasMinimosPosParto', 0, 120, 30)::int;
    v_idade     int     := public.fn_pecuaria_parametro(p_tenant, 'idadeMinimaCoberturaMeses', 0, 48, 12)::int;
    v_peso      numeric := public.fn_pecuaria_parametro(p_tenant, 'pesoMinimoCoberturaKg', 0, 700, 0);
BEGIN
    RETURN QUERY
    WITH sel AS (
        SELECT a.id,
               COALESCE(a.brinco, a.id::text) AS brinco,
               a.data_nascimento,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0)) AS peso
          FROM animais a
         WHERE a.tenant_id = p_tenant AND a.id = ANY (p_animais)
    ),
    conclusivo AS (
        -- Último evento que decide a situação da matriz até a data.
        SELECT DISTINCT ON (e.animal_id)
               e.animal_id AS aid, e.tipo_evento, e.resultado, e.data_evento
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = p_tenant
           AND e.animal_id = ANY (p_animais)
           AND e.deleted_at IS NULL
           AND COALESCE(e.status, 'completed') = 'completed'
           AND e.data_evento <= p_data
           AND ((e.tipo_evento = 'Palpação' AND e.resultado IN ('Prenha', 'Vazia'))
                OR e.tipo_evento = 'Parto')
         ORDER BY e.animal_id, e.data_evento DESC, e.created_at DESC
    ),
    parto AS (
        SELECT e.animal_id AS aid, max(e.data_evento) AS data_parto
          FROM eventos_reprodutivos e
         WHERE e.tenant_id = p_tenant
           AND e.animal_id = ANY (p_animais)
           AND e.deleted_at IS NULL
           AND COALESCE(e.status, 'completed') = 'completed'
           AND e.tipo_evento = 'Parto'
           AND e.data_evento <= p_data
         GROUP BY e.animal_id
    )
    SELECT s.id, s.brinco, 'PRENHA'::text,
           'toque positivo em ' || to_char(c.data_evento, 'DD/MM/YYYY')
      FROM sel s JOIN conclusivo c ON c.aid = s.id
     WHERE 'PRENHA' = ANY (p_regras)
       AND c.tipo_evento = 'Palpação' AND c.resultado = 'Prenha'
       AND c.data_evento >= p_data - 330
    UNION ALL
    SELECT s.id, s.brinco, 'POS_PARTO'::text,
           (p_data - p.data_parto)::text || ' dia(s) do parto'
      FROM sel s JOIN parto p ON p.aid = s.id
     WHERE 'POS_PARTO' = ANY (p_regras)
       AND v_pos_parto > 0
       AND (p_data - p.data_parto) < v_pos_parto
    UNION ALL
    SELECT s.id, s.brinco, 'IDADE'::text,
           'nascida em ' || to_char(s.data_nascimento, 'DD/MM/YYYY')
      FROM sel s
     WHERE 'IDADE' = ANY (p_regras)
       AND v_idade > 0
       AND s.data_nascimento IS NOT NULL
       AND p_data < (s.data_nascimento + make_interval(months => v_idade))::date
    UNION ALL
    SELECT s.id, s.brinco, 'PESO'::text,
           round(s.peso)::text || ' kg'
      FROM sel s
     WHERE 'PESO' = ANY (p_regras)
       AND v_peso > 0
       AND s.peso IS NOT NULL
       AND s.peso < v_peso;
END;
$function$;

COMMENT ON FUNCTION public.fn_matrizes_inaptas_cobertura(uuid, uuid[], date, text[]) IS
    'Fêmeas da lista que não podem ser cobertas/protocoladas na data: PRENHA, POS_PARTO, IDADE, PESO.';

-- ─── 3. A mesma conferência em texto, para as mensagens de erro ──────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_matrizes_inaptas_mensagem(
    p_tenant uuid, p_animais uuid[], p_data date, p_regras text[])
RETURNS text
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_pos_parto int     := public.fn_pecuaria_parametro(p_tenant, 'diasMinimosPosParto', 0, 120, 30)::int;
    v_idade     int     := public.fn_pecuaria_parametro(p_tenant, 'idadeMinimaCoberturaMeses', 0, 48, 12)::int;
    v_peso      numeric := public.fn_pecuaria_parametro(p_tenant, 'pesoMinimoCoberturaKg', 0, 700, 0);
    v_msg       text;
BEGIN
    SELECT string_agg(g.rotulo || ': ' || g.lista || CASE WHEN g.total > 12 THEN ' e mais ' || (g.total - 12) ELSE '' END || '.',
                      ' ' ORDER BY g.ordem)
      INTO v_msg
      FROM (
        SELECT CASE i.motivo
                 WHEN 'PRENHA'    THEN 1 WHEN 'POS_PARTO' THEN 2 WHEN 'IDADE' THEN 3 ELSE 4 END AS ordem,
               CASE i.motivo
                 WHEN 'PRENHA'    THEN 'Prenhas (último toque positivo)'
                 WHEN 'POS_PARTO' THEN 'Paridas há menos de ' || v_pos_parto || ' dias'
                 WHEN 'IDADE'     THEN 'Abaixo da idade mínima de ' || v_idade || ' meses'
                 ELSE                  'Abaixo do peso mínimo de ' || round(v_peso) || ' kg'
               END AS rotulo,
               count(*) AS total,
               (SELECT string_agg(x.b, ', ')
                  FROM (SELECT i2.brinco AS b
                          FROM public.fn_matrizes_inaptas_cobertura(p_tenant, p_animais, p_data, p_regras) i2
                         WHERE i2.motivo = i.motivo
                         ORDER BY i2.brinco
                         LIMIT 12) x) AS lista
          FROM public.fn_matrizes_inaptas_cobertura(p_tenant, p_animais, p_data, p_regras) i
         GROUP BY i.motivo
      ) g;
    RETURN v_msg;
END;
$function$;

-- ─── 4. Protocolo reprodutivo: confere a aptidão antes de criar ──────────────────────────────
CREATE OR REPLACE FUNCTION public.iniciar_protocolo_reprodutivo(p_tenant_id uuid, p_farm_id uuid, p_template_id uuid, p_nome text, p_tipo text, p_data_inicio date, p_tecnico_resp text, p_touro_id text, p_data_fim_monta date, p_observacoes text, p_etapas jsonb, p_animais uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant   uuid := auth_helpers.get_auth_tenant();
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
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para iniciar protocolos.';
    END IF;
    IF v_auth_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    IF p_farm_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_farm_id AND tenant_id = v_auth_tenant) THEN
        RAISE EXCEPTION 'Fazenda não pertence ao seu tenant.';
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
            instrucao, obrigatorio, ordem, status, farmacos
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
            v_farmacos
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
                        carencia_dias, carencia_abate_dias, carencia_leite_dias
                    )
                    SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                           COALESCE(v_prod.nome, v_f->>'nome'), v_produto_id, v_dose,
                           (v_etapa->>'data_prevista')::date, 'PENDENTE',
                           'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                               || ' [ETAPA:' || v_etapa_id || ']',
                           v_tecnico,
                           COALESCE(v_prod.abate, 0), COALESCE(v_prod.abate, 0), COALESCE(v_prod.leite, 0)
                      FROM unnest(p_animais) a;
                END LOOP;
            ELSE
                -- Sem fármaco informado: mantém o lembrete da etapa (a execução pede o produto).
                INSERT INTO sanidade (
                    tenant_id, fazenda_id, animal_id, titulo, tipo, produto, data_manejo,
                    status, observacao, veterinario
                )
                SELECT v_auth_tenant, p_farm_id, a, btrim(v_etapa->>'nome_etapa'), 'medicamento',
                       NULLIF(SPLIT_PART(COALESCE(v_etapa->>'instrucao', ''), E'\n', 1), ''),
                       (v_etapa->>'data_prevista')::date, 'PENDENTE',
                       'Protocolo Reprodutivo: ' || btrim(p_nome) || ' ' || v_ref_label
                           || ' [ETAPA:' || v_etapa_id || ']',
                       v_tecnico
                  FROM unnest(p_animais) a;
            END IF;
        END IF;
    END LOOP;

    INSERT INTO protocolo_animais (protocolo_id, animal_id, lote_id, status)
    SELECT v_protocolo_id, a.id, a.lote_id, 'ativo'
      FROM animais a
     WHERE a.id = ANY (p_animais) AND a.tenant_id = v_auth_tenant;

    RETURN jsonb_build_object('success', true, 'protocolo_id', v_protocolo_id, 'animais', v_total_animais);
END;
$function$;

-- ─── 5. Evento de cobertura (avulso e em lote) ───────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_total_custo_repro NUMERIC := 0;
    v_produto JSONB;
    v_sanidade_id UUID;
    v_produto_db RECORD;
    v_custo_unit NUMERIC;
    v_qtd NUMERIC;
    v_tem_produtos BOOLEAN;
    v_substituir BOOLEAN := COALESCE((p_repro_payload->>'substituir_produtos')::BOOLEAN, false);
    v_fazenda UUID := NULLIF(p_insert_payload->>'fazenda_id', '')::UUID;
    v_tipo TEXT := p_repro_payload->>'tipo_evento';
    v_data_evento DATE := (p_repro_payload->>'data_evento')::DATE;
    v_dias INT := NULLIF(p_repro_payload->>'dias_gestacao', '')::INT;
    v_cobertura DATE := NULLIF(p_repro_payload->>'data_cobertura', '')::DATE;
    v_responsavel TEXT;
    v_animal RECORD;
    v_carencia INT;
    v_deposito UUID;
    v_is_storable BOOLEAN;
    v_prod_nome TEXT;
    v_inapta TEXT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar eventos reprodutivos.';
    END IF;

    IF (p_insert_payload->>'tenant_id')::UUID IS NOT NULL AND (p_insert_payload->>'tenant_id')::UUID != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, brinco, sexo, status, deleted_at INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;
    -- Evento reprodutivo é da matriz: fêmea, e viva (animal vendido/morto/excluído não recebe
    -- lançamento novo; a edição de um evento antigo continua permitida).
    IF upper(COALESCE(v_animal.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'O animal % não é fêmea: eventos reprodutivos só podem ser lançados para matrizes.', COALESCE(v_animal.brinco, p_animal_id::text);
    END IF;
    IF p_event_id IS NULL AND (v_animal.deleted_at IS NOT NULL
                               OR upper(COALESCE(v_animal.status, '')) NOT IN ('ATIVO', 'QUARENTENA')) THEN
        RAISE EXCEPTION 'O animal % não está mais no rebanho (status: %); não é possível lançar novo evento.',
            COALESCE(v_animal.brinco, p_animal_id::text), COALESCE(v_animal.status, 'excluído');
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;

    -- Cobertura nova e concluída em matriz inapta. Antes só o formulário avisava (e só para
    -- prenhez); o lançamento em lote e qualquer outra tela passavam direto.
    --   Monta: recusa se o último diagnóstico é Prenha.
    --   IATF : também recusa recém-parida e novilha abaixo da idade/peso mínimos.
    -- Editar um evento antigo continua livre (p_event_id preenchido).
    IF p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND v_tipo IN ('IATF', 'Monta') THEN
        v_inapta := public.fn_matrizes_inaptas_mensagem(
            v_auth_tenant, ARRAY[p_animal_id], v_data_evento,
            CASE WHEN v_tipo = 'IATF'
                 THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']
                 ELSE ARRAY['PRENHA'] END);
        IF v_inapta IS NOT NULL THEN
            RAISE EXCEPTION 'Não é possível lançar % para esta matriz. % Corrija o histórico reprodutivo (toque "Vazia", parto ou aborto) antes de uma nova cobertura.',
                CASE WHEN v_tipo = 'IATF' THEN 'a inseminação' ELSE 'a monta' END, v_inapta;
        END IF;
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > 300) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a 300).';
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > 90) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
    END IF;

    IF v_cobertura IS NULL THEN
        IF v_tipo IN ('IATF', 'Monta') THEN
            v_cobertura := v_data_evento;
        ELSIF v_tipo = 'Palpação' AND p_resultado = 'Prenha' THEN
            IF v_dias IS NOT NULL AND v_dias > 0 THEN
                v_cobertura := v_data_evento - v_dias;
            ELSE
                SELECT data_evento INTO v_cobertura
                  FROM eventos_reprodutivos
                 WHERE animal_id = p_animal_id
                   AND tenant_id = v_auth_tenant
                   AND deleted_at IS NULL
                   AND tipo_evento IN ('IATF', 'Monta')
                   AND COALESCE(status, 'completed') = 'completed'
                   AND data_evento <= v_data_evento
                   AND data_evento >= v_data_evento - 330
                   AND (v_event_id IS NULL OR id <> v_event_id)
                 ORDER BY data_evento DESC
                 LIMIT 1;
            END IF;
        END IF;
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0),
                   is_storable, nome
              INTO v_custo_unit, v_is_storable, v_prod_nome
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            -- Baixa de estoque só acontece com depósito: sem ele o fármaco seria "aplicado" sem sair do estoque.
            IF v_is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o fármaco "%" para dar baixa no estoque.', COALESCE(v_prod_nome, 'selecionado');
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    IF v_event_id IS NOT NULL AND v_substituir THEN
        PERFORM public.reproducao_estornar_produtos(v_event_id, v_auth_tenant);
    END IF;

    IF v_event_id IS NOT NULL THEN
        UPDATE eventos_reprodutivos
        SET
            tipo_evento = v_tipo,
            status = p_repro_payload->>'status',
            resultado = p_repro_payload->>'resultado',
            ecc = NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            touro = p_repro_payload->>'touro',
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            custo = CASE WHEN v_tem_produtos OR v_substituir THEN v_total_custo_repro ELSE custo END,
            dias_gestacao = v_dias,
            tecnico = p_repro_payload->>'tecnico',
            partida_semen = p_repro_payload->>'partida_semen',
            metodo_diagnostico = p_repro_payload->>'metodo_diagnostico',
            numero_fetos = p_repro_payload->>'numero_fetos',
            peso_nascimento = NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            retencao_placenta = COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            dificuldade_parto = NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            teat_sealant = COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            periodo_secagem = NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            sexo_cria = p_repro_payload->>'sexo_cria',
            id_cria = p_repro_payload->>'id_cria'
        WHERE id = v_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
        END IF;
    ELSE
        INSERT INTO eventos_reprodutivos (
            animal_id, tipo_evento, status, resultado, ecc, touro, observacoes,
            data_evento, data_cobertura, data_parto_previsto, custo,
            dias_gestacao, tecnico, partida_semen, metodo_diagnostico, numero_fetos,
            peso_nascimento, retencao_placenta, dificuldade_parto, teat_sealant,
            periodo_secagem, sexo_cria, id_cria,
            tenant_id, fazenda_id
        )
        VALUES (
            p_animal_id,
            v_tipo,
            COALESCE(p_repro_payload->>'status', 'completed'),
            p_repro_payload->>'resultado',
            NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            p_repro_payload->>'touro',
            p_repro_payload->>'observacoes',
            v_data_evento,
            v_cobertura,
            NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            v_total_custo_repro,
            v_dias,
            p_repro_payload->>'tecnico',
            p_repro_payload->>'partida_semen',
            p_repro_payload->>'metodo_diagnostico',
            p_repro_payload->>'numero_fetos',
            NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            p_repro_payload->>'sexo_cria',
            p_repro_payload->>'id_cria',
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    IF v_tipo = 'Parto'
       AND COALESCE(p_repro_payload->>'resultado', '') <> 'Aborto'
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
       AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL THEN
        PERFORM public.reproducao_criar_bezerro(p_animal_id, v_auth_tenant, p_repro_payload, v_data_evento);
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS carencia_abate,
                   COALESCE(carencia_leite_dias, 0) AS carencia_leite
              INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);
            v_carencia := COALESCE(v_produto_db.carencia_abate, 0);
            v_deposito := NULLIF(v_produto->>'deposito_id', '')::UUID;

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            -- A carência do produto vale para a matriz tratada (abate e leite), como no manejo sanitário.
            INSERT INTO sanidade (
                produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id,
                tipo, titulo, carencia_dias, carencia_abate_dias, carencia_leite_dias, deposito_id, veterinario
            ) VALUES (
                COALESCE(v_produto_db.nome, 'Produto'),
                v_produto_db.id,
                v_qtd || ' un',
                v_data_evento,
                p_animal_id,
                'REALIZADO',
                'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                v_auth_tenant,
                v_fazenda,
                'medicamento',
                'Manejo reprodutivo — ' || COALESCE(v_tipo, 'evento'),
                v_carencia, v_carencia, COALESCE(v_produto_db.carencia_leite, 0),
                v_deposito,
                NULLIF(p_repro_payload->>'tecnico', '')
            ) RETURNING id INTO v_sanidade_id;

            INSERT INTO sanidade_animais (
                sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
            ) VALUES (
                v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
            );

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, v_deposito, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
            END IF;
        END LOOP;
    END IF;

    RETURN v_event_id;
END;
$function$;
