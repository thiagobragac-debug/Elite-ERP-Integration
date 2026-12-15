-- PCT-19 (REB-02 e REB-13, REB-19 parte da altura): lote e pasto andam juntos; movimentação de pasto numa RPC só.
--  * fn_mover_animais_pasto (interna): troca animais.pasto_id e grava pasto_movimentacoes na mesma transação.
--  * mover_animais_de_pasto: Associar/Remanejar pasto numa chamada, idempotente por chave, com altura do capim
--    na saída e na entrada (vai para pasto_manejos como medição) e opção de pôr a origem vazia em descanso.
--  * mover_lote_de_pasto: troca lotes.pasto_id e leva todos os animais do lote.
--  * assign_animals, relocate_animals, processar_lote_pendente e relocate_animals_idem ganham p_manter_pasto
--    (padrão false: o animal acompanha o pasto do lote). Partem da DEFINIÇÃO VIVA: cada trecho trocado precisa
--    existir exatamente uma vez, senão a migration falha e nada é gravado.
--  * update_lot_and_animals_farm: trocar lotes.pasto_id direto num lote com animais passa a ser recusado
--    ("Use Mover lote de pasto"); não troca mais a fazenda dos animais em silêncio.
-- Funções recriadas (avisar a sessão principal): assign_animals, relocate_animals, relocate_animals_idem,
-- processar_lote_pendente, update_lot_and_animals_farm.
-- Depende de 20270302100000. NUNCA aplicar com `supabase db push`.

-- ---------------------------------------------------------------------------
-- 1) Núcleo: mover animais de pasto (interna, sem checagem de perfil: quem chama confere)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_mover_animais_pasto(
    p_tenant_id uuid, p_animal_ids uuid[], p_pasto_destino uuid, p_data date, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_dest RECORD;
    v_res  jsonb;
BEGIN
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
REVOKE ALL ON FUNCTION public.fn_mover_animais_pasto(uuid, uuid[], uuid, date, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_mover_animais_pasto(uuid, uuid[], uuid, date, text) TO service_role;

-- ---------------------------------------------------------------------------
-- 2) Associar / Remanejar de pasto numa chamada só
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mover_animais_de_pasto(
    p_chave text, p_tenant_id uuid, p_animal_ids uuid[], p_pasto_origem uuid, p_pasto_destino uuid,
    p_data date, p_motivo text,
    p_altura_saida_cm numeric DEFAULT NULL, p_altura_entrada_cm numeric DEFAULT NULL,
    p_origem_descanso boolean DEFAULT false, p_somente_sem_pasto boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n      int;
    v_res    jsonb;
    v_mov    jsonb;
    v_erro   text;
    v_fazenda uuid;
    v_validos uuid[];
    v_restam int := NULL;
    v_origem_vazia boolean := false;
BEGIN
    IF auth.uid() IS NULL OR auth_helpers.get_auth_tenant() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
    END IF;
    IF NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre pastos.');
    END IF;
    IF p_chave IS NULL OR length(btrim(p_chave)) = 0 THEN
        RAISE EXCEPTION 'Chave de idempotência obrigatória.';
    END IF;
    IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
        RETURN jsonb_build_object('success', false, 'error', 'Nenhum animal informado.');
    END IF;
    IF p_pasto_destino IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Pasto de destino não informado.');
    END IF;
    IF p_pasto_origem IS NOT DISTINCT FROM p_pasto_destino THEN
        RETURN jsonb_build_object('success', false, 'error', 'Pasto de origem e destino são iguais.');
    END IF;
    IF p_data IS NULL OR p_data > v_hoje OR p_data < DATE '2000-01-01' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Data da movimentação inválida (não pode ser futura).');
    END IF;
    IF (p_altura_saida_cm IS NOT NULL AND p_altura_saida_cm <= 0) OR (p_altura_entrada_cm IS NOT NULL AND p_altura_entrada_cm <= 0) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Altura do capim inválida.');
    END IF;

    SELECT fazenda_id INTO v_fazenda FROM public.pastos
     WHERE id = p_pasto_destino AND tenant_id = p_tenant_id AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('success', false, 'error', 'Pasto de destino não encontrado.');
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_fazenda);
    IF p_pasto_origem IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.pastos WHERE id = p_pasto_origem AND tenant_id = p_tenant_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Pasto de origem não encontrado.');
    END IF;

    INSERT INTO public.operacao_idempotencia (tenant_id, chave, operacao)
    VALUES (p_tenant_id, p_chave, 'mover_animais_de_pasto')
    ON CONFLICT DO NOTHING;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN
        SELECT resultado INTO v_res FROM public.operacao_idempotencia
         WHERE tenant_id = p_tenant_id AND chave = p_chave;
        RETURN COALESCE(v_res, '{}'::jsonb) || jsonb_build_object('duplicado', true);
    END IF;

    v_erro := public.fn_pasto_bloqueio(p_tenant_id, p_pasto_destino);
    IF v_erro IS NOT NULL THEN
        DELETE FROM public.operacao_idempotencia WHERE tenant_id = p_tenant_id AND chave = p_chave;
        RETURN jsonb_build_object('success', false, 'error', v_erro);
    END IF;

    -- Só quem está vivo, na empresa, e (quando a origem foi informada) de fato na origem.
    SELECT COALESCE(array_agg(a.id), '{}') INTO v_validos
      FROM public.animais a
     WHERE a.id = ANY(p_animal_ids) AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
       AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
       AND (p_pasto_origem IS NULL OR a.pasto_id = p_pasto_origem)
       AND (NOT COALESCE(p_somente_sem_pasto, false) OR a.pasto_id IS NULL);
    IF coalesce(array_length(v_validos, 1), 0) = 0 THEN
        DELETE FROM public.operacao_idempotencia WHERE tenant_id = p_tenant_id AND chave = p_chave;
        RETURN jsonb_build_object('success', false,
            'error', 'Nenhum animal foi movido: eles já mudaram de pasto ou saíram do rebanho.');
    END IF;

    IF EXISTS (SELECT 1 FROM public.animais a WHERE a.id = ANY(v_validos) AND a.fazenda_id IS NOT NULL
                  AND v_fazenda IS NOT NULL AND a.fazenda_id <> v_fazenda) THEN
        DELETE FROM public.operacao_idempotencia WHERE tenant_id = p_tenant_id AND chave = p_chave;
        RETURN jsonb_build_object('success', false,
            'error', 'O pasto de destino é de outra fazenda. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência).');
    END IF;

    v_mov := public.fn_mover_animais_pasto(p_tenant_id, v_validos, p_pasto_destino, p_data, p_motivo);

    -- Medição de altura do capim (REB-19): saída da origem e entrada no destino.
    IF p_pasto_origem IS NOT NULL AND p_altura_saida_cm IS NOT NULL THEN
        INSERT INTO public.pasto_manejos (tenant_id, fazenda_id, pasto_id, tipo, data_manejo, altura_cm, momento, observacoes, created_by)
        SELECT p_tenant_id, p.fazenda_id, p.id, 'MEDICAO_ALTURA', p_data, p_altura_saida_cm, 'SAIDA',
               'Altura na saída do gado. ' || COALESCE(p_motivo, ''), auth.uid()
          FROM public.pastos p WHERE p.id = p_pasto_origem AND p.tenant_id = p_tenant_id;
    END IF;
    IF p_altura_entrada_cm IS NOT NULL THEN
        INSERT INTO public.pasto_manejos (tenant_id, fazenda_id, pasto_id, tipo, data_manejo, altura_cm, momento, observacoes, created_by)
        VALUES (p_tenant_id, v_fazenda, p_pasto_destino, 'MEDICAO_ALTURA', p_data, p_altura_entrada_cm, 'ENTRADA',
                'Altura na entrada do gado. ' || COALESCE(p_motivo, ''), auth.uid());
    END IF;

    IF p_pasto_origem IS NOT NULL THEN
        SELECT count(*) INTO v_restam FROM public.animais
         WHERE tenant_id = p_tenant_id AND pasto_id = p_pasto_origem AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        v_origem_vazia := v_restam = 0;
        IF v_origem_vazia AND COALESCE(p_origem_descanso, false) THEN
            UPDATE public.pastos SET status = 'resting'
             WHERE id = p_pasto_origem AND tenant_id = p_tenant_id AND status NOT IN ('resting', 'em_reforma');
        END IF;
    END IF;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, entity_id, description, old_data, new_data)
    VALUES (p_tenant_id, auth.uid(), 'TRANSFER_BATCH', 'Pasto', COALESCE(p_pasto_origem, p_pasto_destino),
            format('Movimentação de %s animal(is) para o pasto de destino | Motivo: %s | Data: %s',
                   (v_mov->>'movidos'), COALESCE(p_motivo, '-'), p_data),
            jsonb_build_object('pasto_id', p_pasto_origem, 'animals_count', (v_mov->>'movidos')::int),
            jsonb_build_object('pasto_id', p_pasto_destino, 'motivo', p_motivo, 'data', p_data));

    v_res := jsonb_build_object(
        'success', true,
        'movidos', (v_mov->>'movidos')::int,
        'ignorados', coalesce(array_length(p_animal_ids, 1), 0) - (v_mov->>'movidos')::int,
        'origem_vazia', v_origem_vazia,
        'origem_em_descanso', v_origem_vazia AND COALESCE(p_origem_descanso, false));
    UPDATE public.operacao_idempotencia SET resultado = v_res WHERE tenant_id = p_tenant_id AND chave = p_chave;
    RETURN v_res || jsonb_build_object('duplicado', false);
END;
$function$;
REVOKE ALL ON FUNCTION public.mover_animais_de_pasto(text, uuid, uuid[], uuid, uuid, date, text, numeric, numeric, boolean, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mover_animais_de_pasto(text, uuid, uuid[], uuid, uuid, date, text, numeric, numeric, boolean, boolean) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 3) Mover o lote inteiro de pasto
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mover_lote_de_pasto(
    p_lote_id uuid, p_pasto_destino uuid, p_data date, p_motivo text,
    p_altura_saida_cm numeric DEFAULT NULL, p_altura_entrada_cm numeric DEFAULT NULL,
    p_origem_descanso boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid;
    v_lote    RECORD;
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_erro    text;
    v_ids     uuid[];
    v_mov     jsonb;
    v_pasto_origem uuid;
    v_restam  int;
    v_origem_vazia boolean := false;
BEGIN
    IF auth.uid() IS NULL OR auth_helpers.get_auth_tenant() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT id, tenant_id, nome, fazenda_id, pasto_id, status INTO v_lote
      FROM public.lotes WHERE id = p_lote_id AND deleted_at IS NULL;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(v_lote.tenant_id) THEN
        RETURN jsonb_build_object('success', false, 'error', 'Lote não encontrado ou sem permissão.');
    END IF;
    v_tenant := v_lote.tenant_id;
    IF NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para movimentar animais entre pastos.');
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_lote.fazenda_id);
    IF p_pasto_destino IS NULL THEN
        RETURN jsonb_build_object('success', false, 'error', 'Pasto de destino não informado.');
    END IF;
    IF p_data IS NULL OR p_data > v_hoje OR p_data < DATE '2000-01-01' THEN
        RETURN jsonb_build_object('success', false, 'error', 'Data da movimentação inválida (não pode ser futura).');
    END IF;
    IF v_lote.pasto_id IS NOT DISTINCT FROM p_pasto_destino
       AND NOT EXISTS (SELECT 1 FROM public.animais a WHERE a.lote_id = p_lote_id AND a.tenant_id = v_tenant
                          AND a.deleted_at IS NULL AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
                          AND a.pasto_id IS DISTINCT FROM p_pasto_destino) THEN
        RETURN jsonb_build_object('success', false, 'error', 'O lote já está nesse pasto.');
    END IF;

    v_erro := public.fn_pasto_bloqueio(v_tenant, p_pasto_destino);
    IF v_erro IS NOT NULL THEN
        RETURN jsonb_build_object('success', false, 'error', v_erro);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.pastos WHERE id = p_pasto_destino AND tenant_id = v_tenant
                      AND (fazenda_id IS NOT DISTINCT FROM v_lote.fazenda_id OR v_lote.fazenda_id IS NULL)) THEN
        RETURN jsonb_build_object('success', false,
            'error', 'O pasto é de outra fazenda. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência).');
    END IF;

    SELECT COALESCE(array_agg(a.id), '{}') INTO v_ids FROM public.animais a
     WHERE a.lote_id = p_lote_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
       AND upper(a.status) IN ('ATIVO', 'QUARENTENA');

    v_pasto_origem := v_lote.pasto_id;
    -- O gatilho de lotes só deixa trocar o pasto de um lote com animais por esta RPC.
    PERFORM set_config('tauze.mover_lote_pasto', '1', true);
    UPDATE public.lotes SET pasto_id = p_pasto_destino, updated_at = now() WHERE id = p_lote_id AND tenant_id = v_tenant;
    PERFORM set_config('tauze.mover_lote_pasto', '', true);

    v_mov := public.fn_mover_animais_pasto(v_tenant, v_ids, p_pasto_destino, p_data, p_motivo);

    IF v_pasto_origem IS NOT NULL AND p_altura_saida_cm IS NOT NULL THEN
        INSERT INTO public.pasto_manejos (tenant_id, fazenda_id, pasto_id, tipo, data_manejo, altura_cm, momento, observacoes, created_by)
        SELECT v_tenant, p.fazenda_id, p.id, 'MEDICAO_ALTURA', p_data, p_altura_saida_cm, 'SAIDA',
               'Altura na saída do lote ' || v_lote.nome, auth.uid()
          FROM public.pastos p WHERE p.id = v_pasto_origem AND p.tenant_id = v_tenant;
    END IF;
    IF p_altura_entrada_cm IS NOT NULL THEN
        INSERT INTO public.pasto_manejos (tenant_id, fazenda_id, pasto_id, tipo, data_manejo, altura_cm, momento, observacoes, created_by)
        SELECT v_tenant, p.fazenda_id, p.id, 'MEDICAO_ALTURA', p_data, p_altura_entrada_cm, 'ENTRADA',
               'Altura na entrada do lote ' || v_lote.nome, auth.uid()
          FROM public.pastos p WHERE p.id = p_pasto_destino AND p.tenant_id = v_tenant;
    END IF;

    IF v_pasto_origem IS NOT NULL AND v_pasto_origem <> p_pasto_destino THEN
        SELECT count(*) INTO v_restam FROM public.animais
         WHERE tenant_id = v_tenant AND pasto_id = v_pasto_origem AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        v_origem_vazia := v_restam = 0;
        IF v_origem_vazia AND COALESCE(p_origem_descanso, false) THEN
            UPDATE public.pastos SET status = 'resting'
             WHERE id = v_pasto_origem AND tenant_id = v_tenant AND status NOT IN ('resting', 'em_reforma');
        END IF;
    END IF;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, entity_id, description, old_data, new_data)
    VALUES (v_tenant, auth.uid(), 'LOTE_PASTO', 'Lote', p_lote_id,
            format('Lote "%s" movido de pasto (%s animal(is)) | Motivo: %s | Data: %s',
                   v_lote.nome, (v_mov->>'movidos'), COALESCE(p_motivo, '-'), p_data),
            jsonb_build_object('pasto_id', v_pasto_origem),
            jsonb_build_object('pasto_id', p_pasto_destino, 'motivo', p_motivo, 'data', p_data));

    RETURN jsonb_build_object('success', true, 'movidos', (v_mov->>'movidos')::int,
                              'pasto_origem_vazio', v_origem_vazia);
END;
$function$;
REVOKE ALL ON FUNCTION public.mover_lote_de_pasto(uuid, uuid, date, text, numeric, numeric, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mover_lote_de_pasto(uuid, uuid, date, text, numeric, numeric, boolean) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 4) Gatilho dos lotes: não troca mais a fazenda dos animais em silêncio
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_lot_and_animals_farm()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE
    v_fazenda_id UUID;
    v_n int;
BEGIN
    IF (TG_OP = 'INSERT' AND NEW.pasto_id IS NOT NULL) OR
       (TG_OP = 'UPDATE' AND (OLD.pasto_id IS NULL OR NEW.pasto_id IS DISTINCT FROM OLD.pasto_id) AND NEW.pasto_id IS NOT NULL) THEN
        SELECT fazenda_id INTO v_fazenda_id FROM public.pastos WHERE id = NEW.pasto_id;

        IF TG_OP = 'UPDATE' THEN
            SELECT count(*) INTO v_n FROM public.animais
             WHERE lote_id = NEW.id AND deleted_at IS NULL AND upper(coalesce(status, '')) IN ('ATIVO', 'QUARENTENA');
            -- PCT-19 (REB-02): lote com animais troca de pasto só por "Mover lote de pasto" (leva os animais e grava o histórico).
            IF v_n > 0 AND COALESCE(current_setting('tauze.mover_lote_pasto', true), '') <> '1' THEN
                RAISE EXCEPTION 'O lote "%" tem % animal(is). Para trocar o pasto do lote use "Mover de pasto", que leva os animais e registra a movimentação.', NEW.nome, v_n
                    USING ERRCODE = 'P0001';
            END IF;
        END IF;

        -- Lote sem animais adota a fazenda do pasto; com animais, o pasto precisa ser da mesma fazenda.
        IF TG_OP = 'INSERT' OR NOT EXISTS (SELECT 1 FROM public.animais WHERE lote_id = NEW.id AND deleted_at IS NULL) THEN
            NEW.fazenda_id := v_fazenda_id;
        ELSIF v_fazenda_id IS DISTINCT FROM NEW.fazenda_id THEN
            RAISE EXCEPTION 'O pasto é de outra fazenda. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência).'
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

-- ---------------------------------------------------------------------------
-- 5) assign_animals / relocate_animals / processar_lote_pendente / relocate_animals_idem (definição viva + trechos)
-- ---------------------------------------------------------------------------
-- Troca um trecho (ignorando CR) que precisa existir EXATAMENTE uma vez (senão a migration inteira falha).
CREATE FUNCTION public.zz19_sub(p_texto text, p_velho text, p_novo text) RETURNS text
 LANGUAGE plpgsql IMMUTABLE AS $f$
DECLARE v_n int;
BEGIN
    p_texto := replace(p_texto, E'\r', '');  -- a definição viva mistura CRLF e LF
    v_n := (length(p_texto) - length(replace(p_texto, p_velho, ''))) / greatest(length(p_velho), 1);
    IF v_n <> 1 THEN
        RAISE EXCEPTION 'PCT-19: trecho esperado % vez(es) na definição viva (esperado 1): %', v_n, left(p_velho, 80);
    END IF;
    RETURN replace(p_texto, p_velho, p_novo);
END $f$;

DO $patch$
DECLARE
    v text;
    c_checa text := E'  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN\n'
        || E'    v_pasto_erro := public.fn_pasto_bloqueio(p_tenant_id, v_pasto_lote);\n'
        || E'    IF v_pasto_erro IS NOT NULL THEN\n'
        || E'      RETURN jsonb_build_object(''success'', false, ''error'', v_pasto_erro);\n'
        || E'    END IF;\n'
        || E'  END IF;\n';
    c_move text := E'  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN\n'
        || E'    v_pasto_mov := public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_date, p_motivo);\n'
        || E'  END IF;\n';
    c_pasto_lote text := E'  SELECT pasto_id INTO v_pasto_lote FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;\n';
    c_decl text := E'  v_pasto_lote        uuid;\n  v_pasto_erro        text;\n  v_pasto_mov         jsonb;\n';
BEGIN
    -- assign_animals
    SELECT pg_get_functiondef('public.assign_animals(uuid[], uuid, date, text, uuid, uuid)'::regprocedure) INTO v;
    v := public.zz19_sub(v, 'p_tenant_id uuid, p_user_id uuid)', 'p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean DEFAULT false)');
    v := public.zz19_sub(v, E'  v_count             int;\nBEGIN\n', E'  v_count             int;\n' || c_decl || E'BEGIN\n');
    v := public.zz19_sub(v, E'  SELECT fazenda_id INTO v_target_fazenda_id\n  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;\n',
         E'  SELECT fazenda_id INTO v_target_fazenda_id\n  FROM public.lotes WHERE id = p_target_lot_id AND tenant_id = p_tenant_id;\n' || c_pasto_lote || c_checa);
    v := public.zz19_sub(v, E'  RETURN jsonb_build_object(''success'', true, ''assigned'', v_count);',
         c_move || E'  RETURN jsonb_build_object(''success'', true, ''assigned'', v_count,\n    ''pasto_movidos'', COALESCE((v_pasto_mov->>''movidos'')::int, 0));');
    DROP FUNCTION public.assign_animals(uuid[], uuid, date, text, uuid, uuid);
    EXECUTE v;

    -- relocate_animals
    SELECT pg_get_functiondef('public.relocate_animals(uuid[], uuid, uuid, date, text, uuid, uuid, boolean)'::regprocedure) INTO v;
    v := public.zz19_sub(v, 'p_user_id uuid, p_gta_confirmada boolean DEFAULT false)', 'p_user_id uuid, p_gta_confirmada boolean DEFAULT false, p_manter_pasto boolean DEFAULT false)');
    v := public.zz19_sub(v, E'  v_count             int;\nBEGIN\n', E'  v_count             int;\n' || c_decl || E'BEGIN\n');
    v := public.zz19_sub(v, E'  WITH movidos AS (\n    UPDATE public.animais\n    SET lote_id = p_target_lot_id, updated_at = now()',
         c_pasto_lote || c_checa || E'  WITH movidos AS (\n    UPDATE public.animais\n    SET lote_id = p_target_lot_id, updated_at = now()');
    v := public.zz19_sub(v, E'  RETURN jsonb_build_object(''success'', true, ''transferred'', v_count, ''requer_gta'', v_requer_gta);',
         c_move || E'  RETURN jsonb_build_object(''success'', true, ''transferred'', v_count, ''requer_gta'', v_requer_gta,\n    ''pasto_movidos'', COALESCE((v_pasto_mov->>''movidos'')::int, 0));');
    DROP FUNCTION public.relocate_animals(uuid[], uuid, uuid, date, text, uuid, uuid, boolean);
    EXECUTE v;

    -- processar_lote_pendente (o lote de destino é p_lote_id)
    SELECT pg_get_functiondef('public.processar_lote_pendente(uuid, uuid[], numeric, date, text, uuid, uuid)'::regprocedure) INTO v;
    v := public.zz19_sub(v, 'p_tenant_id uuid, p_user_id uuid)', 'p_tenant_id uuid, p_user_id uuid, p_manter_pasto boolean DEFAULT false)');
    v := public.zz19_sub(v, E'  v_activated  int := 0;\nBEGIN\n', E'  v_activated  int := 0;\n' || c_decl || E'BEGIN\n');
    v := public.zz19_sub(v, E'  WITH vinculados AS (\n',
         replace(c_pasto_lote, 'p_target_lot_id', 'p_lote_id') || c_checa || E'  WITH vinculados AS (\n');
    v := public.zz19_sub(v, E'  UPDATE public.lotes\n  SET status              = ''ATIVO'',',
         E'  IF v_pasto_lote IS NOT NULL AND NOT COALESCE(p_manter_pasto, false) THEN\n'
         || E'    PERFORM public.fn_mover_animais_pasto(p_tenant_id, v_elegiveis, v_pasto_lote, p_data_recebimento, p_motivo);\n'
         || E'  END IF;\n\n  UPDATE public.lotes\n  SET status              = ''ATIVO'',');
    DROP FUNCTION public.processar_lote_pendente(uuid, uuid[], numeric, date, text, uuid, uuid);
    EXECUTE v;

    -- relocate_animals_idem
    SELECT pg_get_functiondef('public.relocate_animals_idem(text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean)'::regprocedure) INTO v;
    v := public.zz19_sub(v, 'p_gta_confirmada boolean DEFAULT false)', 'p_gta_confirmada boolean DEFAULT false, p_manter_pasto boolean DEFAULT false)');
    v := public.zz19_sub(v, 'p_tenant_id, p_user_id, p_gta_confirmada);', 'p_tenant_id, p_user_id, p_gta_confirmada, p_manter_pasto);');
    DROP FUNCTION public.relocate_animals_idem(text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean);
    EXECUTE v;
END
$patch$;

REVOKE ALL ON FUNCTION public.assign_animals(uuid[], uuid, date, text, uuid, uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relocate_animals(uuid[], uuid, uuid, date, text, uuid, uuid, boolean, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.processar_lote_pendente(uuid, uuid[], numeric, date, text, uuid, uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.relocate_animals_idem(text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assign_animals(uuid[], uuid, date, text, uuid, uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relocate_animals(uuid[], uuid, uuid, date, text, uuid, uuid, boolean, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.processar_lote_pendente(uuid, uuid[], numeric, date, text, uuid, uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.relocate_animals_idem(text, uuid[], uuid, uuid, date, text, uuid, uuid, boolean, boolean) TO authenticated, service_role;

DROP FUNCTION public.zz19_sub(text, text, text);
