-- Protocolos IATF/sanitários e Reprodução: execução transacional, fármacos, resultado do
-- diagnóstico, cancelamento em cascata, templates atômicos e regras do servidor.
--
-- NÃO APLICADA: o responsável valida e aplica (nunca `supabase db push`;
-- usar `supabase db query --linked -f`). Idempotente (CREATE OR REPLACE / IF NOT EXISTS).
-- Dependências: 20261207104000, 20261207106000, 20261207108000, 20261207109000 (já aplicadas).
-- É independente da 20261208150000 (carência/GMD/confinamento).
--
-- O que muda
--  1) Esquema: protocolo_animais.status (ativo|excluido|cancelado) + motivo/etapa de saída;
--     protocolo_etapas.farmacos (jsonb: nome, dose, unidade, produto_id); protocolos_reprodutivos
--     ganha data_conclusao / cancelado_em / motivo_cancelamento.
--  2) iniciar_protocolo_reprodutivo: só fêmeas ATIVAS, vivas, que não estejam em outro protocolo
--     ativo; guarda fármacos da etapa e cria a sanidade PENDENTE já com produto/dose/carência;
--     p_touro_id passa a ser TEXT (o formulário manda o nome do touro e o uuid quebrava).
--  3) executar_etapa_protocolo (NOVA): conclui a etapa numa transação (eventos, resultado do
--     diagnóstico, fármacos com baixa de estoque via register_health_event, animais pulados
--     saem das etapas seguintes, reagendamento, conclusão do protocolo).
--  4) cancelar_protocolo_reprodutivo (NOVA): cancela em cascata agenda reprodutiva e sanidade.
--  5) salvar_protocolo_template (NOVA): cria/edita template e etapas de forma atômica, com tenant.
--  6) Policy de leitura dos templates do sistema (tenant_id NULL) para os tenants.
--  7) Reprodução: pasto do bezerro, lote da cria sem barrar o parto, vínculo do touro por animal,
--     carência/depósito dos fármacos, validação de fêmea viva, recalcular_fase_reprodutiva
--     versionada (já existia no banco, mas não nas migrations).

DO $guard$
BEGIN
    IF to_regprocedure('public.fn_pode_modulo(text,text)') IS NULL THEN
        RAISE EXCEPTION 'fn_pode_modulo não existe.';
    END IF;
    IF to_regprocedure('public.register_health_event(json,uuid,uuid)') IS NULL THEN
        RAISE EXCEPTION 'register_health_event não existe.';
    END IF;
END
$guard$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1) Esquema
-- ─────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.protocolo_animais
    ADD COLUMN IF NOT EXISTS status         text NOT NULL DEFAULT 'ativo',
    ADD COLUMN IF NOT EXISTS motivo_saida   text,
    ADD COLUMN IF NOT EXISTS etapa_saida_id uuid;

DO $chk$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_protocolo_animais_status') THEN
        ALTER TABLE public.protocolo_animais
            ADD CONSTRAINT chk_protocolo_animais_status CHECK (status IN ('ativo', 'excluido', 'cancelado'));
    END IF;
END
$chk$;

COMMENT ON COLUMN public.protocolo_animais.status IS
    'ativo = segue as próximas etapas; excluido = pulado numa etapa obrigatória (não recebe as seguintes); cancelado = protocolo cancelado.';

ALTER TABLE public.protocolo_etapas
    ADD COLUMN IF NOT EXISTS farmacos jsonb NOT NULL DEFAULT '[]'::jsonb;
COMMENT ON COLUMN public.protocolo_etapas.farmacos IS
    'Fármacos planejados da etapa: [{nome, dose, unidade, produto_id}]. A baixa de estoque ocorre na execução.';

ALTER TABLE public.protocolos_reprodutivos
    ADD COLUMN IF NOT EXISTS data_conclusao      date,
    ADD COLUMN IF NOT EXISTS cancelado_em        timestamptz,
    ADD COLUMN IF NOT EXISTS motivo_cancelamento text;

CREATE INDEX IF NOT EXISTS idx_protocolo_animais_animal_ativo
    ON public.protocolo_animais (animal_id) WHERE status = 'ativo';

-- ─────────────────────────────────────────────────────────────────────────────
-- 6) Templates do sistema (tenant_id NULL) legíveis por todos os tenants
--    (a policy de SELECT só enxergava tenant_id = tenant da sessão e o passo 1 do
--    "Novo Protocolo" ficava sem os modelos do sistema).
-- ─────────────────────────────────────────────────────────────────────────────
DROP POLICY IF EXISTS protocolo_templates_select_sistema ON public.protocolo_templates;
CREATE POLICY protocolo_templates_select_sistema ON public.protocolo_templates
    FOR SELECT TO authenticated
    USING (tenant_id IS NULL AND is_sistema);

-- ─────────────────────────────────────────────────────────────────────────────
-- 2) iniciar_protocolo_reprodutivo
--    A assinatura muda (p_touro_id uuid -> text): remove a antiga antes.
-- ─────────────────────────────────────────────────────────────────────────────
DROP FUNCTION IF EXISTS public.iniciar_protocolo_reprodutivo(uuid, uuid, uuid, text, text, date, text, uuid, date, text, jsonb, uuid[]);

CREATE OR REPLACE FUNCTION public.iniciar_protocolo_reprodutivo(
    p_tenant_id       uuid,
    p_farm_id         uuid,
    p_template_id     uuid,
    p_nome            text,
    p_tipo            text,
    p_data_inicio     date,
    p_tecnico_resp    text,
    p_touro_id        text,
    p_data_fim_monta  date,
    p_observacoes     text,
    p_etapas          jsonb,
    p_animais         uuid[]
) RETURNS jsonb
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

REVOKE ALL ON FUNCTION public.iniciar_protocolo_reprodutivo(uuid, uuid, uuid, text, text, date, text, text, date, text, jsonb, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.iniciar_protocolo_reprodutivo(uuid, uuid, uuid, text, text, date, text, text, date, text, jsonb, uuid[]) TO authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3) executar_etapa_protocolo — execução transacional da etapa
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.executar_etapa_protocolo(
    p_etapa_id        uuid,
    p_tenant_id       uuid,
    p_fazenda_id      uuid,
    p_data_realizada  date,
    p_notas           text,
    p_aplicados       uuid[],
    p_pulados         jsonb   DEFAULT '[]'::jsonb,   -- [{animal_id, motivo}]
    p_resultados      jsonb   DEFAULT '{}'::jsonb,   -- {"<animal_id>": "Prenha" | "Vazia"} (diagnóstico)
    p_farmacos        jsonb   DEFAULT NULL,          -- [{nome, dose, unidade, produto_id, deposito_id}]
    p_reagendar       boolean DEFAULT false
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant        uuid := auth_helpers.get_auth_tenant();
    v_hoje          date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_etapa         RECORD;
    v_ativos        uuid[];
    v_aplicados     uuid[];
    v_pulados_ids   uuid[];
    v_animal        uuid;
    v_tipo_evento   text;
    v_diag          boolean;
    v_res           text;
    v_motivo        text;
    v_n             int;
    v_cobertura     date;
    v_farm          jsonb;
    v_payload       json;
    v_fazenda       uuid;
    v_restantes     int;
    v_ativos_rest   int;
    v_concluido     boolean := false;
    v_ref           text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para executar etapas de protocolo.';
    END IF;
    IF v_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT e.id, e.protocolo_id, e.nome_etapa, e.dia_relativo, e.data_prevista, e.tipo_acao,
           e.obrigatorio, e.ordem, e.status AS etapa_status, e.farmacos,
           p.nome AS prot_nome, p.status AS prot_status, p.fazenda_id AS prot_fazenda,
           p.tecnico_resp, p.data_inicio AS prot_inicio
      INTO v_etapa
      FROM protocolo_etapas e
      JOIN protocolos_reprodutivos p ON p.id = e.protocolo_id
     WHERE e.id = p_etapa_id AND p.tenant_id = v_tenant
       FOR UPDATE OF e;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa não encontrada.';
    END IF;
    IF v_etapa.prot_status <> 'ativo' THEN
        RAISE EXCEPTION 'O protocolo não está ativo (status: %).', v_etapa.prot_status;
    END IF;
    IF v_etapa.etapa_status <> 'pendente' THEN
        RAISE EXCEPTION 'Etapa já foi executada ou cancelada por outro usuário.';
    END IF;
    IF p_data_realizada IS NULL THEN
        RAISE EXCEPTION 'Informe a data de realização.';
    END IF;
    IF p_data_realizada > v_hoje THEN
        RAISE EXCEPTION 'Data futura não permitida (%). Execute a etapa no dia em que ela acontecer.', p_data_realizada;
    END IF;
    IF p_data_realizada < v_etapa.prot_inicio THEN
        RAISE EXCEPTION 'A data de realização não pode ser anterior ao início do protocolo (%).', v_etapa.prot_inicio;
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_etapas x
                WHERE x.protocolo_id = v_etapa.protocolo_id AND x.ordem < v_etapa.ordem
                  AND x.status = 'pendente' AND x.obrigatorio) THEN
        RAISE EXCEPTION 'Execute antes as etapas anteriores do protocolo.';
    END IF;

    v_fazenda := COALESCE(p_fazenda_id, v_etapa.prot_fazenda);
    v_diag := v_etapa.tipo_acao = 'diagnostico';
    v_ref  := '[PROTOCOLO:' || v_etapa.protocolo_id || ']';
    v_tipo_evento := CASE v_etapa.tipo_acao WHEN 'ia' THEN 'IATF' WHEN 'diagnostico' THEN 'Palpação' ELSE 'Protocolo' END;

    -- Animal que saiu do rebanho (vendido, morto, excluído...) sai do protocolo: não entra na lista
    -- e não deixa agenda pendente para trás.
    UPDATE protocolo_animais pa
       SET status = 'excluido', motivo_saida = 'Saiu do rebanho', etapa_saida_id = p_etapa_id,
           observacoes = 'Saiu do rebanho antes da etapa "' || v_etapa.nome_etapa || '"'
      FROM animais a
     WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo'
       AND a.id = pa.animal_id
       AND (a.deleted_at IS NOT NULL OR upper(COALESCE(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA'));
    UPDATE eventos_reprodutivos ev SET deleted_at = now()
     WHERE ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed'
       AND ev.protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = v_etapa.protocolo_id)
       AND ev.animal_id IN (SELECT animal_id FROM protocolo_animais
                             WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                               AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');
    UPDATE sanidade s SET status = 'CANCELADO', updated_at = now()
     WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
       AND s.observacao LIKE '%' || v_ref || '%'
       AND s.animal_id IN (SELECT animal_id FROM protocolo_animais
                            WHERE protocolo_id = v_etapa.protocolo_id AND status = 'excluido'
                              AND etapa_saida_id = p_etapa_id AND motivo_saida = 'Saiu do rebanho');

    -- Animais ainda no protocolo × listas informadas.
    SELECT COALESCE(array_agg(pa.animal_id), ARRAY[]::uuid[]) INTO v_ativos
      FROM protocolo_animais pa WHERE pa.protocolo_id = v_etapa.protocolo_id AND pa.status = 'ativo';

    SELECT COALESCE(array_agg(DISTINCT x), ARRAY[]::uuid[]) INTO v_aplicados
      FROM unnest(COALESCE(p_aplicados, ARRAY[]::uuid[])) x WHERE x IS NOT NULL;
    SELECT COALESCE(array_agg(DISTINCT (e->>'animal_id')::uuid), ARRAY[]::uuid[]) INTO v_pulados_ids
      FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
     WHERE NULLIF(e->>'animal_id', '') IS NOT NULL;

    IF EXISTS (SELECT 1 FROM unnest(v_aplicados) x WHERE x <> ALL (v_ativos))
       OR EXISTS (SELECT 1 FROM unnest(v_pulados_ids) x WHERE x <> ALL (v_ativos)) THEN
        RAISE EXCEPTION 'A lista contém animais que não estão mais ativos neste protocolo. Atualize a tela.';
    END IF;
    IF v_aplicados && v_pulados_ids THEN
        RAISE EXCEPTION 'Um animal não pode ser aplicado e pulado ao mesmo tempo.';
    END IF;
    IF EXISTS (SELECT 1 FROM unnest(v_ativos) x WHERE x <> ALL (v_aplicados) AND x <> ALL (v_pulados_ids)) THEN
        RAISE EXCEPTION 'Todos os animais ativos do protocolo precisam ser marcados como aplicados ou pulados.';
    END IF;

    -- Diagnóstico: resultado obrigatório por animal.
    IF v_diag THEN
        FOREACH v_animal IN ARRAY v_aplicados LOOP
            IF COALESCE(p_resultados->>(v_animal::text), '') NOT IN ('Prenha', 'Vazia') THEN
                RAISE EXCEPTION 'Informe o resultado (Prenha ou Vazia) de todos os animais diagnosticados.';
            END IF;
        END LOOP;
    END IF;

    -- Fármacos (etapa de fármaco): produto/dose do que foi realmente aplicado.
    IF v_etapa.tipo_acao = 'farmaco' THEN
        v_farm := CASE WHEN p_farmacos IS NOT NULL AND jsonb_typeof(p_farmacos) = 'array'
                            AND jsonb_array_length(p_farmacos) > 0
                       THEN p_farmacos ELSE v_etapa.farmacos END;
        IF cardinality(v_aplicados) > 0 AND (v_farm IS NULL OR jsonb_array_length(v_farm) = 0) THEN
            RAISE EXCEPTION 'Informe o fármaco (produto, dose e depósito) aplicado nesta etapa.';
        END IF;

        -- Lembretes PENDENTES desta etapa saem de cena (aplicados ganham registro real abaixo;
        -- pulados ficam cancelados). Só status: excluir logicamente exigiria permissão 'delete'.
        UPDATE sanidade s
           SET status = 'CANCELADO', updated_at = now()
         WHERE s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || p_etapa_id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = v_etapa.nome_etapa));

        IF cardinality(v_aplicados) > 0 THEN
            IF v_fazenda IS NULL THEN
                RAISE EXCEPTION 'O protocolo não tem fazenda definida; selecione uma fazenda.';
            END IF;
            SELECT json_agg(json_build_object(
                       'animal_id',    a,
                       'titulo',       v_etapa.nome_etapa,
                       'tipo',         'medicamento',
                       'status',       'REALIZADO',
                       'data_manejo',  p_data_realizada,
                       'produto',      f->>'nome',
                       'produto_id',   NULLIF(f->>'produto_id', ''),
                       'dose',         NULLIF(btrim(COALESCE(f->>'dose', '') || ' ' || COALESCE(f->>'unidade', '')), ''),
                       'deposito_id',  NULLIF(f->>'deposito_id', ''),
                       'veterinario',  v_etapa.tecnico_resp,
                       'observacao',   'Protocolo Reprodutivo: ' || v_etapa.prot_nome || ' ' || v_ref
                                       || ' [ETAPA:' || p_etapa_id || '] (executada)'))
              INTO v_payload
              FROM unnest(v_aplicados) a
             CROSS JOIN jsonb_array_elements(v_farm) f
             WHERE btrim(COALESCE(f->>'nome', '')) <> '';
            IF v_payload IS NOT NULL THEN
                -- baixa de estoque, custo e carência por animal (mesma regra do manejo sanitário)
                PERFORM public.register_health_event(v_payload, v_tenant, v_fazenda);
            END IF;
        END IF;
    END IF;

    -- Aplicados: conclui o evento agendado ou cria o evento realizado.
    FOREACH v_animal IN ARRAY v_aplicados LOOP
        v_res := CASE WHEN v_diag THEN p_resultados->>(v_animal::text) END;

        v_cobertura := NULL;
        IF v_diag AND v_res = 'Prenha' THEN
            SELECT max(ev.data_evento) INTO v_cobertura
              FROM eventos_reprodutivos ev
              JOIN protocolo_etapas pe ON pe.id = ev.protocolo_etapa_id
             WHERE ev.animal_id = v_animal AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL
               AND ev.tipo_evento IN ('IATF', 'Monta') AND COALESCE(ev.status, 'completed') = 'completed'
               AND pe.protocolo_id = v_etapa.protocolo_id AND ev.data_evento <= p_data_realizada;
        END IF;

        UPDATE eventos_reprodutivos
           SET status = 'completed',
               data_evento = p_data_realizada,
               resultado = COALESCE(v_res, resultado),
               data_cobertura = CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada
                                     ELSE COALESCE(v_cobertura, data_cobertura) END,
               dias_gestacao = CASE WHEN v_cobertura IS NOT NULL THEN p_data_realizada - v_cobertura ELSE dias_gestacao END,
               data_parto_previsto = CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + 285 ELSE data_parto_previsto END,
               tecnico = COALESCE(tecnico, v_etapa.tecnico_resp)
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';
        GET DIAGNOSTICS v_n = ROW_COUNT;

        IF v_n = 0 THEN
            INSERT INTO eventos_reprodutivos (
                tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento, data_evento,
                status, resultado, observacoes, tecnico, data_cobertura, dias_gestacao, data_parto_previsto
            ) VALUES (
                v_tenant, v_fazenda, v_animal, p_etapa_id, v_tipo_evento, p_data_realizada,
                'completed', v_res,
                'Etapa "' || v_etapa.nome_etapa || '" do protocolo "' || v_etapa.prot_nome || '" ' || v_ref,
                v_etapa.tecnico_resp,
                CASE WHEN v_etapa.tipo_acao = 'ia' THEN p_data_realizada ELSE v_cobertura END,
                CASE WHEN v_cobertura IS NOT NULL THEN p_data_realizada - v_cobertura END,
                CASE WHEN v_cobertura IS NOT NULL THEN v_cobertura + 285 END
            );
        END IF;

        IF v_diag THEN
            UPDATE protocolo_animais
               SET resultado_final = v_res, data_diagnostico = p_data_realizada
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);
        END IF;
    END LOOP;

    -- Pulados: descarta o evento desta etapa; em etapa obrigatória o animal sai do protocolo
    -- (não recebe as etapas seguintes: vaca sem implante no D0 não deve receber D8/IA).
    FOREACH v_animal IN ARRAY v_pulados_ids LOOP
        SELECT NULLIF(btrim(e->>'motivo'), '') INTO v_motivo
          FROM jsonb_array_elements(COALESCE(NULLIF(p_pulados, 'null'::jsonb), '[]'::jsonb)) e
         WHERE (e->>'animal_id')::uuid = v_animal LIMIT 1;
        v_motivo := COALESCE(v_motivo, 'Outro');

        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND animal_id = v_animal AND tenant_id = v_tenant
           AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed';

        IF v_etapa.obrigatorio THEN
            UPDATE protocolo_animais
               SET status = 'excluido', motivo_saida = v_motivo, etapa_saida_id = p_etapa_id,
                   observacoes = 'Pulado na etapa "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;

            UPDATE eventos_reprodutivos SET deleted_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND deleted_at IS NULL
               AND COALESCE(status, 'pending') <> 'completed'
               AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas
                                           WHERE protocolo_id = v_etapa.protocolo_id AND ordem > v_etapa.ordem);

            UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
             WHERE animal_id = v_animal AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL
               AND observacao LIKE '%' || v_ref || '%';
        ELSE
            UPDATE protocolo_animais
               SET observacoes = 'Pulado (etapa opcional) "' || v_etapa.nome_etapa || '" — motivo: ' || v_motivo
             WHERE protocolo_id = v_etapa.protocolo_id AND animal_id = v_animal;
        END IF;
    END LOOP;

    -- Etapa realizada.
    UPDATE protocolo_etapas
       SET status = 'realizada', data_realizada = p_data_realizada, notas = NULLIF(btrim(COALESCE(p_notas, '')), '')
     WHERE id = p_etapa_id;

    -- Etapa atrasada: reagenda as seguintes mantendo os intervalos entre elas.
    IF p_reagendar AND p_data_realizada > v_etapa.data_prevista THEN
        UPDATE protocolo_etapas e
           SET data_prevista = GREATEST(p_data_realizada, p_data_realizada + (e.dia_relativo - v_etapa.dia_relativo))
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem;

        UPDATE eventos_reprodutivos ev
           SET data_evento = e.data_prevista
          FROM protocolo_etapas e
         WHERE ev.protocolo_etapa_id = e.id AND e.protocolo_id = v_etapa.protocolo_id
           AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND ev.tenant_id = v_tenant AND ev.deleted_at IS NULL AND COALESCE(ev.status, 'pending') <> 'completed';

        UPDATE sanidade s
           SET data_manejo = e.data_prevista, updated_at = now()
          FROM protocolo_etapas e
         WHERE e.protocolo_id = v_etapa.protocolo_id AND e.status = 'pendente' AND e.ordem > v_etapa.ordem
           AND s.tenant_id = v_tenant AND s.status = 'PENDENTE' AND s.deleted_at IS NULL
           AND (s.observacao LIKE '%[ETAPA:' || e.id || ']%'
                OR (s.observacao LIKE '%' || v_ref || '%' AND s.observacao NOT LIKE '%[ETAPA:%'
                    AND s.titulo = e.nome_etapa));
    END IF;

    -- Conclusão do protocolo: última etapa feita ou nenhum animal restante.
    SELECT count(*) INTO v_restantes FROM protocolo_etapas
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
    SELECT count(*) INTO v_ativos_rest FROM protocolo_animais
     WHERE protocolo_id = v_etapa.protocolo_id AND status = 'ativo';
    IF v_restantes = 0 OR v_ativos_rest = 0 THEN
        UPDATE protocolo_etapas SET status = 'cancelada'
         WHERE protocolo_id = v_etapa.protocolo_id AND status = 'pendente';
        UPDATE protocolos_reprodutivos
           SET status = 'concluido', data_conclusao = p_data_realizada
         WHERE id = v_etapa.protocolo_id;
        v_concluido := true;
    END IF;

    RETURN jsonb_build_object(
        'success', true,
        'aplicados', cardinality(v_aplicados),
        'pulados', cardinality(v_pulados_ids),
        'protocolo_concluido', v_concluido
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.executar_etapa_protocolo(uuid, uuid, uuid, date, text, uuid[], jsonb, jsonb, jsonb, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.executar_etapa_protocolo(uuid, uuid, uuid, date, text, uuid[], jsonb, jsonb, jsonb, boolean) TO authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4) cancelar_protocolo_reprodutivo — cancelamento em cascata
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.cancelar_protocolo_reprodutivo(
    p_protocolo_id uuid,
    p_tenant_id    uuid,
    p_motivo       text DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := auth_helpers.get_auth_tenant();
    v_status   text;
    v_eventos  int;
    v_sanidade int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar protocolos.';
    END IF;
    IF v_tenant IS NULL OR p_tenant_id IS DISTINCT FROM v_tenant THEN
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

REVOKE ALL ON FUNCTION public.cancelar_protocolo_reprodutivo(uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cancelar_protocolo_reprodutivo(uuid, uuid, text) TO authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5) salvar_protocolo_template — template + etapas na mesma transação
-- ─────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.salvar_protocolo_template(
    p_template_id uuid,
    p_nome        text,
    p_tipo        text,
    p_descricao   text,
    p_etapas      jsonb
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_auth_tenant();
    v_id      uuid;
    v_sistema boolean;
    v_dono    uuid;
    v_etapa   jsonb;
    v_idx     int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para salvar templates de protocolo.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do template.';
    END IF;
    p_etapas := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' THEN
        RAISE EXCEPTION 'Etapas inválidas.';
    END IF;

    IF p_template_id IS NULL THEN
        INSERT INTO protocolo_templates (tenant_id, nome, tipo, descricao, is_sistema)
        VALUES (v_tenant, btrim(p_nome), COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'IATF'),
                NULLIF(btrim(COALESCE(p_descricao, '')), ''), false)
        RETURNING id INTO v_id;
    ELSE
        SELECT is_sistema, tenant_id INTO v_sistema, v_dono
          FROM protocolo_templates WHERE id = p_template_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Template não encontrado.';
        END IF;
        IF v_sistema THEN
            IF NOT auth_helpers.is_saas_admin() THEN
                RAISE EXCEPTION 'Templates do sistema são somente leitura. Duplique para personalizar.';
            END IF;
        ELSIF v_dono IS DISTINCT FROM v_tenant THEN
            RAISE EXCEPTION 'Template não pertence ao seu tenant.';
        END IF;
        v_id := p_template_id;
        UPDATE protocolo_templates
           SET nome = btrim(p_nome),
               tipo = COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), tipo),
               descricao = NULLIF(btrim(COALESCE(p_descricao, '')), '')
         WHERE id = v_id;
        DELETE FROM protocolo_template_etapas WHERE template_id = v_id;
    END IF;

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        v_idx := v_idx + 1;
        IF btrim(COALESCE(v_etapa->>'nome_etapa', '')) = '' THEN
            RAISE EXCEPTION 'A etapa % está sem nome.', v_idx;
        END IF;
        INSERT INTO protocolo_template_etapas (
            template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem
        ) VALUES (
            v_id, btrim(v_etapa->>'nome_etapa'),
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            COALESCE(NULLIF(v_etapa->>'tipo_acao', ''), 'farmaco'),
            NULLIF(btrim(COALESCE(v_etapa->>'instrucao', '')), ''),
            COALESCE((v_etapa->>'obrigatorio')::boolean, true),
            v_idx
        );
    END LOOP;

    RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.salvar_protocolo_template(uuid, text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_protocolo_template(uuid, text, text, text, jsonb) TO authenticated;

-- 5b) salvar_protocolo_sanitario_template — Central de Protocolos (sanidade): template + etapas
--     na mesma transação, com tenant do servidor (o cliente gravava em 3 chamadas soltas e
--     ignorava o erro do DELETE das etapas antigas).
CREATE OR REPLACE FUNCTION public.salvar_protocolo_sanitario_template(
    p_template_id uuid,
    p_fazenda_id  uuid,
    p_nome        text,
    p_categoria   text,
    p_descricao   text,
    p_etapas      jsonb
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_auth_tenant();
    v_id      uuid;
    v_sistema boolean;
    v_dono    uuid;
    v_etapa   jsonb;
    v_idx     int := 0;
    v_prod    uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para salvar protocolos sanitários.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF p_nome IS NULL OR btrim(p_nome) = '' THEN
        RAISE EXCEPTION 'Informe o nome do protocolo.';
    END IF;
    p_etapas := COALESCE(p_etapas, '[]'::jsonb);
    IF jsonb_typeof(p_etapas) <> 'array' THEN
        RAISE EXCEPTION 'Etapas inválidas.';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda inválida para este tenant.';
    END IF;

    IF p_template_id IS NULL THEN
        INSERT INTO protocolo_sanitario_templates (tenant_id, fazenda_id, nome, descricao, categoria, is_sistema)
        VALUES (v_tenant, p_fazenda_id, btrim(p_nome), NULLIF(btrim(COALESCE(p_descricao, '')), ''),
                COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), 'VACINAÇÃO'), false)
        RETURNING id INTO v_id;
    ELSE
        SELECT is_sistema, tenant_id INTO v_sistema, v_dono
          FROM protocolo_sanitario_templates WHERE id = p_template_id FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Protocolo não encontrado.';
        END IF;
        IF v_sistema THEN
            RAISE EXCEPTION 'Protocolos do sistema são somente leitura. Copie para personalizar.';
        END IF;
        IF v_dono IS DISTINCT FROM v_tenant THEN
            RAISE EXCEPTION 'Protocolo não pertence ao seu tenant.';
        END IF;
        v_id := p_template_id;
        UPDATE protocolo_sanitario_templates
           SET nome = btrim(p_nome),
               descricao = NULLIF(btrim(COALESCE(p_descricao, '')), ''),
               categoria = COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), categoria)
         WHERE id = v_id;
        DELETE FROM protocolo_sanitario_etapas WHERE template_id = v_id;
    END IF;

    FOR v_etapa IN SELECT * FROM jsonb_array_elements(p_etapas)
    LOOP
        v_idx := v_idx + 1;
        v_prod := NULLIF(v_etapa->>'produto_id', '')::uuid;
        IF v_prod IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM produtos WHERE id = v_prod AND tenant_id = v_tenant
        ) THEN
            RAISE EXCEPTION 'A etapa % referencia um produto que não é do seu tenant.', v_idx;
        END IF;
        IF btrim(COALESCE(v_etapa->>'produto_nome', '')) = '' AND v_prod IS NULL THEN
            RAISE EXCEPTION 'A etapa % está sem produto.', v_idx;
        END IF;
        INSERT INTO protocolo_sanitario_etapas (
            template_id, dia_relativo, produto_id, produto_nome, dose, via, ordem
        ) VALUES (
            v_id,
            COALESCE((v_etapa->>'dia_relativo')::int, 0),
            v_prod,
            NULLIF(btrim(COALESCE(v_etapa->>'produto_nome', '')), ''),
            NULLIF(btrim(COALESCE(v_etapa->>'dose', '')), ''),
            NULLIF(btrim(COALESCE(v_etapa->>'via', '')), ''),
            v_idx - 1
        );
    END LOOP;

    RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.salvar_protocolo_sanitario_template(uuid, uuid, text, text, text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_protocolo_sanitario_template(uuid, uuid, text, text, text, jsonb) TO authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 7) Reprodução
-- ─────────────────────────────────────────────────────────────────────────────

-- 14) recalcular_fase_reprodutiva já existia no banco, mas sem migration: versiona o corpo vivo.
CREATE OR REPLACE FUNCTION public.recalcular_fase_reprodutiva(p_animal_id uuid, p_tenant_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_fase text;
BEGIN
    SELECT CASE
             WHEN tipo_evento = 'Palpação' AND resultado = 'Prenha' THEN 'Prenha'
             WHEN tipo_evento = 'Palpação' AND resultado = 'Vazia'  THEN 'Vazia'
             WHEN tipo_evento = 'Parto'    AND resultado = 'Aborto' THEN 'Vazia'
             WHEN tipo_evento = 'Parto'                             THEN 'Lactação'
           END
      INTO v_fase
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id
       AND tenant_id = p_tenant_id
       AND deleted_at IS NULL
       AND COALESCE(status, 'completed') = 'completed'
       AND (
            (tipo_evento = 'Palpação' AND resultado IN ('Prenha', 'Vazia'))
            OR tipo_evento = 'Parto'
       )
     ORDER BY data_evento DESC, created_at DESC
     LIMIT 1;

    IF v_fase IS NOT NULL THEN
        UPDATE animais SET fase_atual = v_fase
         WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    ELSE
        UPDATE animais SET fase_atual = DEFAULT
         WHERE id = p_animal_id AND tenant_id = p_tenant_id
           AND fase_atual IN ('Prenha', 'Vazia', 'Lactação');
    END IF;
END;
$function$;

-- 12) Bezerro nasce no pasto da mãe: o trigger não barra (pasto em carência/reforma já a abrigava).
CREATE OR REPLACE FUNCTION public.trg_valida_pasto_animal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_pasto RECORD;
  v_fim   date;
  v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  IF NEW.pasto_id IS NULL THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.pasto_id IS NOT DISTINCT FROM OLD.pasto_id THEN
    RETURN NEW;
  END IF;

  -- Nascimento na fazenda: a cria herda o pasto da mãe, que já está lá. Barrar o parto por
  -- carência/reforma do pasto da própria mãe só impediria o cadastro da cria.
  IF TG_OP = 'INSERT'
     AND NEW.mae_brinco IS NOT NULL
     AND EXISTS (
         SELECT 1 FROM public.animais m
          WHERE m.tenant_id = NEW.tenant_id
            AND m.brinco = NEW.mae_brinco
            AND m.deleted_at IS NULL
            AND m.pasto_id = NEW.pasto_id
     ) THEN
    RETURN NEW;
  END IF;

  SELECT tenant_id, status, deleted_at, data_ultima_fertilizacao, carencia_ate
    INTO v_pasto
    FROM public.pastos
   WHERE id = NEW.pasto_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pasto informado não existe.';
  END IF;
  IF v_pasto.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'Acesso Negado: pasto não pertence ao mesmo tenant do animal.';
  END IF;
  IF v_pasto.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Ação bloqueada: o pasto foi excluído e não aceita animais.';
  END IF;
  IF v_pasto.status = 'em_reforma' THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto está em processo de Reforma e não aceita novos animais.';
  END IF;

  v_fim := public.pasto_carencia_fim(v_pasto.data_ultima_fertilizacao, v_pasto.carencia_ate);
  IF v_fim IS NOT NULL AND v_fim > v_hoje THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto em carência química até % (faltam % dia(s)).',
      to_char(v_fim, 'DD/MM/YYYY'), (v_fim - v_hoje);
  END IF;

  RETURN NEW;
END;
$function$;

-- 12) Cria: lote da mãe só é herdado se couber (capacidade/sexo); senão nasce sem lote e o parto
--     recebe um aviso na observação. Touro informado por nome vira vínculo por animal quando
--     existe um macho vivo com esse brinco/nome.
CREATE OR REPLACE FUNCTION public.reproducao_criar_bezerro(p_animal_id uuid, p_tenant_id uuid, p_payload jsonb, p_data date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_mae RECORD;
    v_brinco text := btrim(p_payload->>'id_cria');
    v_sexo text := CASE WHEN p_payload->>'sexo_cria' ILIKE 'F%' THEN 'F' ELSE 'M' END;
    v_peso numeric := NULLIF(p_payload->>'peso_nascimento', '')::numeric;
    v_existente RECORD;
    v_concepcao text;
    v_touro text := NULLIF(btrim(COALESCE(p_payload->>'touro', '')), '');
    v_touro_animal text;
    v_lote uuid;
    v_lot RECORD;
    v_ocupacao int;
    v_aviso text := NULL;
BEGIN
    SELECT brinco, raca, fazenda_id, lote_id, pasto_id, especie_id, aptidao_id, finalidade
      INTO v_mae
      FROM animais WHERE id = p_animal_id AND tenant_id = p_tenant_id;

    IF v_mae.brinco IS NULL THEN
        RAISE EXCEPTION 'Matriz não encontrada para cadastrar o bezerro.';
    END IF;

    SELECT tipo_evento, COALESCE(v_touro, touro)
      INTO v_concepcao, v_touro
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
       AND tipo_evento IN ('IATF', 'Monta')
       AND COALESCE(status, 'completed') = 'completed'
       AND data_evento <= p_data
     ORDER BY data_evento DESC
     LIMIT 1;
    v_concepcao := CASE v_concepcao WHEN 'IATF' THEN 'IATF' WHEN 'Monta' THEN 'Monta Natural' ELSE NULL END;

    -- Vínculo do pai por animal: se o texto bate com o brinco/nome de um macho vivo, grava o brinco dele.
    IF v_touro IS NOT NULL THEN
        SELECT t.brinco INTO v_touro_animal
          FROM animais t
         WHERE t.tenant_id = p_tenant_id AND t.deleted_at IS NULL
           AND upper(COALESCE(t.sexo::text, '')) IN ('M', 'MACHO')
           AND (lower(t.brinco) = lower(v_touro) OR lower(COALESCE(t.nome, '')) = lower(v_touro))
         ORDER BY t.created_at
         LIMIT 1;
        IF v_touro_animal IS NOT NULL THEN
            v_touro := v_touro_animal;
        END IF;
    END IF;

    SELECT id, mae_brinco, data_nascimento, origem, peso_inicial, peso_atual
      INTO v_existente
      FROM animais
     WHERE tenant_id = p_tenant_id AND brinco = v_brinco AND deleted_at IS NULL
     LIMIT 1;

    IF v_existente.id IS NOT NULL THEN
        IF v_existente.mae_brinco = v_mae.brinco
           AND v_existente.data_nascimento = p_data
           AND v_existente.origem = 'Nascimento na fazenda' THEN
            UPDATE animais
               SET sexo = v_sexo,
                   categoria = CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END,
                   peso_inicial = COALESCE(v_peso, peso_inicial),
                   peso_atual = CASE WHEN peso_atual IS NOT DISTINCT FROM peso_inicial
                                     THEN COALESCE(v_peso, peso_atual) ELSE peso_atual END
             WHERE id = v_existente.id;
            RETURN;
        END IF;
        RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
    END IF;

    -- Lote da mãe: herda só se existir, aceitar o sexo da cria e tiver vaga (aviso, não bloqueio).
    v_lote := v_mae.lote_id;
    IF v_lote IS NOT NULL THEN
        SELECT capacidade, sexo_permitido, deleted_at, nome INTO v_lot
          FROM lotes WHERE id = v_lote AND tenant_id = p_tenant_id;
        IF NOT FOUND OR v_lot.deleted_at IS NOT NULL THEN
            v_lote := NULL;
            v_aviso := 'lote da mãe não existe mais';
        ELSIF COALESCE(upper(v_lot.sexo_permitido), 'MISTO') NOT IN ('MISTO', '')
              AND left(upper(v_lot.sexo_permitido), 1) <> v_sexo THEN
            v_lote := NULL;
            v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" não aceita este sexo';
        ELSIF COALESCE(v_lot.capacidade, 0) > 0 THEN
            SELECT count(*) INTO v_ocupacao FROM animais
             WHERE lote_id = v_lote AND tenant_id = p_tenant_id AND deleted_at IS NULL
               AND upper(status) IN ('ATIVO', 'QUARENTENA');
            IF v_ocupacao >= v_lot.capacidade THEN
                v_lote := NULL;
                v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" está lotado (' || v_ocupacao || '/' || v_lot.capacidade || ')';
            END IF;
        END IF;
    END IF;

    INSERT INTO animais (
        tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,
        peso_inicial, peso_atual, lote_id, pasto_id, especie_id, aptidao_id, finalidade,
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_mae.raca,
        CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END,
        'ATIVO', p_data,
        v_peso, v_peso, v_lote, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', v_mae.brinco, v_touro,
        p_payload->>'resultado', v_concepcao
    );

    IF v_aviso IS NOT NULL THEN
        UPDATE eventos_reprodutivos
           SET observacoes = btrim(COALESCE(observacoes, '') || ' [Aviso: cria ' || v_brinco
                                   || ' cadastrada sem lote — ' || v_aviso || '.]')
         WHERE id = (
             SELECT id FROM eventos_reprodutivos
              WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
                AND tipo_evento = 'Parto' AND data_evento = p_data
              ORDER BY created_at DESC LIMIT 1);
    END IF;
END;
$function$;

COMMENT ON COLUMN public.animais.pai_brinco IS
    'Pai da cria: brinco de um macho cadastrado quando o touro informado bate com um animal vivo; '
    'caso contrário, o texto livre digitado (nome do touro / partida de sêmen).';

-- 13) 15) register_reproduction_event: permissão, fêmea viva, depósito obrigatório p/ item estocável e
--     carência herdada do produto na sanidade gerada.
CREATE OR REPLACE FUNCTION public.register_reproduction_event(
    p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb,
    p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid
) RETURNS uuid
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
