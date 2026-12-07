-- =============================================================================
-- Romaneio: a venda/abate passa a gerar CONTA A RECEBER e valor por animal;
-- a transferência entre fazendas passa a MOVER os animais para a fazenda destino.
-- (revisão geral da Bovinocultura, 2026-12-07)
--
-- PROBLEMAS QUE ESTA MIGRATION RESOLVE
--   1. conclude_romaneio só mudava romaneios.status e animais.status. Nenhuma
--      receita entrava no Financeiro e animais.valor_venda ficava 0; a ficha do
--      animal vendido mostrava prejuízo (receita 0) e o caixa ficava sem a venda.
--      Agora, ao concluir um romaneio de ABATE ou VENDA com valor, cria-se UMA
--      conta a receber (PENDENTE, vence na data de chegada + 30 dias) ligada ao
--      romaneio (contas_receber.romaneio_id, único) e grava-se valor_venda por animal.
--      O valor é o ESTIMADO do embarque, proporcional aos animais que chegaram
--      vivos (mortos no transporte saem do valor). O acerto final com o frigorífico
--      (peso de gancho, bonificações) é ajustado no Financeiro.
--   2. TRANSFERENCIA marcava os animais como TRANSFERIDO e parava: a fazenda
--      destino nunca recebia o rebanho. Nova coluna romaneios.fazenda_destino_id;
--      quando informada, os animais que chegaram vivos passam a ATIVO na fazenda
--      destino (sem lote/pasto/romaneio de origem). Sem destino informado, mantém o
--      comportamento antigo (TRANSFERIDO).
--
-- SEGURANÇA: continua SECURITY DEFINER com a mesma checagem de tenant e de
-- permissão (bovinocultura/write) da versão anterior.
-- IDEMPOTENTE: pode ser reaplicada. NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

ALTER TABLE public.contas_receber
    ADD COLUMN IF NOT EXISTS romaneio_id uuid REFERENCES public.romaneios(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_contas_receber_romaneio
    ON public.contas_receber (romaneio_id) WHERE romaneio_id IS NOT NULL;

COMMENT ON COLUMN public.contas_receber.romaneio_id IS
    'Romaneio de venda/abate que originou esta conta; NULL para contas lançadas à mão.';

ALTER TABLE public.romaneios
    ADD COLUMN IF NOT EXISTS fazenda_destino_id uuid REFERENCES public.fazendas(id);

COMMENT ON COLUMN public.romaneios.fazenda_destino_id IS
    'Fazenda de destino quando tipo_destino = TRANSFERENCIA.';

CREATE OR REPLACE FUNCTION public.conclude_romaneio(
    p_id uuid,
    p_tipo_destino text,
    p_tenant_id uuid,
    p_chegada jsonb DEFAULT NULL::jsonb
)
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

    -- Primeiro os mortos; depois os demais recebem o status final do destino.
    IF v_mortos_ok > 0 THEN
        UPDATE animais SET status = 'MORTO'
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
        SET status = novo_status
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
