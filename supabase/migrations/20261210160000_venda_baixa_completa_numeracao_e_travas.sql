-- Venda e baixa de animais: saída completa e sem atalhos perigosos.
--
-- Achados da revisão ao vivo (2026-12-07) corrigidos aqui:
--
--  1. Venda/abate concluído só mudava o status: o animal vendido seguia com lote e pasto
--     (ocupando lotação), sem data de saída; o morto no caminhão ficava sem data e sem causa.
--     -> conclude_romaneio grava baixa_data/baixa_tipo/baixa_motivo, limpa lote e pasto e
--        registra o histórico de movimentação (de que lote saiu).
--  2. Numeração do romaneio: uma sequência global para todos os clientes (RM-2026-0033 no
--     primeiro romaneio do cliente) e lpad(4) cortava a partir de 10.000.
--     -> numeração por cliente e por ano (RM-AAAA-0001...), com trava contra concorrência.
--  3. Morte registrada sem causa; abate interno ignorava a carência de abate.
--     -> rpc_baixar_animal exige causa na morte e confere a carência no abate interno.
--  4. Animal vendido/abatido/em embarque podia ser excluído com um clique (some do histórico e
--     do resultado) e compra concluída podia ser apagada com meses de história dos animais.
--     -> rpc_soft_delete_animal recusa status de saída/embarque; desfazer/excluir compra recusa
--        quando algum animal já tem manejo, trato, reprodução, pesagem posterior ou embarque.
--
-- As funções abaixo partem da definição em produção (lida do banco em 2026-12-07); só os blocos
-- descritos acima foram inseridos.
--
-- Atenção: NUNCA aplicar com "supabase db push".
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

-- ─── 1. Venda/abate concluído ────────────────────────────────────────────────────────────────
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
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir romaneios.';
    END IF;

    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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
    v_chegada := coalesce(nullif(p_chegada->>'data_chegada', '')::date, CURRENT_DATE);
    IF v_chegada > CURRENT_DATE THEN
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
            baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' ELSE 'ABATE' END,
            baixa_motivo = CASE v_destino WHEN 'VENDA' THEN 'Venda' ELSE 'Abate' END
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
        END IF;
    END IF;
END;
$function$;

-- ─── 2. Numeração do romaneio por cliente e ano ──────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.trg_romaneios_codigo()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_ano  text := to_char((now() AT TIME ZONE 'America/Sao_Paulo')::date, 'YYYY');
    v_prox int;
BEGIN
    IF NEW.codigo IS NOT NULL AND btrim(NEW.codigo) <> '' THEN
        RETURN NEW;
    END IF;
    -- Dois romaneios simultâneos do mesmo cliente não pegam o mesmo número.
    PERFORM pg_advisory_xact_lock(hashtext('romaneio_codigo:' || NEW.tenant_id::text || ':' || v_ano));
    SELECT coalesce(max((substring(r.codigo FROM '-([0-9]+)$'))::int), 0) + 1
      INTO v_prox
      FROM public.romaneios r
     WHERE r.tenant_id = NEW.tenant_id AND r.codigo LIKE 'RM-' || v_ano || '-%';
    NEW.codigo := 'RM-' || v_ano || '-' || to_char(v_prox, 'FM0000');
    RETURN NEW;
END;
$function$;

ALTER TABLE public.romaneios ALTER COLUMN codigo DROP DEFAULT;
DROP TRIGGER IF EXISTS trg_00_romaneios_codigo ON public.romaneios;
CREATE TRIGGER trg_00_romaneios_codigo
    BEFORE INSERT ON public.romaneios
    FOR EACH ROW EXECUTE FUNCTION public.trg_romaneios_codigo();

-- ─── 3. Baixa de animal ──────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_baixar_animal(p_tenant_id uuid, p_animal_ids uuid[], p_tipo text, p_data date, p_motivo text DEFAULT NULL::text, p_causa text DEFAULT NULL::text)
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
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar baixa de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    v_status := CASE v_tipo
                  WHEN 'MORTE'          THEN 'MORTO'
                  WHEN 'DESCARTE'       THEN 'DESCARTADO'
                  WHEN 'ABATE_INTERNO'  THEN 'ABATIDO'
                  WHEN 'ROUBO_EXTRAVIO' THEN 'EXTRAVIADO'
                  ELSE NULL
                END;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Tipo de baixa inválido (use MORTE, DESCARTE, ABATE_INTERNO ou ROUBO_EXTRAVIO).'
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
       SET status       = v_status,
           lote_id      = NULL,
           pasto_id     = NULL,
           baixa_data   = p_data,
           baixa_tipo   = v_tipo,
           baixa_motivo = v_motivo,
           baixa_causa  = v_causa
     WHERE a.id = ANY (p_animal_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_antes = ROW_COUNT;

    -- Resumo da operação na auditoria (o trigger de animais já registra cada UPDATE)
    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'BAIXA', 'animais',
            'Baixa (' || v_tipo || ') de ' || v_antes || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
            jsonb_build_object('tipo', v_tipo, 'status', v_status, 'data', p_data, 'motivo', v_motivo,
                               'causa', v_causa, 'animais', to_jsonb(p_animal_ids)), now());

    RETURN jsonb_build_object('baixados', v_antes, 'status', v_status);
END;
$function$;

-- ─── 4. Exclusão de animal ───────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_animal(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_linhas integer;
  v_status text;
BEGIN
  SELECT upper(coalesce(status, '')) INTO v_status
    FROM public.animais
   WHERE id = p_id AND tenant_id = p_tenant_id AND deleted_at IS NULL;

  -- Animal que saiu (venda, abate, transferência) ou está em embarque tem lançamento financeiro e
  -- histórico atrelados: excluir apagava a venda do resultado. Erro de cadastro continua podendo
  -- ser excluído (ativo, quarentena, morto, descartado, extraviado).
  IF v_status IN ('VENDIDO', 'ABATIDO', 'TRANSFERIDO', 'EM_EMBARQUE', 'EM_TRANSITO') THEN
    RAISE EXCEPTION 'Este animal está % e não pode ser excluído: ele faz parte de um romaneio/venda. Cancele o romaneio (se ainda não concluído) ou mantenha o histórico.',
      CASE v_status WHEN 'EM_EMBARQUE' THEN 'em embarque' WHEN 'EM_TRANSITO' THEN 'em trânsito' ELSE lower(v_status) END
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.animais
     SET deleted_at = NOW(), status = 'EXCLUIDO'
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Animal não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;

  -- marca as pesagens do animal (uma vez só: não repete o prefixo em chamadas repetidas)
  UPDATE public.pesagens
     SET observacao = '[EXCLUIDO] ' || COALESCE(observacao, '')
   WHERE animal_id = p_id AND tenant_id = p_tenant_id
     AND COALESCE(observacao, '') NOT LIKE '[EXCLUIDO]%';
END;
$function$;

-- ─── 5. Desfazer/excluir compra ──────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_compra_desfazer_efeitos(p_tenant_id uuid, p_lote_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_prefixo   text := 'Compra de animais #' || upper(left(p_lote_id::text, 8));
    v_fora      int;
    v_pagas     int;
    v_contas    int;
    v_animais   int;
    v_pesagens  int := 0;
    v_ldest     uuid;
    v_lcusto    numeric;
    v_lqtd      int;
    v_lpeso     numeric;
BEGIN
    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) desta compra já foram vendidos, abatidos, movimentados ou baixados. Não é possível desfazer a compra.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    -- Compra concluída com histórico (manejo, trato, reprodução, embarque ou pesagem depois da
    -- chegada): apagar levava meses de história junto. Nesse caso o caminho é baixar os animais.
    IF EXISTS (
        SELECT 1 FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id AND a.deleted_at IS NULL
           AND (EXISTS (SELECT 1 FROM public.sanidade_animais x WHERE x.animal_id = a.id)
             OR EXISTS (SELECT 1 FROM public.sanidade x WHERE x.animal_id = a.id AND x.deleted_at IS NULL)
             OR EXISTS (SELECT 1 FROM public.nutricao_animais x WHERE x.animal_id = a.id)
             OR EXISTS (SELECT 1 FROM public.eventos_reprodutivos x WHERE x.animal_id = a.id AND x.deleted_at IS NULL)
             OR EXISTS (SELECT 1 FROM public.romaneios_animais x WHERE x.animal_id = a.id)
             OR EXISTS (SELECT 1 FROM public.pesagens x
                         WHERE x.animal_id = a.id AND x.deleted_at IS NULL
                           AND x.observacao IS DISTINCT FROM 'Pesagem de entrada — compra'
                           AND x.observacao IS DISTINCT FROM 'Pesagem de chegada — compra'))
    ) THEN
        RAISE EXCEPTION 'Os animais desta compra já têm histórico (manejo, trato, reprodução, pesagem ou embarque). Não é possível desfazer a compra; dê baixa nos animais.'
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_pagas
      FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'))
       AND upper(coalesce(c.status, '')) = 'PAGO';
    IF v_pagas > 0 THEN
        RAISE EXCEPTION 'Existem parcelas desta compra já pagas. Estorne o pagamento no Financeiro primeiro.'
            USING ERRCODE = 'P0001';
    END IF;

    DELETE FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'));
    GET DIAGNOSTICS v_contas = ROW_COUNT;

    -- Pesagens de entrada/chegada geradas pela compra (e qualquer outra dos animais da compra)
    UPDATE public.pesagens p
       SET deleted_at = now()
     WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
       AND p.animal_id IN (SELECT a.id FROM public.animais a
                            WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_id);
    GET DIAGNOSTICS v_pesagens = ROW_COUNT;

    UPDATE public.animais a
       SET deleted_at = now(), status = 'EXCLUIDO'
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL;
    GET DIAGNOSTICS v_animais = ROW_COUNT;

    -- Desfaz o que a compra somou no lote destino
    SELECT c.lote_destino_id, c.lote_custo_aplicado, c.lote_qtd_aplicada, c.lote_peso_aplicado_kg
      INTO v_ldest, v_lcusto, v_lqtd, v_lpeso
      FROM public.lotes_compra c
     WHERE c.id = p_lote_id AND c.tenant_id = p_tenant_id;

    IF v_ldest IS NOT NULL AND coalesce(v_lqtd, 0) > 0 THEN
        UPDATE public.lotes l
           SET custo_total_aquisicao = CASE WHEN l.custo_total_aquisicao IS NULL THEN NULL
                                            ELSE greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0) END,
               custo_por_cabeca      = CASE WHEN l.custo_total_aquisicao IS NOT NULL
                                             AND coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                            THEN round(greatest(l.custo_total_aquisicao - coalesce(v_lcusto, 0), 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            ELSE NULL END,
               peso_entrada          = CASE WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd > 0
                                             AND coalesce(l.peso_entrada, 0) > 0 AND coalesce(v_lpeso, 0) > 0
                                            THEN round(greatest(l.peso_entrada * l.quantidade_recebida - v_lpeso, 0)
                                                       / (l.quantidade_recebida - v_lqtd), 2)
                                            WHEN coalesce(l.quantidade_recebida, 0) - v_lqtd <= 0 THEN 0
                                            ELSE l.peso_entrada END,
               quantidade_recebida   = greatest(coalesce(l.quantidade_recebida, 0) - v_lqtd, 0)
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id;

        -- Lote que voltou a ficar vazio: limpa os dados descritivos que ESTA compra gravou
        -- (só se ainda forem iguais aos da compra; nunca apaga o que foi digitado à mão).
        UPDATE public.lotes l
           SET nf_numero  = CASE WHEN l.nf_numero  IS NOT DISTINCT FROM lc.nota_fiscal THEN NULL ELSE l.nf_numero END,
               finalidade = CASE WHEN l.finalidade IS NOT DISTINCT FROM lc.finalidade  THEN NULL ELSE l.finalidade END,
               data_inicio = CASE WHEN l.data_inicio IS NOT DISTINCT FROM lc.data_compra THEN NULL ELSE l.data_inicio END,
               fornecedor = CASE WHEN l.fornecedor IS NOT DISTINCT FROM
                                      (SELECT pa.nome FROM public.parceiros pa WHERE pa.id = lc.fornecedor_id)
                                 THEN NULL ELSE l.fornecedor END
          FROM public.lotes_compra lc
         WHERE l.id = v_ldest AND l.tenant_id = p_tenant_id
           AND lc.id = p_lote_id AND lc.tenant_id = p_tenant_id
           AND coalesce(l.quantidade_recebida, 0) = 0;

        UPDATE public.lotes_compra
           SET lote_custo_aplicado = NULL, lote_qtd_aplicada = NULL, lote_peso_aplicado_kg = NULL
         WHERE id = p_lote_id AND tenant_id = p_tenant_id;
    END IF;

    RETURN jsonb_build_object(
        'contas_removidas', v_contas,
        'animais_removidos', v_animais,
        'pesagens_removidas', v_pesagens
    );
END;
$function$;
