-- ═══════════════════════════════════════════════════════════════════════════
-- SANIDADE — correções críticas (revisão de 2026-12-06)
--
--  1. Tabelas de protocolo sanitário (a migration 20260627000001 nunca foi
--     aplicada: a Central de Protocolos dava "Erro ao buscar protocolos").
--     Recriação IDEMPOTENTE, com sementes protegidas contra duplicidade.
--  2. get_sanitary_coverage: "cobertura" era o literal 98.5. Agora é real
--     (animais vivos com vacina REALIZADA nos últimos 12 meses), o custo/UA é
--     o custo do mês dividido pelas UAs vivas e as aplicações ignoram excluídas.
--  3. parse_dose_numeric: "2,5 ml" virava 25 (a regex apagava a vírgula).
--  4. register_health_event: passa a gravar via, local, aplicador, receituário,
--     data de revisão, temperatura, custo e carencia_dias; herda a carência do
--     produto quando o formulário não informa; valida status, data futura,
--     alvo e produto do tenant; aceita animal em QUARENTENA; escolha de
--     depósito determinística.
--  5. rpc_confirm_health_event: mesmo parser de dose e mesmo critério de animal.
--  6. rpc_delete_health_event: idempotente (2ª chamada não duplica estornos) e
--     só estorna SAÍDAS ainda não estornadas.
--  7. CHECKs mínimos em sanidade (NOT VALID: não reprovam linhas antigas).
--
-- Aplicar NO TERMINAL, dentro de C:\Saas (NUNCA `supabase db push`):
--   npx supabase db query --linked -f supabase/migrations/20260908130000_sanidade_correcoes_criticas.sql
-- ═══════════════════════════════════════════════════════════════════════════


-- ══════════════════════════════════════════════════════════════════════════
-- 1) Protocolos sanitários (idempotente)
-- ══════════════════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS public.protocolo_sanitario_templates (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id     uuid REFERENCES public.tenants(id) ON DELETE CASCADE,
  fazenda_id    uuid REFERENCES public.fazendas(id),
  nome          text NOT NULL,
  descricao     text,
  categoria     text NOT NULL DEFAULT 'VACINAÇÃO',
  is_sistema    boolean NOT NULL DEFAULT false,
  status        text NOT NULL DEFAULT 'ativo',
  created_at    timestamptz DEFAULT now()
);

ALTER TABLE public.protocolo_sanitario_templates ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "protocolo_sanitario_templates_read" ON public.protocolo_sanitario_templates;
CREATE POLICY "protocolo_sanitario_templates_read" ON public.protocolo_sanitario_templates
  FOR SELECT USING (tenant_id IS NULL OR tenant_id = auth_helpers.get_auth_tenant());

DROP POLICY IF EXISTS "protocolo_sanitario_templates_write" ON public.protocolo_sanitario_templates;
CREATE POLICY "protocolo_sanitario_templates_write" ON public.protocolo_sanitario_templates
  FOR ALL
  USING (tenant_id = auth_helpers.get_auth_tenant() AND is_sistema = false)
  WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND is_sistema = false);

CREATE TABLE IF NOT EXISTS public.protocolo_sanitario_etapas (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id     uuid NOT NULL REFERENCES public.protocolo_sanitario_templates(id) ON DELETE CASCADE,
  dia_relativo    integer NOT NULL DEFAULT 0,
  produto_id      uuid REFERENCES public.produtos(id),
  produto_nome    text,
  dose            text,
  via             text,
  ordem           integer NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_protocolo_sanitario_etapas_template
  ON public.protocolo_sanitario_etapas (template_id);

ALTER TABLE public.protocolo_sanitario_etapas ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "protocolo_sanitario_etapas_read" ON public.protocolo_sanitario_etapas;
CREATE POLICY "protocolo_sanitario_etapas_read" ON public.protocolo_sanitario_etapas
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.protocolo_sanitario_templates t
      WHERE t.id = template_id
        AND (t.tenant_id IS NULL OR t.tenant_id = auth_helpers.get_auth_tenant())
    )
  );

DROP POLICY IF EXISTS "protocolo_sanitario_etapas_write" ON public.protocolo_sanitario_etapas;
CREATE POLICY "protocolo_sanitario_etapas_write" ON public.protocolo_sanitario_etapas
  FOR ALL
  USING (
    EXISTS (
      SELECT 1 FROM public.protocolo_sanitario_templates t
      WHERE t.id = template_id
        AND t.tenant_id = auth_helpers.get_auth_tenant()
        AND t.is_sistema = false
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.protocolo_sanitario_templates t
      WHERE t.id = template_id
        AND t.tenant_id = auth_helpers.get_auth_tenant()
        AND t.is_sistema = false
    )
  );

-- Sementes do sistema: só entram se ainda não existirem (re-executar é seguro).
DO $$
DECLARE
  v_template_id uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.protocolo_sanitario_templates
                 WHERE is_sistema AND nome = 'Vermifugação Estratégica') THEN
    INSERT INTO public.protocolo_sanitario_templates (nome, descricao, categoria, is_sistema)
    VALUES ('Vermifugação Estratégica', 'Protocolo base de controle de parasitas para todo o rebanho.', 'SANIDADE', true)
    RETURNING id INTO v_template_id;

    INSERT INTO public.protocolo_sanitario_etapas (template_id, dia_relativo, produto_nome, dose, via, ordem)
    VALUES (v_template_id, 0, 'Ivermectina 3.5%', '1ml/50kg', 'Subcutânea', 0);
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.protocolo_sanitario_templates
                 WHERE is_sistema AND nome = 'Protocolo Clostridiose') THEN
    INSERT INTO public.protocolo_sanitario_templates (nome, descricao, categoria, is_sistema)
    VALUES ('Protocolo Clostridiose', 'Vacinação e reforço contra Clostridiose.', 'VACINAÇÃO', true)
    RETURNING id INTO v_template_id;

    INSERT INTO public.protocolo_sanitario_etapas (template_id, dia_relativo, produto_nome, dose, via, ordem)
    VALUES
      (v_template_id, 0,  'Clostridiose 10v',      '2ml', 'Subcutânea', 0),
      (v_template_id, 30, 'Reforço Clostridiose',  '2ml', 'Subcutânea', 1);
  END IF;
END $$;


-- ══════════════════════════════════════════════════════════════════════════
-- 3) Parser de dose: aceita vírgula decimal ("2,5 ml" = 2.5) e pega o 1º número
--    ("1ml/50kg" = 1). Sem número ou zero => 1 (comportamento legado).
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.parse_dose_numeric(p_dose text)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT COALESCE(
    NULLIF(
      substring(replace(COALESCE(p_dose, ''), ',', '.') FROM '[0-9]+(?:\.[0-9]+)?')::numeric,
      0
    ),
    1
  );
$$;


-- ══════════════════════════════════════════════════════════════════════════
-- 2) get_sanitary_coverage real
--    cobertura   = % de animais vivos (ATIVO/QUARENTENA) com vacina REALIZADA
--                  nos últimos 12 meses (direto, por sanidade_animais ou lote legado)
--    custo_ua    = custo sanitário do mês / UAs vivas (450 kg PV = 1 UA)
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.get_sanitary_coverage(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
    v_auth_tenant UUID;
    v_total INT := 0;
    v_vacinados INT := 0;
    v_ua NUMERIC := 0;
    v_custo_mes NUMERIC := 0;
    v_aplicacoes_mes INT := 0;
    v_mes DATE := date_trunc('month', CURRENT_DATE)::date;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT COUNT(*),
           COALESCE(SUM(COALESCE(NULLIF(a.peso_atual, 0), 450) / 450.0), 0),
           COUNT(*) FILTER (WHERE EXISTS (
               SELECT 1 FROM sanidade s
               WHERE s.tenant_id = v_auth_tenant
                 AND s.deleted_at IS NULL
                 AND s.status = 'REALIZADO'
                 AND lower(COALESCE(s.tipo, '')) = 'vacina'
                 AND s.data_manejo >= CURRENT_DATE - INTERVAL '365 days'
                 AND (
                       s.animal_id = a.id
                    OR EXISTS (SELECT 1 FROM sanidade_animais sa
                               WHERE sa.sanidade_id = s.id AND sa.animal_id = a.id)
                    OR (s.animal_id IS NULL AND s.lote_id IS NOT NULL AND s.lote_id = a.lote_id
                        AND NOT EXISTS (SELECT 1 FROM sanidade_animais sa2 WHERE sa2.sanidade_id = s.id))
                 )
           ))
    INTO v_total, v_ua, v_vacinados
    FROM animais a
    WHERE a.tenant_id = v_auth_tenant
      AND a.deleted_at IS NULL
      AND a.status IN ('ATIVO', 'QUARENTENA')
      AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    SELECT COUNT(*) INTO v_aplicacoes_mes
    FROM sanidade s
    WHERE s.tenant_id = v_auth_tenant
      AND s.deleted_at IS NULL
      AND s.status = 'REALIZADO'
      AND s.data_manejo >= v_mes
      AND (p_fazenda_id IS NULL OR s.fazenda_id = p_fazenda_id);

    SELECT COALESCE(SUM(sa.valor_total_aplicado), 0) INTO v_custo_mes
    FROM sanidade_animais sa
    JOIN sanidade s ON s.id = sa.sanidade_id AND s.deleted_at IS NULL AND s.status = 'REALIZADO'
    WHERE sa.tenant_id = v_auth_tenant
      AND sa.data_aplicacao >= v_mes
      AND (p_fazenda_id IS NULL OR sa.fazenda_id = p_fazenda_id);

    RETURN jsonb_build_object(
        'cobertura',      CASE WHEN v_total > 0 THEN round(100.0 * v_vacinados / v_total, 1) ELSE 0 END,
        'aplicacoes_mes', v_aplicacoes_mes,
        'custo_ua',       CASE WHEN v_ua > 0 THEN round(v_custo_mes / v_ua, 2) ELSE 0 END,
        'animais_total',  v_total,
        'animais_vacinados', v_vacinados
    );
END;
$$;


-- ══════════════════════════════════════════════════════════════════════════
-- 4) register_health_event
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.register_health_event(p_payload JSON, p_tenant_id UUID, p_fazenda_id UUID)
RETURNS VOID AS $$
DECLARE
    v_auth_tenant UUID;
    item JSON;
    v_sanidade_id UUID;
    v_produto_id UUID;
    v_custo_medio NUMERIC;
    v_is_storable BOOLEAN;
    v_deposito_id UUID;
    v_animal RECORD;
    v_fase TEXT;
    v_dose NUMERIC;
    v_status TEXT;
    v_data DATE;
    v_animal_id UUID;
    v_lote_id UUID;
    v_carencia_abate INT;
    v_carencia_leite INT;
    v_prod_abate INT;
    v_prod_leite INT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > CURRENT_DATE THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL THEN
            RAISE EXCEPTION 'Informe o animal ou o lote alvo do manejo sanitário.';
        END IF;
        IF v_animal_id IS NOT NULL AND v_lote_id IS NOT NULL THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal OU lote.';
        END IF;
        IF v_animal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Animal não encontrado neste tenant.';
        END IF;
        IF v_lote_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM lotes WHERE id = v_lote_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Lote não encontrado neste tenant.';
        END IF;

        -- Produto: por id (validado no tenant) ou, no legado, pelo nome.
        v_produto_id := NULLIF(item->>'produto_id', '')::UUID;
        v_custo_medio := 0;
        v_is_storable := FALSE;
        v_deposito_id := NULL;
        v_prod_abate := 0;
        v_prod_leite := 0;

        IF v_produto_id IS NULL AND COALESCE(item->>'produto', '') <> '' THEN
            SELECT id INTO v_produto_id FROM produtos
            WHERE nome = (item->>'produto') AND tenant_id = v_auth_tenant AND deleted_at IS NULL
            ORDER BY created_at LIMIT 1;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            SELECT custo_medio, is_storable,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0),
                   COALESCE(carencia_leite_dias, 0)
            INTO v_custo_medio, v_is_storable, v_prod_abate, v_prod_leite
            FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Produto não encontrado neste tenant.';
            END IF;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        -- Carência: o que o formulário informou; se vazio, a do cadastro do produto.
        -- (Nunca menor que a do produto: reduzir carência exige corrigir o cadastro.)
        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);
        v_carencia_leite := GREATEST(COALESCE(NULLIF(item->>'carencia_leite_dias', '')::INT, 0), v_prod_leite, 0);

        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            created_at, updated_at
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            item->>'tipo', v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            NOW(), NOW()
        ) RETURNING id INTO v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            CONTINUE;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            SELECT id INTO v_deposito_id
            FROM depositos
            WHERE tenant_id = v_auth_tenant
              AND deleted_at IS NULL
              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
            LIMIT 1;
        END IF;

        v_dose := public.parse_dose_numeric(item->>'dose');

        v_fase := 'RECRIA';
        IF v_lote_id IS NOT NULL THEN
            IF EXISTS (SELECT 1 FROM confinamento WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status <> 'archived' AND deleted_at IS NULL) THEN
                v_fase := 'CONFINAMENTO';
            END IF;

            FOR v_animal IN (SELECT id FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
            LOOP
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSE
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal_id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
            );
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL THEN
            DECLARE
                v_num_animais INT;
                v_total_qty NUMERIC;
            BEGIN
                IF v_animal_id IS NOT NULL THEN
                    v_num_animais := 1;
                ELSE
                    SELECT COUNT(*) INTO v_num_animais FROM animais
                    WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL;
                END IF;

                v_total_qty := v_dose * v_num_animais;

                IF v_total_qty > 0 THEN
                    INSERT INTO movimentacoes_estoque (
                        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                        quantidade, custo_unitario, data_movimentacao,
                        origem_destino, responsavel
                    ) VALUES (
                        v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                        v_total_qty, v_custo_medio, v_data,
                        'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                        COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático')
                    );
                END IF;
            END;
        END IF;
    END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;


-- ══════════════════════════════════════════════════════════════════════════
-- 5) rpc_confirm_health_event — mesmo parser de dose e mesmo critério de animal
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.rpc_confirm_health_event(
    p_id uuid,
    p_tenant_id uuid,
    p_fazenda_id uuid
) RETURNS void AS $$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_lote_id UUID;
    v_data_manejo DATE;
    v_produto_id UUID;
    v_dose NUMERIC;
    v_custo_medio NUMERIC := 0;
    v_is_storable BOOLEAN := FALSE;
    v_animal RECORD;
    v_num_animais INT;
    v_total_qty NUMERIC;
    p_deposito_id UUID;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id,
           public.parse_dose_numeric(dose)
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    IF v_data_manejo > CURRENT_DATE THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    UPDATE sanidade SET status = 'REALIZADO', updated_at = NOW() WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_produto_id IS NOT NULL THEN
        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;

        SELECT custo_medio, is_storable INTO v_custo_medio, v_is_storable
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        v_custo_medio := COALESCE(v_custo_medio, 0);
    END IF;

    IF v_lote_id IS NOT NULL THEN
        FOR v_animal IN (SELECT id FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo
            );
        END LOOP;
        SELECT COUNT(*) INTO v_num_animais FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL;
    ELSIF v_animal_id IS NOT NULL THEN
        INSERT INTO sanidade_animais (
            tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo
        );
        v_num_animais := 1;
    ELSE
        v_num_animais := 0;
    END IF;

    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL THEN
        v_total_qty := v_dose * v_num_animais;
        IF v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, p_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data_manejo,
                'Manejo Sanitário confirmado [REF:' || p_id || ']', 'Sistema Automático'
            );
        END IF;
    END IF;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;


-- ══════════════════════════════════════════════════════════════════════════
-- 6) rpc_delete_health_event — idempotente
--    A exclusão (soft delete) é feita PRIMEIRO, só se o registro ainda não foi
--    excluído; sem isso, uma 2ª chamada duplicava os estornos de estoque.
--    Só estorna SAÍDAS ligadas ao registro que ainda não foram estornadas.
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.rpc_delete_health_event(p_id UUID, p_tenant_id UUID)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE sanidade
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, CURRENT_DATE,
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW()
    FROM movimentacoes_estoque m
    WHERE m.tenant_id = v_auth_tenant
      AND m.tipo = 'SAIDA'
      AND m.origem_destino LIKE '%[REF:' || p_id || ']%'
      AND m.origem_destino NOT LIKE '[ESTORNO%'
      AND NOT EXISTS (
          SELECT 1 FROM movimentacoes_estoque e
          WHERE e.tenant_id = v_auth_tenant
            AND e.tipo = 'ENTRADA'
            AND e.origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:' || p_id || ']%'
      );

    DELETE FROM sanidade_animais
    WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
END;
$$;


-- ══════════════════════════════════════════════════════════════════════════
-- 7) CHECKs mínimos (NOT VALID: valem para novas linhas, não reprovam as antigas)
-- ══════════════════════════════════════════════════════════════════════════
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'sanidade_status_check' AND conrelid = 'public.sanidade'::regclass) THEN
        ALTER TABLE public.sanidade
            ADD CONSTRAINT sanidade_status_check
            CHECK (status IN ('REALIZADO', 'PENDENTE', 'CANCELADO')) NOT VALID;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'sanidade_carencia_check' AND conrelid = 'public.sanidade'::regclass) THEN
        ALTER TABLE public.sanidade
            ADD CONSTRAINT sanidade_carencia_check
            CHECK (COALESCE(carencia_dias, 0) >= 0
               AND COALESCE(carencia_abate_dias, 0) >= 0
               AND COALESCE(carencia_leite_dias, 0) >= 0) NOT VALID;
    END IF;
END $$;
