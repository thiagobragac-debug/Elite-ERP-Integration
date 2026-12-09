-- PCT-10 · SAN-02 — Confirmar manejo agendado com as mesmas travas do lançamento novo.
-- Antes: produto do estoque sem dose virava "1 unidade por animal" (lote de 300 baixava 300 frascos), a
-- validade do frasco não era conferida, a carência não era recalculada pelo cadastro e a fase
-- (RECRIA/CONFINAMENTO) não era gravada em sanidade_animais.
-- Parte da definição VIVA de rpc_confirm_health_event (09/12/2026), mantendo a guarda de perfil.
-- Dia de hoje no fuso de Brasília (SAN-22), não CURRENT_DATE do servidor.
-- Todas as travas rodam ANTES de qualquer gravação: se falhar, o manejo continua PENDENTE e sem baixa.

CREATE OR REPLACE FUNCTION public.rpc_confirm_health_event(p_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    v_deposito_sel UUID;
    v_validade DATE;
    v_fase TEXT := 'RECRIA';
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_car_abate INT;
    v_car_leite INT;
    v_prod_abate INT := 0;
    v_prod_leite INT := 0;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar manejos sanitários.';
    END IF;
    v_auth_tenant := auth_helpers.get_auth_tenant();
    IF p_tenant_id != v_auth_tenant THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id, validade_produto,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0)
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel, v_validade,
         v_car_abate, v_car_leite
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    IF v_data_manejo > v_hoje THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    IF v_produto_id IS NOT NULL THEN
        SELECT nome, custo_medio, is_storable,
               COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
               GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
               coalesce(carencia_leite_dias, 0)
        INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Produto não encontrado neste tenant.';
        END IF;
        v_custo_medio := COALESCE(v_custo_medio, 0);

        -- Mesmas travas do lançamento novo (register_health_event): sem dose a conversão devolve
        -- 1 unidade e baixaria 1 frasco por animal; frasco vencido não pode ser aplicado.
        IF coalesce(v_dose_txt, '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto antes de confirmar: sem ela o sistema baixaria 1 unidade do estoque por animal.'
                USING ERRCODE = 'P0001';
        END IF;
        IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
        -- Carência: vale a maior entre a da linha e a do cadastro atual do produto.
        v_car_abate := GREATEST(v_car_abate, v_prod_abate);
        v_car_leite := GREATEST(v_car_leite, v_prod_leite);

        IF v_deposito_sel IS NOT NULL THEN
            SELECT id INTO p_deposito_id
            FROM depositos
            WHERE id = v_deposito_sel AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
        END IF;
        IF p_deposito_id IS NULL THEN
        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;
        END IF;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    IF v_lote_id IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM confinamento WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                      AND status <> 'archived' AND deleted_at IS NULL) THEN
            v_fase := 'CONFINAMENTO';
        END IF;
        IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome)
                           ELSE public.parse_dose_numeric(v_dose_txt) END;
            v_total_qty := v_total_qty + v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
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
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
        );
    END IF;

    UPDATE sanidade
       SET status = 'REALIZADO',
           carencia_abate_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_abate_dias END,
           carencia_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_dias END,
           carencia_leite_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_leite ELSE carencia_leite_dias END,
           custo = CASE WHEN v_produto_id IS NOT NULL
                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                        WHERE sanidade_id = p_id), custo)
                        ELSE custo END,
           updated_at = NOW()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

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
$function$;
