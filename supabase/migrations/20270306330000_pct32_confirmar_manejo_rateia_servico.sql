-- PCT-32 SAN-25: ao confirmar um manejo PENDENTE com custo de serviço, o valor é rateado entre os animais atendidos
-- (sanidade_animais.valor_servico) e entra no custo total do manejo. Partiu da definição viva de rpc_confirm_health_event.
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
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN := FALSE;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN := FALSE;
    v_tem_lotes BOOLEAN := FALSE;
    v_origem TEXT;
    v_obs TEXT;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Informe a fazenda do manejo para confirmá-lo (use a fazenda do próprio registro).' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id, validade_produto,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0), NULLIF(btrim(lote_produto), ''), origem, observacao
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel, v_validade,
         v_car_abate, v_car_leite, v_lote_prod, v_origem, v_obs
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    -- PCT-32 (SAN-15): o fármaco do protocolo reprodutivo pertence ao protocolo; confirmar por aqui daria baixa em
    -- dobro quando a etapa fosse executada. A etapa grava o manejo realizado (executar_etapa_protocolo).
    IF v_origem = 'PROTOCOLO_REPRODUTIVO' OR COALESCE(v_obs, '') LIKE '%[PROTOCOLO:%' THEN
        RAISE EXCEPTION 'Este manejo pertence a um protocolo reprodutivo; registre a etapa pelo protocolo (Reprodução > Protocolos).'
            USING ERRCODE = 'P0001';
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
        -- PCT-32 (SAN-24): produto estocável sem depósito confirmaria o manejo sem saída de estoque.
        IF v_is_storable AND p_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Nenhum depósito encontrado para dar baixa de "%". Cadastre um depósito nesta fazenda ou escolha o depósito no manejo.',
                COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- SAN-12: produto que exige responsável técnico / receituário só é confirmado com eles no registro do manejo.
    IF v_produto_id IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_veterinario)
           AND NOT EXISTS (SELECT 1 FROM sanidade s WHERE s.id = p_id AND NULLIF(btrim(s.veterinario), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O produto "%" exige o veterinário responsável. Edite o manejo e informe-o antes de confirmar.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;
        IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_receituario)
           AND NOT EXISTS (SELECT 1 FROM sanidade s WHERE s.id = p_id AND NULLIF(btrim(s.receituario), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O produto "%" exige o número do receituário veterinário. Edite o manejo e informe-o antes de confirmar.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Custo pelo custo médio do produto NA DATA do manejo (confirmação de manejo agendado com data passada).
    IF v_produto_id IS NOT NULL AND v_data_manejo < v_hoje THEN
        SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
          FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, p_deposito_id, v_data_manejo) i;
        IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
            v_custo_medio := v_cm_data;
            v_retro := TRUE;
        END IF;
    END IF;

    -- EST-29: depósito de terceiros (boitel/parceria): o produto é do dono do gado, a saída do razão já sai a custo zero;
    -- o custo do animal acompanha o razão (zero), em vez do custo médio do cadastro. Reaproveita o caminho do custo
    -- retroativo, que grava por UPDATE (não dispara o gatilho) e pede à saída para manter o custo informado.
    IF v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND public.fn_deposito_de_terceiros(p_deposito_id) THEN
        v_custo_medio := 0;
        v_retro := TRUE;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    -- Fase do custo pela DATA do manejo, não pelo dia da confirmação (PCT-14).
    v_fase := public.fn_fase_custo_em(v_auth_tenant,
                  COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id AND a.tenant_id = v_auth_tenant)),
                  v_data_manejo);
    IF v_lote_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque_produto(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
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
                       THEN public.fn_dose_para_estoque_produto(v_dose_txt, v_unidade, v_dose, v_produto_nome, v_produto_id)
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

    -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
    -- (UPDATE só das colunas valor_* não dispara aquele gatilho).
    IF v_retro THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo_medio,
               valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
         WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
    END IF;

    -- PCT-32 SAN-25: custo de serviço do manejo pendente é rateado igualmente entre os animais atendidos ao confirmar.
    IF COALESCE((SELECT custo_servico FROM sanidade WHERE id = p_id AND tenant_id = v_auth_tenant), 0) > 0 THEN
        UPDATE sanidade_animais sa
           SET valor_servico = round(s.custo_servico / n.qtd, 4),
               valor_total_aplicado = COALESCE(sa.valor_total_aplicado, 0) - COALESCE(sa.valor_servico, 0) + round(s.custo_servico / n.qtd, 4)
          FROM sanidade s, (SELECT count(*) AS qtd FROM sanidade_animais WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant) n
         WHERE sa.sanidade_id = p_id AND sa.tenant_id = v_auth_tenant AND s.id = p_id AND n.qtd > 0;
    END IF;

    UPDATE sanidade
       SET status = 'REALIZADO',
           carencia_abate_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_abate_dias END,
           carencia_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_dias END,
           carencia_leite_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_leite ELSE carencia_leite_dias END,
           custo = CASE WHEN v_produto_id IS NOT NULL OR COALESCE(custo_servico, 0) > 0
                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                        WHERE sanidade_id = p_id), custo)
                        ELSE custo END,
           updated_at = NOW()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_retro THEN
        PERFORM set_config('tauze.manter_custo', '1', true);
    END IF;
    -- PCT-21 (SAN-07 / VIVO-05): a saída baixa o lote do frasco informado e a validade vem do estoque.
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_lote_prod IS NOT NULL THEN
        SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
          FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, p_deposito_id) s WHERE s.papel = 'SALDO';
        IF v_tem_lotes THEN
            SELECT s.validade INTO v_validade
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, p_deposito_id) s
             WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                    v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
            v_lote_ok := TRUE;
            IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
                RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                    v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
            END IF;
            UPDATE sanidade SET validade_produto = v_validade WHERE id = p_id AND tenant_id = v_auth_tenant;
        END IF;
    END IF;
    -- EST-29: reserva de estoque e receituário veterinário.
    IF v_produto_id IS NOT NULL THEN
        PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, p_id, v_produto_id, p_deposito_id,
            CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data_manejo);
    END IF;
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo,
            quantidade, custo_unitario, data_movimentacao,
            origem_destino, responsavel, lote, data_validade
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_produto_id, p_deposito_id, 'SAIDA',
            v_total_qty, v_custo_medio, v_data_manejo,
            'Manejo Sanitário confirmado [REF:' || p_id || ']', 'Sistema Automático',
            CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END
        );
    END IF;
    PERFORM set_config('tauze.manter_custo', '', true);
END;
$function$;
