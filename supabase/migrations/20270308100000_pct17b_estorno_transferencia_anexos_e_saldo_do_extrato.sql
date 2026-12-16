-- PCT-17b · pendências do PCT-17 (estorno): transferência entre fazendas, anexos do título apagado e saldo do extrato (FIN-06).
-- Partiu das definições VIVAS (pg_get_functiondef) em 15/12/2026: trg_animal_fazenda_so_romaneio e estornar_conclusao_romaneio.
-- Recriadas aqui (se outro pacote recriar, a última aplicada vence): trg_animal_fazenda_so_romaneio, estornar_conclusao_romaneio.
-- Novas: tabela extrato_saldos, financeiro_extrato_saldo_gravar, financeiro_extrato_confronto. Idempotente.

-- 1. Guarda de troca de fazenda: o estorno da conclusão pode devolver o animal à fazenda de origem (app.romaneio_estorno).
CREATE OR REPLACE FUNCTION public.trg_animal_fazenda_so_romaneio()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL                                   -- migration, rotina interna
     OR OLD.fazenda_id IS NULL                            -- animal ainda sem fazenda: pode receber a primeira
     OR NEW.fazenda_id IS NOT DISTINCT FROM OLD.fazenda_id
     OR OLD.deleted_at IS NOT NULL
     OR COALESCE(current_setting('app.romaneio_estorno', true), '') = '1'   -- PCT-17b: estorno da conclusão da transferência
     OR upper(coalesce(OLD.status, '')) NOT IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO') THEN
    RETURN NEW;
  END IF;
  IF upper(OLD.status) = 'EM_TRANSITO' AND EXISTS (
       SELECT 1 FROM romaneios r
        WHERE r.id = OLD.romaneio_id AND r.tenant_id = OLD.tenant_id
          AND r.tipo_destino = 'TRANSFERENCIA' AND r.fazenda_destino_id = NEW.fazenda_id) THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'O animal % não pode trocar de fazenda por aqui. Transferência entre fazendas é feita pelo Romaneio (tipo Transferência), que registra GTA e transporte.', OLD.brinco
    USING ERRCODE = 'P0001';
END $function$;

-- 2. Estorno da conclusão: agora também transferência com fazenda de destino e devolve os anexos apagados.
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



-- 3. Saldo do extrato (OFX traz o saldo final) x saldo do sistema na mesma data.
CREATE TABLE IF NOT EXISTS public.extrato_saldos (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         uuid NOT NULL REFERENCES public.tenants(id),
    conta_bancaria_id uuid NOT NULL REFERENCES public.contas_bancarias(id) ON DELETE CASCADE,
    data              date NOT NULL,
    saldo             numeric(14,2) NOT NULL,
    arquivo           text,
    created_at        timestamptz NOT NULL DEFAULT now(),
    UNIQUE (conta_bancaria_id, data)
);
ALTER TABLE public.extrato_saldos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS extrato_saldos_select ON public.extrato_saldos;
CREATE POLICY extrato_saldos_select ON public.extrato_saldos FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
REVOKE ALL ON public.extrato_saldos FROM anon;
GRANT SELECT ON public.extrato_saldos TO authenticated;

CREATE OR REPLACE FUNCTION public.financeiro_extrato_saldo_gravar(p_conta_id uuid, p_data date, p_saldo numeric, p_arquivo text DEFAULT NULL)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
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

-- Saldo do sistema na data do extrato = saldo de hoje desfeito dos movimentos posteriores à data.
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
BEGIN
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

REVOKE ALL ON FUNCTION public.financeiro_extrato_saldo_gravar(uuid, date, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_extrato_saldo_gravar(uuid, date, numeric, text) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.financeiro_extrato_confronto(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_extrato_confronto(uuid) TO authenticated, service_role;
