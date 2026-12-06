-- ═══════════════════════════════════════════════════════════════════════════
-- SANIDADE — conversão da dose para a UNIDADE DO ESTOQUE do produto
--
-- Problema: a dose digitada ("2 ml", "0,5 L", "1ml/50kg") era lida só como número
-- e debitada do estoque como se já estivesse na unidade do produto. Produto em
-- litros com dose de 2 ml debitava 2 L; custo (custo_medio × dose) saía errado.
--
-- Regra (conforme o cadastro do estoque — produtos.unidade):
--   * dose SEM unidade ("2")            => já está na unidade do estoque (carrinho do app);
--   * mesma unidade do estoque          => sem conversão;
--   * mesma família (ml/L; g/kg/ton)    => converte (2 ml de produto em L = 0,002);
--   * por peso ("1ml/50kg")             => n × peso do ANIMAL ÷ 50 kg, depois converte;
--   * unidades sem equivalência (dose, un, saco vs ml/kg etc.) => ERRO claro:
--     o produto precisa ser cadastrado na unidade em que a dose é aplicada.
--
-- Aplicar NO TERMINAL, dentro de C:\Saas (NUNCA `supabase db push`):
--   npx supabase db query --linked -f supabase/migrations/20260908140000_sanidade_conversao_unidade_dose.sql
-- ═══════════════════════════════════════════════════════════════════════════


-- ── Normaliza o texto de unidade p/ um nome canônico ────────────────────────
CREATE OR REPLACE FUNCTION public.fn_unidade_canonica(p_unidade text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE lower(regexp_replace(btrim(COALESCE(p_unidade, '')), '[.\s]+$', ''))
    WHEN 'ml' THEN 'ml' WHEN 'cc' THEN 'ml' WHEN 'mililitro' THEN 'ml' WHEN 'mililitros' THEN 'ml'
    WHEN 'l' THEN 'l' WHEN 'lt' THEN 'l' WHEN 'litro' THEN 'l' WHEN 'litros' THEN 'l'
    WHEN 'mg' THEN 'mg' WHEN 'miligrama' THEN 'mg' WHEN 'miligramas' THEN 'mg'
    WHEN 'g' THEN 'g' WHEN 'gr' THEN 'g' WHEN 'grama' THEN 'g' WHEN 'gramas' THEN 'g'
    WHEN 'kg' THEN 'kg' WHEN 'kgs' THEN 'kg' WHEN 'quilo' THEN 'kg' WHEN 'quilos' THEN 'kg'
    WHEN 't' THEN 'ton' WHEN 'ton' THEN 'ton' WHEN 'tonelada' THEN 'ton' WHEN 'toneladas' THEN 'ton'
    WHEN 'un' THEN 'un' WHEN 'und' THEN 'un' WHEN 'unid' THEN 'un' WHEN 'unidade' THEN 'un' WHEN 'unidades' THEN 'un'
    WHEN 'dose' THEN 'dose' WHEN 'doses' THEN 'dose'
    WHEN 'saco' THEN 'saco' WHEN 'sacos' THEN 'saco'
    ELSE lower(btrim(COALESCE(p_unidade, '')))
  END;
$$;

-- Família (só unidades que se convertem entre si) e fator até a unidade base
-- (ml para volume; g para massa).
CREATE OR REPLACE FUNCTION public.fn_unidade_familia(p_canonica text)
RETURNS text
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE p_canonica
    WHEN 'ml' THEN 'VOLUME' WHEN 'l' THEN 'VOLUME'
    WHEN 'mg' THEN 'MASSA' WHEN 'g' THEN 'MASSA' WHEN 'kg' THEN 'MASSA' WHEN 'ton' THEN 'MASSA'
    ELSE NULL
  END;
$$;

CREATE OR REPLACE FUNCTION public.fn_unidade_fator_base(p_canonica text)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE p_canonica
    WHEN 'ml' THEN 1::numeric WHEN 'l' THEN 1000::numeric
    WHEN 'mg' THEN 0.001::numeric WHEN 'g' THEN 1::numeric WHEN 'kg' THEN 1000::numeric WHEN 'ton' THEN 1000000::numeric
    ELSE NULL
  END;
$$;


-- ── Dose (texto) -> quantidade NA UNIDADE DO ESTOQUE, para UM animal ─────────
-- p_peso: peso do animal em kg (só usado em dose por peso, ex.: "1ml/50kg").
CREATE OR REPLACE FUNCTION public.fn_dose_para_estoque(
    p_dose text,
    p_unidade_estoque text,
    p_peso numeric DEFAULT NULL,
    p_produto text DEFAULT NULL
) RETURNS numeric
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_txt text := lower(replace(COALESCE(p_dose, ''), ',', '.'));
    v_m text[];
    v_n numeric;
    v_tok text;
    v_ref_kg numeric;
    v_est text := public.fn_unidade_canonica(p_unidade_estoque);
    v_dose_un text;
BEGIN
    -- Dose por peso: "1ml/50kg", "1 ml / 50 kg", "5ml/100g"
    v_m := regexp_match(v_txt, '([0-9]+(?:\.[0-9]+)?)\s*([a-z]*)\s*/\s*([0-9]+(?:\.[0-9]+)?)\s*(kg|g)\y');
    IF v_m IS NOT NULL THEN
        v_n := v_m[1]::numeric;
        v_tok := v_m[2];
        v_ref_kg := v_m[3]::numeric * CASE WHEN v_m[4] = 'g' THEN 0.001 ELSE 1 END;
        IF v_ref_kg <= 0 THEN
            RAISE EXCEPTION 'Dose "%" inválida (referência de peso zero).', p_dose;
        END IF;
        IF p_peso IS NULL OR p_peso <= 0 THEN
            RAISE EXCEPTION 'A dose "%" é por peso, mas o animal não tem peso atual registrado. Registre a pesagem antes do manejo.', p_dose;
        END IF;
        v_n := v_n * p_peso / v_ref_kg;
    ELSE
        v_m := regexp_match(v_txt, '([0-9]+(?:\.[0-9]+)?)\s*([a-z]*)');
        IF v_m IS NULL THEN
            RETURN 1;                       -- sem número: 1 unidade (comportamento legado)
        END IF;
        v_n := v_m[1]::numeric;
        v_tok := v_m[2];
        IF v_n = 0 THEN
            RETURN 1;
        END IF;
    END IF;

    v_dose_un := public.fn_unidade_canonica(v_tok);

    -- Sem unidade na dose: já é a quantidade na unidade do estoque (carrinho do app).
    IF v_dose_un = '' OR v_est = '' OR v_dose_un = v_est THEN
        RETURN round(v_n, 6);
    END IF;

    IF public.fn_unidade_familia(v_dose_un) IS NOT NULL
       AND public.fn_unidade_familia(v_dose_un) = public.fn_unidade_familia(v_est) THEN
        RETURN round(v_n * public.fn_unidade_fator_base(v_dose_un) / public.fn_unidade_fator_base(v_est), 6);
    END IF;

    RAISE EXCEPTION 'A dose "%" não converte para a unidade do estoque do produto%: "%". Cadastre o produto na unidade em que a dose é aplicada (ex.: ml ou L) ou informe a dose nessa unidade.',
        p_dose,
        CASE WHEN p_produto IS NULL OR p_produto = '' THEN '' ELSE ' "' || p_produto || '"' END,
        p_unidade_estoque;
END;
$$;


-- ══════════════════════════════════════════════════════════════════════════
-- register_health_event — dose convertida POR ANIMAL (custo e estoque corretos)
-- ══════════════════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.register_health_event(p_payload JSON, p_tenant_id UUID, p_fazenda_id UUID)
RETURNS VOID AS $$
DECLARE
    v_auth_tenant UUID;
    item JSON;
    v_sanidade_id UUID;
    v_produto_id UUID;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_custo_medio NUMERIC;
    v_is_storable BOOLEAN;
    v_deposito_id UUID;
    v_animal RECORD;
    v_fase TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC;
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

        v_produto_id := NULLIF(item->>'produto_id', '')::UUID;
        v_produto_nome := item->>'produto';
        v_unidade := NULL;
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
            SELECT nome, custo_medio, is_storable,
                   COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0),
                   COALESCE(carencia_leite_dias, 0)
            INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
            FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Produto não encontrado neste tenant.';
            END IF;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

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
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque(item->>'dose', v_unidade, 1, v_produto_nome);
            END IF;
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

        v_fase := 'RECRIA';
        v_total_qty := 0;
        IF v_lote_id IS NOT NULL THEN
            IF EXISTS (SELECT 1 FROM confinamento WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status <> 'archived' AND deleted_at IS NULL) THEN
                v_fase := 'CONFINAMENTO';
            END IF;

            FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome)
                               ELSE public.parse_dose_numeric(item->>'dose') END;
                v_total_qty := v_total_qty + v_dose;
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSE
            SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_dose, v_produto_nome)
                           ELSE public.parse_dose_numeric(item->>'dose') END;
            v_total_qty := v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal_id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
            );
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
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
    END LOOP;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;


-- ══════════════════════════════════════════════════════════════════════════
-- rpc_confirm_health_event — mesma conversão por animal ao confirmar um PENDENTE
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
    v_dose_txt TEXT;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC := 0;
    v_custo_medio NUMERIC := 0;
    v_is_storable BOOLEAN := FALSE;
    v_animal RECORD;
    p_deposito_id UUID;
BEGIN
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    IF v_data_manejo > CURRENT_DATE THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    IF v_produto_id IS NOT NULL THEN
        SELECT nome, custo_medio, is_storable,
               COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un')
        INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        v_custo_medio := COALESCE(v_custo_medio, 0);

        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    IF v_lote_id IS NOT NULL THEN
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome)
                           ELSE public.parse_dose_numeric(v_dose_txt) END;
            v_total_qty := v_total_qty + v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo
            );
        END LOOP;
    ELSIF v_animal_id IS NOT NULL THEN
        SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        v_dose := CASE WHEN v_produto_id IS NOT NULL
                       THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_dose, v_produto_nome)
                       ELSE public.parse_dose_numeric(v_dose_txt) END;
        v_total_qty := v_dose;
        INSERT INTO sanidade_animais (
            tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo
        );
    END IF;

    UPDATE sanidade SET status = 'REALIZADO', updated_at = NOW() WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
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
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;
