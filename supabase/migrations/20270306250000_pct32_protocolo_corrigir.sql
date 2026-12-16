-- PCT-32 (REP-15): corrigir protocolo em andamento. Funções novas (não mexem em executar_etapa_protocolo):
--  * desfazer_etapa_protocolo: desfaz a ÚLTIMA etapa realizada (estorna o estoque dos fármacos pelo mesmo caminho da exclusão de manejo,
--    devolve eventos ao agendado, limpa o diagnóstico, reabre o protocolo se foi essa etapa que o concluiu). Recusa quando a execução tirou
--    matrizes do protocolo (puladas / prenhas encerradas): o que foi cancelado em cascata não se reconstitui com segurança.
--    Datas de etapas seguintes que foram reagendadas na execução NÃO voltam (o usuário reexecuta com a data certa).
--  * protocolo_incluir_matriz: só antes da primeira etapa obrigatória ser realizada; confere aptidão e protocolo único por matriz.
--  * protocolo_retirar_matriz: tira a matriz e cancela a agenda e os lembretes dela, com motivo.
-- Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).

CREATE OR REPLACE FUNCTION public.desfazer_etapa_protocolo(p_etapa_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_et RECORD;
    v_ref text;
    v_s uuid;
    v_estornados int := 0;
    v_eventos int := 0;
    v_animal uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode desfazer etapa de protocolo.' USING ERRCODE = '42501';
    END IF;
    IF p_motivo IS NULL OR char_length(btrim(p_motivo)) < 3 THEN
        RAISE EXCEPTION 'Informe o motivo para desfazer a etapa.';
    END IF;

    SELECT e.id, e.protocolo_id, e.nome_etapa, e.ordem, e.status AS etapa_status, e.tipo_acao, e.data_prevista, e.data_realizada,
           p.status AS prot_status, p.data_conclusao, p.fazenda_id, p.tecnico_resp
      INTO v_et
      FROM protocolo_etapas e JOIN protocolos_reprodutivos p ON p.id = e.protocolo_id
     WHERE e.id = p_etapa_id AND p.tenant_id = v_tenant
       FOR UPDATE OF e, p;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa não encontrada.';
    END IF;
    IF v_et.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_et.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste protocolo.' USING ERRCODE = '42501';
    END IF;
    IF v_et.etapa_status <> 'realizada' THEN
        RAISE EXCEPTION 'Só dá para desfazer uma etapa já realizada.';
    END IF;
    IF v_et.prot_status = 'cancelado' THEN
        RAISE EXCEPTION 'O protocolo foi cancelado.';
    END IF;
    IF v_et.prot_status = 'concluido' AND v_et.data_conclusao IS DISTINCT FROM v_et.data_realizada THEN
        RAISE EXCEPTION 'O protocolo já foi concluído: só a etapa que o concluiu pode ser desfeita.';
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_etapas x WHERE x.protocolo_id = v_et.protocolo_id AND x.ordem > v_et.ordem AND x.status = 'realizada') THEN
        RAISE EXCEPTION 'Só a última etapa realizada pode ser desfeita. Desfaça antes as etapas seguintes.';
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_animais pa WHERE pa.protocolo_id = v_et.protocolo_id AND pa.etapa_saida_id = p_etapa_id) THEN
        RAISE EXCEPTION 'Esta etapa retirou matrizes do protocolo (puladas, prenhas encerradas ou fora do rebanho); o que foi cancelado em cascata não volta sozinho. Cancele o protocolo ou inclua as matrizes de novo.';
    END IF;

    PERFORM set_config('tauze.origem_reproducao', '1', true);
    v_ref := '[ETAPA:' || p_etapa_id || ']';

    -- Fármacos aplicados: exclui o manejo realizado (estorna estoque, custo e carência) e devolve o lembrete pendente.
    IF v_et.tipo_acao = 'farmaco' THEN
        FOR v_s IN SELECT s.id FROM sanidade s
                    WHERE s.tenant_id = v_tenant AND s.deleted_at IS NULL AND s.status = 'REALIZADO' AND s.observacao LIKE '%' || v_ref || '%'
        LOOP
            PERFORM public.rpc_delete_health_event(v_s, v_tenant);
            v_estornados := v_estornados + 1;
        END LOOP;
        UPDATE sanidade SET status = 'PENDENTE', updated_at = now()
         WHERE tenant_id = v_tenant AND deleted_at IS NULL AND status = 'CANCELADO' AND origem = 'PROTOCOLO_REPRODUTIVO'
           AND observacao LIKE '%' || v_ref || '%' AND observacao NOT LIKE '%(executada)%';
    END IF;

    -- Eventos da etapa: IA e diagnóstico voltam a "agendado"; o evento "Protocolo" criado só na execução some.
    IF v_et.tipo_acao IN ('ia', 'diagnostico') THEN
        UPDATE eventos_reprodutivos
           SET status = 'pending', data_evento = v_et.data_prevista, resultado = NULL, data_cobertura = NULL, dias_gestacao = NULL,
               data_parto_previsto = NULL, metodo_diagnostico = NULL, touro = NULL, partida_semen = NULL, tecnico = v_et.tecnico_resp
         WHERE protocolo_etapa_id = p_etapa_id AND tenant_id = v_tenant AND deleted_at IS NULL AND status = 'completed';
    ELSE
        UPDATE eventos_reprodutivos SET deleted_at = now()
         WHERE protocolo_etapa_id = p_etapa_id AND tenant_id = v_tenant AND deleted_at IS NULL AND status = 'completed';
    END IF;
    GET DIAGNOSTICS v_eventos = ROW_COUNT;

    -- Diagnóstico: o resultado gravado na matriz do protocolo sai e a fase reprodutiva é recalculada.
    IF v_et.tipo_acao = 'diagnostico' THEN
        FOR v_animal IN
            UPDATE protocolo_animais SET resultado_final = NULL, data_diagnostico = NULL
             WHERE protocolo_id = v_et.protocolo_id AND data_diagnostico IS NOT DISTINCT FROM v_et.data_realizada
         RETURNING animal_id
        LOOP
            PERFORM public.recalcular_fase_reprodutiva(v_animal, v_tenant);
        END LOOP;
    END IF;

    IF v_et.prot_status = 'concluido' THEN
        UPDATE protocolo_etapas SET status = 'pendente' WHERE protocolo_id = v_et.protocolo_id AND ordem > v_et.ordem AND status = 'cancelada';
        UPDATE protocolos_reprodutivos SET status = 'ativo', data_conclusao = NULL WHERE id = v_et.protocolo_id;
    END IF;
    UPDATE protocolo_etapas
       SET status = 'pendente', data_realizada = NULL,
           notas = 'Desfeita em ' || to_char(public.fn_hoje_tenant(), 'DD/MM/YYYY') || ': ' || btrim(p_motivo)
     WHERE id = p_etapa_id;

    RETURN jsonb_build_object('success', true, 'manejos_estornados', v_estornados, 'eventos_revertidos', v_eventos);
END;
$function$;

CREATE OR REPLACE FUNCTION public.protocolo_retirar_matriz(p_protocolo_id uuid, p_animal_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_p RECORD;
    v_ref text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar protocolos.' USING ERRCODE = '42501';
    END IF;
    IF p_motivo IS NULL OR char_length(btrim(p_motivo)) < 3 THEN
        RAISE EXCEPTION 'Informe o motivo da retirada da matriz.';
    END IF;
    SELECT id, status, fazenda_id INTO v_p FROM protocolos_reprodutivos WHERE id = p_protocolo_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Protocolo não encontrado.'; END IF;
    IF v_p.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_p.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste protocolo.' USING ERRCODE = '42501';
    END IF;
    IF v_p.status <> 'ativo' THEN
        RAISE EXCEPTION 'O protocolo não está ativo.';
    END IF;
    PERFORM set_config('tauze.origem_reproducao', '1', true);
    v_ref := '[PROTOCOLO:' || p_protocolo_id || ']';

    UPDATE protocolo_animais
       SET status = 'excluido', motivo_saida = left(btrim(p_motivo), 120), etapa_saida_id = NULL,
           observacoes = 'Retirada do protocolo: ' || btrim(p_motivo)
     WHERE protocolo_id = p_protocolo_id AND animal_id = p_animal_id AND status = 'ativo';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Esta matriz não está ativa neste protocolo.';
    END IF;
    UPDATE eventos_reprodutivos SET deleted_at = now()
     WHERE animal_id = p_animal_id AND tenant_id = v_tenant AND deleted_at IS NULL AND COALESCE(status, 'pending') <> 'completed'
       AND protocolo_etapa_id IN (SELECT id FROM protocolo_etapas WHERE protocolo_id = p_protocolo_id);
    UPDATE sanidade SET status = 'CANCELADO', updated_at = now()
     WHERE animal_id = p_animal_id AND tenant_id = v_tenant AND status = 'PENDENTE' AND deleted_at IS NULL AND observacao LIKE '%' || v_ref || '%';
    IF NOT EXISTS (SELECT 1 FROM protocolo_animais WHERE protocolo_id = p_protocolo_id AND status = 'ativo') THEN
        RAISE EXCEPTION 'É a última matriz ativa: cancele o protocolo em vez de retirá-la.';
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.protocolo_incluir_matriz(p_protocolo_id uuid, p_animal_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_p RECORD;
    v_a RECORD;
    v_et RECORD;
    v_f jsonb;
    v_prod RECORD;
    v_produto_id uuid;
    v_dose text;
    v_inaptas text;
    v_ref text;
    v_tipo_evento text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar protocolos.' USING ERRCODE = '42501';
    END IF;
    SELECT id, nome, tipo, status, fazenda_id, tecnico_resp, data_inicio INTO v_p
      FROM protocolos_reprodutivos WHERE id = p_protocolo_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Protocolo não encontrado.'; END IF;
    IF v_p.fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_p.fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui a fazenda deste protocolo.' USING ERRCODE = '42501';
    END IF;
    IF v_p.status <> 'ativo' THEN
        RAISE EXCEPTION 'O protocolo não está ativo.';
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_etapas WHERE protocolo_id = p_protocolo_id AND obrigatorio AND status = 'realizada') THEN
        RAISE EXCEPTION 'Depois de realizada a primeira etapa obrigatória não dá para incluir matriz: ela perderia as etapas anteriores.';
    END IF;
    SELECT id, brinco, sexo, status, deleted_at, fazenda_id, lote_id INTO v_a FROM animais WHERE id = p_animal_id AND tenant_id = v_tenant;
    IF NOT FOUND OR v_a.deleted_at IS NOT NULL OR upper(COALESCE(v_a.status, '')) NOT IN ('ATIVO', 'QUARENTENA')
       OR upper(COALESCE(v_a.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'Só fêmeas ativas entram no protocolo.';
    END IF;
    IF v_p.fazenda_id IS NOT NULL AND v_a.fazenda_id IS DISTINCT FROM v_p.fazenda_id THEN
        RAISE EXCEPTION 'A matriz % é de outra fazenda: um protocolo é de uma fazenda só.', v_a.brinco;
    END IF;
    IF EXISTS (SELECT 1 FROM protocolo_animais pa JOIN protocolos_reprodutivos pr ON pr.id = pa.protocolo_id
                WHERE pa.animal_id = p_animal_id AND pa.status = 'ativo' AND pr.status = 'ativo' AND pr.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'A matriz % já participa de um protocolo ativo.', v_a.brinco;
    END IF;
    v_inaptas := public.fn_matrizes_inaptas_mensagem(v_tenant, ARRAY[p_animal_id], public.fn_hoje_tenant(), ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']);
    IF v_inaptas IS NOT NULL THEN
        RAISE EXCEPTION 'Esta fêmea não pode entrar no protocolo. %', v_inaptas;
    END IF;

    PERFORM set_config('tauze.origem_reproducao', '1', true);
    v_ref := '[PROTOCOLO:' || p_protocolo_id || ']';

    IF EXISTS (SELECT 1 FROM protocolo_animais WHERE protocolo_id = p_protocolo_id AND animal_id = p_animal_id) THEN
        UPDATE protocolo_animais SET status = 'ativo', motivo_saida = NULL, etapa_saida_id = NULL, resultado_final = NULL,
               data_diagnostico = NULL, observacoes = 'Reincluída no protocolo'
         WHERE protocolo_id = p_protocolo_id AND animal_id = p_animal_id;
    ELSE
        INSERT INTO protocolo_animais (protocolo_id, animal_id, lote_id, status) VALUES (p_protocolo_id, p_animal_id, v_a.lote_id, 'ativo');
    END IF;

    -- Agenda da matriz nas etapas que ainda faltam (mesma montagem de iniciar_protocolo_reprodutivo).
    FOR v_et IN SELECT * FROM protocolo_etapas WHERE protocolo_id = p_protocolo_id AND status = 'pendente' ORDER BY ordem LOOP
        v_tipo_evento := CASE v_et.tipo_acao WHEN 'ia' THEN 'IATF' WHEN 'diagnostico' THEN 'Palpação' ELSE NULL END;
        IF v_tipo_evento IS NOT NULL THEN
            INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, protocolo_etapa_id, tipo_evento, data_evento, status, observacoes, tecnico)
            VALUES (v_tenant, v_p.fazenda_id, p_animal_id, v_et.id, v_tipo_evento, v_et.data_prevista, 'pending',
                    v_et.nome_etapa || ' — ' || v_ref, v_p.tecnico_resp);
        END IF;
        IF v_et.tipo_acao = 'farmaco' THEN
            IF v_et.farmacos IS NOT NULL AND jsonb_typeof(v_et.farmacos) = 'array' AND jsonb_array_length(v_et.farmacos) > 0 THEN
                FOR v_f IN SELECT * FROM jsonb_array_elements(v_et.farmacos) LOOP
                    v_produto_id := NULLIF(v_f->>'produto_id', '')::uuid;
                    SELECT nome, COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS abate,
                           COALESCE(carencia_leite_dias, 0) AS leite INTO v_prod FROM produtos WHERE id = v_produto_id;
                    v_dose := NULLIF(btrim(COALESCE(v_f->>'dose', '') || ' ' || COALESCE(v_f->>'unidade', '')), '');
                    INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, produto, produto_id, dose, data_manejo, status, observacao, veterinario,
                                          carencia_dias, carencia_abate_dias, carencia_leite_dias, origem)
                    VALUES (v_tenant, v_p.fazenda_id, p_animal_id, v_et.nome_etapa, 'medicamento', COALESCE(v_prod.nome, v_f->>'nome'), v_produto_id, v_dose,
                            v_et.data_prevista, 'PENDENTE', 'Protocolo Reprodutivo: ' || v_p.nome || ' ' || v_ref || ' [ETAPA:' || v_et.id || ']', v_p.tecnico_resp,
                            COALESCE(v_prod.abate, 0), COALESCE(v_prod.abate, 0), COALESCE(v_prod.leite, 0), 'PROTOCOLO_REPRODUTIVO');
                END LOOP;
            ELSE
                INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, produto, data_manejo, status, observacao, veterinario, origem)
                VALUES (v_tenant, v_p.fazenda_id, p_animal_id, v_et.nome_etapa, 'medicamento',
                        NULLIF(SPLIT_PART(COALESCE(v_et.instrucao, ''), E'\n', 1), ''), v_et.data_prevista, 'PENDENTE',
                        'Protocolo Reprodutivo: ' || v_p.nome || ' ' || v_ref || ' [ETAPA:' || v_et.id || ']', v_p.tecnico_resp, 'PROTOCOLO_REPRODUTIVO');
            END IF;
        END IF;
    END LOOP;
    IF v_p.tipo = 'Monta' THEN
        PERFORM public.fn_estacao_monta_expor(v_tenant, v_p.fazenda_id, p_animal_id, public.fn_hoje_tenant(), 'PROTOCOLO');
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.desfazer_etapa_protocolo(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.protocolo_retirar_matriz(uuid, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.protocolo_incluir_matriz(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desfazer_etapa_protocolo(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.protocolo_retirar_matriz(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.protocolo_incluir_matriz(uuid, uuid) TO authenticated;
