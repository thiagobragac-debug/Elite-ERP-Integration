-- ==========================================================================
-- ROMANEIOS — correções críticas da revisão de 2026-12-06
-- (NÃO aplicar com `supabase db push`: rodar manualmente no SQL Editor.)
-- Idempotente: pode rodar mais de uma vez.
--
-- 1) romaneios_animais: as RPCs gravam nela, mas nenhuma migration a criava
--    (embarque falhava com "relation romaneios_animais does not exist").
--    romaneio_historico: a migration 20260627120000 não estava aplicada no
--    banco; recriada aqui (tabela, política por tenant, trigger).
-- 2) codigo do romaneio: era o nº da GTA com UNIQUE GLOBAL (colidia entre
--    tenants e impedia reuso após cancelamento). Passa a ser sequencial
--    (RM-AAAA-NNNN, default da coluna), único por tenant; a GTA ganha índice
--    único próprio entre romaneios não cancelados.
-- 3) tipo_veiculo: aceita RODOTREM (a tela já configurava a capacidade).
-- 4) process_romaneio_embarque: trava animais (FOR UPDATE, ordem estável),
--    exige animal da fazenda informada, rejeita carga vazia/animal repetido/
--    peso inválido, exige comprador, destino e GTA, bloqueia GTA duplicada e
--    grava composicao_carga (agregada por categoria+raça, lida pelo PDF e
--    pelo painel de detalhes).
-- 5) conclude_romaneio: o destino vem do próprio romaneio, não do navegador
--    (p_tipo_destino fica só por compatibilidade e é ignorado). Romaneio
--    antigo sem tipo_destino não conclui como "ABATIDO" por omissão.
-- 6) update_romaneio_dados (novo): edição de dados documentais/logísticos de
--    romaneio Pendente (tudo) ou Em Trânsito (NF, placa, motorista, veículo,
--    observações e o tipo_destino quando ainda nulo). Animais, preço e valor
--    não mudam — para isso, cancelar e refazer o embarque.
-- ==========================================================================

-- ══════════════════════════════════════════════════════════════════════════
-- 1) Tabelas de apoio
-- ══════════════════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS public.romaneios_animais (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id      uuid NOT NULL REFERENCES public.tenants(id)   ON DELETE CASCADE,
    romaneio_id    uuid NOT NULL REFERENCES public.romaneios(id) ON DELETE CASCADE,
    animal_id      uuid NOT NULL REFERENCES public.animais(id)   ON DELETE CASCADE,
    peso_embarque  numeric,
    created_at     timestamptz NOT NULL DEFAULT now()
);

-- Caso a tabela já exista (criada à mão em algum ambiente), garante as colunas.
ALTER TABLE public.romaneios_animais ADD COLUMN IF NOT EXISTS tenant_id     uuid;
ALTER TABLE public.romaneios_animais ADD COLUMN IF NOT EXISTS peso_embarque numeric;
ALTER TABLE public.romaneios_animais ADD COLUMN IF NOT EXISTS created_at    timestamptz NOT NULL DEFAULT now();

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_constraint
        WHERE conname = 'romaneios_animais_romaneio_animal_uk'
          AND conrelid = 'public.romaneios_animais'::regclass
    ) THEN
        ALTER TABLE public.romaneios_animais
            ADD CONSTRAINT romaneios_animais_romaneio_animal_uk UNIQUE (romaneio_id, animal_id);
    END IF;
END $$;

CREATE INDEX IF NOT EXISTS idx_romaneios_animais_animal ON public.romaneios_animais (animal_id);
CREATE INDEX IF NOT EXISTS idx_romaneios_animais_tenant ON public.romaneios_animais (tenant_id, romaneio_id);

ALTER TABLE public.romaneios_animais ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "romaneios_animais_tenant" ON public.romaneios_animais;
CREATE POLICY "romaneios_animais_tenant" ON public.romaneios_animais
    FOR ALL USING (tenant_id = auth_helpers.get_auth_tenant())
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant());

CREATE TABLE IF NOT EXISTS public.romaneio_historico (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    romaneio_id      uuid NOT NULL REFERENCES public.romaneios(id) ON DELETE CASCADE,
    tenant_id        uuid NOT NULL REFERENCES public.tenants(id)   ON DELETE CASCADE,
    status_anterior  text,
    status_novo      text NOT NULL,
    usuario_id       uuid REFERENCES auth.users(id),
    created_at       timestamptz DEFAULT now(),
    observacao       text
);

CREATE INDEX IF NOT EXISTS idx_romaneio_historico_romaneio ON public.romaneio_historico (romaneio_id, created_at);

ALTER TABLE public.romaneio_historico ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Users can view history for their tenants"   ON public.romaneio_historico;
DROP POLICY IF EXISTS "Users can insert history for their tenants" ON public.romaneio_historico;
DROP POLICY IF EXISTS "romaneio_historico_select_tenant" ON public.romaneio_historico;
CREATE POLICY "romaneio_historico_select_tenant" ON public.romaneio_historico
    FOR SELECT USING (tenant_id = auth_helpers.get_auth_tenant());
-- Sem política de INSERT para o usuário: só o trigger (SECURITY DEFINER) grava.

CREATE OR REPLACE FUNCTION public.log_romaneio_status_change()
RETURNS TRIGGER AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (NEW.id, NEW.tenant_id, NULL, NEW.status, auth.uid(), 'Criação de romaneio');
    ELSIF TG_OP = 'UPDATE' AND OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO public.romaneio_historico (romaneio_id, tenant_id, status_anterior, status_novo, usuario_id, observacao)
        VALUES (NEW.id, NEW.tenant_id, OLD.status, NEW.status, auth.uid(), 'Alteração de status');
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DROP TRIGGER IF EXISTS romaneio_status_trigger ON public.romaneios;
CREATE TRIGGER romaneio_status_trigger
AFTER INSERT OR UPDATE ON public.romaneios
FOR EACH ROW EXECUTE FUNCTION public.log_romaneio_status_change();


-- ══════════════════════════════════════════════════════════════════════════
-- 2) codigo sequencial por tenant + GTA única entre romaneios ativos
-- ══════════════════════════════════════════════════════════════════════════
ALTER TABLE public.romaneios DROP CONSTRAINT IF EXISTS romaneios_codigo_key;
CREATE UNIQUE INDEX IF NOT EXISTS romaneios_tenant_codigo_uk ON public.romaneios (tenant_id, codigo);

DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM public.romaneios
        WHERE gta_numero IS NOT NULL AND status <> 'Cancelado'
        GROUP BY tenant_id, gta_numero, coalesce(gta_serie, '')
        HAVING count(*) > 1
    ) THEN
        RAISE NOTICE 'Há GTAs repetidas entre romaneios ativos: índice único romaneios_gta_ativa_uk NÃO criado. Resolva as duplicadas e rode de novo.';
    ELSE
        CREATE UNIQUE INDEX IF NOT EXISTS romaneios_gta_ativa_uk
            ON public.romaneios (tenant_id, gta_numero, coalesce(gta_serie, ''))
            WHERE gta_numero IS NOT NULL AND status <> 'Cancelado';
    END IF;
END $$;


-- ══════════════════════════════════════════════════════════════════════════
-- 3) tipo_veiculo: RODOTREM
-- ══════════════════════════════════════════════════════════════════════════
ALTER TABLE public.romaneios DROP CONSTRAINT IF EXISTS romaneios_tipo_veiculo_check;
ALTER TABLE public.romaneios
    ADD CONSTRAINT romaneios_tipo_veiculo_check
    CHECK (tipo_veiculo IS NULL OR tipo_veiculo IN ('TRUCK', 'CARRETA', 'BITREM', 'RODOTREM', 'OUTRO'));


-- ══════════════════════════════════════════════════════════════════════════
-- 4) process_romaneio_embarque
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.process_romaneio_embarque(
    p_payload JSONB,
    p_tenant_id UUID,
    p_fazenda_id UUID
) RETURNS UUID AS $$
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
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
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
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;


-- ══════════════════════════════════════════════════════════════════════════
-- 5) conclude_romaneio — destino vem do romaneio
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.conclude_romaneio(p_id UUID, p_tipo_destino TEXT, p_tenant_id UUID)
RETURNS VOID AS $$
DECLARE
    v_auth_tenant UUID;
    v_destino     TEXT;
    novo_status   TEXT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT tipo_destino INTO v_destino
    FROM romaneios
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'Em Trânsito'
    FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado ou não está mais no status Em Trânsito.';
    END IF;

    -- p_tipo_destino (vindo do navegador) é ignorado: vale o que foi gravado no embarque.
    IF v_destino IS NULL THEN
        RAISE EXCEPTION 'Este romaneio é anterior ao campo "Tipo de destino". Edite o romaneio e informe o destino (Abate, Venda ou Transferência) antes de concluir.';
    END IF;

    novo_status := CASE v_destino
        WHEN 'TRANSFERENCIA' THEN 'TRANSFERIDO'
        WHEN 'VENDA'         THEN 'VENDIDO'
        ELSE 'ABATIDO'
    END;

    UPDATE romaneios
    SET status = 'Concluído', data_chegada = CURRENT_DATE
    WHERE id = p_id AND tenant_id = v_auth_tenant;

    UPDATE animais
    SET status = novo_status
    WHERE romaneio_id = p_id AND tenant_id = v_auth_tenant AND status = 'EM_TRANSITO';
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;


-- ══════════════════════════════════════════════════════════════════════════
-- 6) update_romaneio_dados — edição documental/logística
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.update_romaneio_dados(
    p_id UUID,
    p_tenant_id UUID,
    p_dados JSONB
) RETURNS VOID AS $$
DECLARE
    v_auth_tenant UUID;
    v_row         RECORD;
    v_tipo        TEXT;
    v_veiculo     TEXT;
    v_comprador   TEXT;
    v_destino     TEXT;
    v_gta         TEXT;
    v_serie       TEXT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id IS DISTINCT FROM v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT * INTO v_row FROM romaneios WHERE id = p_id AND tenant_id = v_auth_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    IF v_row.status NOT IN ('Pendente', 'Em Trânsito') THEN
        RAISE EXCEPTION 'Só é possível editar romaneio Pendente ou Em Trânsito (este está %).', v_row.status;
    END IF;

    -- tipo_destino só pode ser definido se ainda estiver nulo (romaneios antigos).
    v_tipo := v_row.tipo_destino;
    IF v_tipo IS NULL THEN
        v_tipo := upper(nullif(btrim(p_dados->>'tipo_destino'), ''));
        IF v_tipo IS NOT NULL AND v_tipo NOT IN ('VENDA', 'ABATE', 'TRANSFERENCIA') THEN
            RAISE EXCEPTION 'Tipo de destino inválido.';
        END IF;
    END IF;

    v_veiculo := upper(nullif(btrim(p_dados->>'tipo_veiculo'), ''));
    IF v_veiculo IS NOT NULL AND v_veiculo NOT IN ('TRUCK', 'CARRETA', 'BITREM', 'RODOTREM', 'OUTRO') THEN
        RAISE EXCEPTION 'Tipo de veículo inválido.';
    END IF;
    v_veiculo := coalesce(v_veiculo, v_row.tipo_veiculo, 'TRUCK');

    IF v_row.status = 'Pendente' THEN
        v_comprador := nullif(btrim(p_dados->>'comprador'), '');
        v_destino   := nullif(btrim(p_dados->>'destino'), '');
        v_gta       := nullif(btrim(p_dados->>'gta_numero'), '');
        v_serie     := nullif(btrim(p_dados->>'gta_serie'), '');
        IF v_comprador IS NULL THEN RAISE EXCEPTION 'Informe o comprador / destinatário.'; END IF;
        IF v_destino   IS NULL THEN RAISE EXCEPTION 'Informe o destino do embarque.'; END IF;
        IF v_gta       IS NULL THEN RAISE EXCEPTION 'O número da GTA é obrigatório.'; END IF;

        IF EXISTS (
            SELECT 1 FROM romaneios r
            WHERE r.tenant_id = v_auth_tenant AND r.id <> p_id
              AND r.gta_numero = v_gta
              AND coalesce(r.gta_serie, '') = coalesce(v_serie, '')
              AND r.status <> 'Cancelado'
        ) THEN
            RAISE EXCEPTION 'Já existe outro romaneio ativo com a GTA % (série %).', v_gta, coalesce(v_serie, '—');
        END IF;

        UPDATE romaneios SET
            comprador      = v_comprador,
            comprador_cnpj = nullif(btrim(p_dados->>'comprador_cnpj'), ''),
            destino        = v_destino,
            data           = COALESCE((p_dados->>'data_embarque')::DATE, v_row.data),
            gta_numero     = v_gta,
            gta_serie      = v_serie,
            nfe            = nullif(btrim(p_dados->>'nfe_numero'), ''),
            placa          = nullif(btrim(p_dados->>'placa_veiculo'), ''),
            motorista      = nullif(btrim(p_dados->>'motorista'), ''),
            tipo_veiculo   = v_veiculo,
            observacoes    = nullif(btrim(p_dados->>'observacoes'), ''),
            tipo_destino   = v_tipo,
            updated_at     = now()
        WHERE id = p_id AND tenant_id = v_auth_tenant;
    ELSE
        UPDATE romaneios SET
            nfe          = nullif(btrim(p_dados->>'nfe_numero'), ''),
            placa        = nullif(btrim(p_dados->>'placa_veiculo'), ''),
            motorista    = nullif(btrim(p_dados->>'motorista'), ''),
            tipo_veiculo = v_veiculo,
            observacoes  = nullif(btrim(p_dados->>'observacoes'), ''),
            tipo_destino = v_tipo,
            updated_at   = now()
        WHERE id = p_id AND tenant_id = v_auth_tenant;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

REVOKE ALL ON FUNCTION public.update_romaneio_dados(UUID, UUID, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_romaneio_dados(UUID, UUID, JSONB) TO authenticated;

NOTIFY pgrst, 'reload schema';
