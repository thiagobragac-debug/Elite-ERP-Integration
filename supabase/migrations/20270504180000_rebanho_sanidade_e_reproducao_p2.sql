-- Lote 14 (REB-09, REB-11, SAN-06, SAN-09, REP-03, REP-05)
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.trg_sincroniza_peso_animal()', '1df7b126c3f025fdfc6804acffad6446'),
    ('public.fn_categoria_animal(text,date,boolean,integer,text,numeric,numeric,numeric,date)', '66658d52d17d6dc147bd7b3d1007d304'),
    ('public.rpc_delete_health_event(uuid,uuid)', '32516055de2b96f5a61962a481cf350d'),
    ('public.register_health_event(json,uuid,uuid)', 'f97906d9213d781d2e55cd554a9ac9bb'),
    ('public.register_reproduction_event(jsonb,uuid,text,jsonb,jsonb,uuid)', '3b9a84a9959f2b399a86f8ecf9509af6')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- REB-09: animal sem nenhuma pesagem fica sem data de última pesagem (antes ganhava a do nascimento e sumia da lista "sem pesar").
CREATE OR REPLACE FUNCTION public.trg_sincroniza_peso_animal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_animal_id UUID;
  v_ultimo_peso NUMERIC;
  v_ultima_data DATE;
BEGIN
  -- Identifica qual animal foi afetado
  IF TG_OP = 'DELETE' THEN
    v_animal_id := OLD.animal_id;
  ELSE
    v_animal_id := NEW.animal_id;
  END IF;

  -- Busca o peso mais recente para este animal (ignorando registros soft-deleted)
  SELECT peso, data_pesagem 
  INTO v_ultimo_peso, v_ultima_data
  FROM public.pesagens
  WHERE animal_id = v_animal_id
    AND deleted_at IS NULL
  ORDER BY data_pesagem DESC, created_at DESC
  LIMIT 1;

  -- Atualiza a tabela animais
  -- Se v_ultimo_peso for NULL (ex: deletou a única pesagem), 
  -- poderíamos usar o peso_inicial ou NULL. No ERP usaremos NULL e deixaremos a UI tratar.
  UPDATE public.animais
  SET peso_atual = COALESCE(v_ultimo_peso, peso_inicial),
      data_ultima_pesagem = v_ultima_data
  WHERE id = v_animal_id;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$function$;

UPDATE public.animais a SET data_ultima_pesagem = NULL
 WHERE a.data_ultima_pesagem IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM public.pesagens p WHERE p.animal_id = a.id AND p.deleted_at IS NULL);

-- REB-11: bezerro com menos de um mês é bezerro (a idade 0 era lida como "sem data de nascimento").
CREATE OR REPLACE FUNCTION public.fn_categoria_animal(p_sexo text, p_nascimento date, p_castrado boolean, p_partos integer, p_finalidade text, p_peso numeric, p_peso_boi_gordo numeric, p_idade_vaca numeric, p_em date)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  SELECT CASE
    WHEN upper(p_sexo) = 'M' THEN
      CASE
        WHEN i.meses IS NULL THEN CASE WHEN coalesce(p_peso, 0) >= p_peso_boi_gordo THEN 'Boi Gordo' END
        WHEN i.meses <= 12 THEN 'Bezerro'
        WHEN i.meses <= 24 THEN CASE WHEN coalesce(p_castrado, false) THEN 'Novilho' ELSE 'Garrote' END
        WHEN NOT coalesce(p_castrado, false) AND lower(coalesce(p_finalidade, '')) LIKE 'reprod%' THEN 'Touro'
        WHEN coalesce(p_peso, 0) >= p_peso_boi_gordo THEN 'Boi Gordo'
        ELSE 'Boi Magro'
      END
    WHEN upper(p_sexo) = 'F' THEN
      CASE
        WHEN coalesce(p_partos, 0) > 0 THEN 'Vaca'
        WHEN i.meses IS NULL THEN NULL
        WHEN i.meses > p_idade_vaca THEN 'Vaca'
        WHEN i.meses <= 12 THEN 'Bezerra'
        ELSE 'Novilha'
      END
  END
  FROM (SELECT CASE WHEN p_nascimento IS NOT NULL THEN greatest(0,
          (extract(year FROM age(p_em, p_nascimento)) * 12 + extract(month FROM age(p_em, p_nascimento)))::int)
        END AS meses) i
$function$;

-- SAN-06: excluir manejo com carência de abate correndo tem a mesma exigência de reduzir a carência: aprovação em Sanidade.
CREATE OR REPLACE FUNCTION public.rpc_delete_health_event(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'approve') AND EXISTS (
        SELECT 1 FROM sanidade s
         WHERE s.id = p_id AND s.tenant_id = v_auth_tenant AND s.deleted_at IS NULL AND upper(coalesce(s.status, '')) = 'REALIZADO'
           AND greatest(coalesce(s.carencia_abate_dias, 0), coalesce(s.carencia_dias, 0)) > 0
           AND s.data_manejo::date + greatest(coalesce(s.carencia_abate_dias, 0), coalesce(s.carencia_dias, 0)) >= public.fn_hoje_tenant()) THEN
        RAISE EXCEPTION 'CARENCIA_VIGENTE: este manejo tem carência de abate correndo. Excluir libera os animais para venda, então exige permissão de aprovação em Sanidade.'
            USING ERRCODE = 'P0001';
    END IF;

    UPDATE sanidade
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW(),
        custo = 0 -- PCT-38/INT-30: manejo excluído não carrega custo (o estoque é devolvido logo abaixo)
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    -- PCT-32 (SAN-18): os reforços ainda pendentes deste manejo saem junto (o reforço realizado fica, é fato).
    UPDATE sanidade SET status = 'CANCELADO', deleted_at = NOW(), updated_at = NOW(), custo = 0
     WHERE tenant_id = v_auth_tenant AND manejo_origem_id = p_id AND status = 'PENDENTE' AND deleted_at IS NULL;

    -- a marca estorno_de só é aceita pela guarda do estoque (PCT-09) quando o estorno vem pelo documento
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at, lote, data_validade, observacao
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, public.fn_hoje_tenant(),
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW(),
        m.lote, CASE WHEN m.data_validade >= public.fn_hoje_tenant() THEN m.data_validade END,
        'estorno_de:' || m.id::text
    FROM movimentacoes_estoque m
    WHERE m.tenant_id = v_auth_tenant
      AND m.tipo = 'SAIDA'
      AND m.origem_destino LIKE '%[REF:' || p_id || ']%'
      AND m.origem_destino NOT LIKE '[ESTORNO%'
      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                       WHERE x.tenant_id = v_auth_tenant AND x.observacao = 'estorno_de:' || m.id::text)
      AND NOT EXISTS (
          SELECT 1 FROM movimentacoes_estoque e
          WHERE e.tenant_id = v_auth_tenant
            AND e.tipo = 'ENTRADA'
            AND e.origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:' || p_id || ']%'
      );
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);

    PERFORM public.fn_sanidade_saida_estornar(v_auth_tenant, p_id);

    DELETE FROM sanidade_animais
    WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

-- SAN-09: sem depósito escolhido, a baixa sai de um depósito da fazenda que tenha saldo do produto (antes: do mais antigo, vazio ou não).
CREATE OR REPLACE FUNCTION public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    v_sel UUID[];
    v_servico NUMERIC := 0;
    v_n_alvos INT;
    v_carencia_abate INT;
    v_carencia_leite INT;
    v_prod_abate INT;
    v_prod_leite INT;
    v_deposito_req UUID;
    v_validade DATE;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_tipo TEXT;
    v_origem TEXT;
    v_proto_id UUID;
    v_cal_id UUID;
    v_caso_id UUID;
    v_caso_novo UUID;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN;
    v_tem_lotes BOOLEAN;
    v_sem_baixa BOOLEAN;
    v_caso JSON;
    v_client UUID;
    v_ids UUID[] := ARRAY[]::UUID[];
    v_pos INT := 0;
    v_origem_id UUID;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL
          AND current_setting('tauze.origem_reproducao', true) IS DISTINCT FROM '1'
          AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para lançar o manejo sanitário (o modo "todas as fazendas" só consulta).' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_pos := v_pos + 1;
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;
        -- SAN-13: manejo de uma SELEÇÃO de animais = 1 linha em sanidade, N em sanidade_animais, 1 movimento de estoque.
        -- O item da seleção tem um client_uuid só (bloco do PCT-30 abaixo), então o reenvio não duplica linha nem estoque.
        v_sel := NULL;
        -- SAN-25: custo de serviço (honorário, exame) sem insumo de estoque; rateado igualmente entre os animais atendidos.
        v_servico := COALESCE(NULLIF(item->>'custo_servico', '')::NUMERIC, 0);
        IF v_servico < 0 THEN
            RAISE EXCEPTION 'O custo do serviço não pode ser negativo.';
        END IF;
        IF json_typeof(item->'animal_ids') = 'array' AND json_array_length(item->'animal_ids') > 0 THEN
            SELECT array_agg(DISTINCT x::UUID) INTO v_sel FROM json_array_elements_text(item->'animal_ids') x;
        END IF;

        -- PCT-30 (UX-03): reenvio da fila offline. Item com client_uuid já gravado é pulado ANTES de qualquer
        -- efeito (estoque, custo, caso clínico): reenviar o mesmo trabalho nunca baixa o frasco duas vezes.
        -- O id existente entra em v_ids para o "reforco_de" dos itens seguintes continuar apontando certo.
        v_client := NULLIF(item->>'client_uuid', '')::UUID;
        IF v_client IS NOT NULL THEN
            SELECT id INTO v_sanidade_id FROM sanidade WHERE tenant_id = v_auth_tenant AND client_uuid = v_client;
            IF v_sanidade_id IS NOT NULL THEN
                v_ids := v_ids || v_sanidade_id;
                CONTINUE;
            END IF;
        END IF;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > v_hoje THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_sel IS NOT NULL AND (v_animal_id IS NOT NULL OR v_lote_id IS NOT NULL) THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal, lote OU seleção de animais.';
        END IF;
        IF v_sel IS NOT NULL AND (SELECT count(*) FROM animais WHERE id = ANY(v_sel) AND tenant_id = v_auth_tenant
                                   AND deleted_at IS NULL AND status IN ('ATIVO', 'QUARENTENA')) <> cardinality(v_sel) THEN
            RAISE EXCEPTION 'A seleção tem animal inexistente, de outra conta ou já baixado.';
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL AND v_sel IS NULL THEN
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

        -- PCT-21 (SAN-05): "tipo" é a NATUREZA do manejo (vacina, vermífugo...); a origem vai em coluna própria.
        v_tipo := item->>'tipo';
        v_origem := upper(COALESCE(NULLIF(btrim(item->>'origem'), ''), ''));
        IF v_origem = '' THEN
            v_origem := CASE
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[PROTOCOLO:%' THEN 'PROTOCOLO_REPRODUTIVO'
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[REF:%' THEN 'EVENTO_REPRODUTIVO'
                WHEN upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN 'PROTOCOLO_SANITARIO'
                ELSE 'MANUAL' END;
        END IF;
        IF v_origem NOT IN ('MANUAL', 'PROTOCOLO_SANITARIO', 'PROTOCOLO_REPRODUTIVO', 'EVENTO_REPRODUTIVO', 'CALENDARIO') THEN
            RAISE EXCEPTION 'Origem do manejo inválida: %.', v_origem;
        END IF;
        IF upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN
            v_tipo := CASE WHEN lower(COALESCE(item->>'titulo', '') || ' ' || COALESCE(item->>'produto', '')) LIKE '%vacin%'
                           THEN 'vacina' ELSE 'medicamento' END;
        END IF;
        v_proto_id := NULLIF(item->>'protocolo_sanitario_id', '')::UUID;
        IF v_proto_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM protocolo_sanitario_templates WHERE id = v_proto_id AND (is_sistema OR tenant_id = v_auth_tenant)
        ) THEN
            RAISE EXCEPTION 'Protocolo sanitário não encontrado neste tenant.';
        END IF;
        v_origem_id := NULL;
        IF COALESCE(item->>'reforco_de', '') ~ '^[0-9]+$' THEN
            v_origem_id := v_ids[(item->>'reforco_de')::INT + 1];
        END IF;
        v_cal_id := NULLIF(item->>'calendario_item_id', '')::UUID;
        IF v_cal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM calendario_sanitario WHERE id = v_cal_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Item do calendário sanitário não encontrado neste tenant.';
        END IF;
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

        -- PCT-21 (SAN-04): etapa de protocolo sem produto do estoque só passa com "sem baixa de estoque" marcado e
        -- a carência de abate informada: do contrário o animal ficaria liberado para o embarque no dia seguinte.
        IF v_origem = 'PROTOCOLO_SANITARIO' AND v_produto_id IS NULL THEN
            v_sem_baixa := lower(COALESCE(item->>'sem_baixa', 'false')) IN ('true', 't', '1');
            IF NOT v_sem_baixa OR COALESCE(item->>'carencia_abate_dias', '') !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'A etapa "%" do protocolo não tem produto do estoque: escolha o produto ou marque "sem baixa de estoque" e informe a carência de abate em dias.',
                    COALESCE(NULLIF(item->>'produto', ''), item->>'titulo', '—') USING ERRCODE = 'P0001';
            END IF;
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

        -- Produto do estoque sem dose: a conversão devolvia "1 unidade" e baixava 1 frasco/litro/kg
        -- POR ANIMAL (300 cabeças = 300 frascos). Só vale para manejo realizado: o agendado pode
        -- ser completado na confirmação.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL
           AND COALESCE(item->>'dose', '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto "%": sem ela o sistema baixaria 1 unidade do estoque por animal.',
                COALESCE(v_produto_nome, item->>'produto', '—') USING ERRCODE = 'P0001';
        END IF;

        -- Frasco vencido não pode ser aplicado: rastreabilidade do produto (lote e validade).
        v_validade := NULLIF(item->>'validade_produto', '')::DATE;
        IF v_status = 'REALIZADO' AND v_validade IS NOT NULL AND v_validade < v_data THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;

        /*lote6*/ -- carência da via usada, quando for maior que a geral do produto
        IF v_produto_id IS NOT NULL THEN
            SELECT GREATEST(v_prod_abate, COALESCE((carencias_via -> upper(COALESCE(item->>'via_aplicacao', '')) ->> 'abate')::int, 0))
              INTO v_prod_abate FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        END IF;
        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);
        v_carencia_leite := GREATEST(COALESCE(NULLIF(item->>'carencia_leite_dias', '')::INT, 0), v_prod_leite, 0);

        v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
        IF v_deposito_req IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM depositos
             WHERE id = v_deposito_req AND tenant_id = v_auth_tenant AND deleted_at IS NULL
               AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ) THEN
            RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
        END IF;

        -- PCT-21 (SAN-08): caso clínico. "caso_id" continua um caso aberto do animal; "caso_novo" abre um (uma vez por
        -- chamada, mesmo com vários fármacos) na mesma transação do manejo.
        v_caso_id := NULLIF(item->>'caso_id', '')::UUID;
        v_caso := item->'caso_novo';
        IF v_caso_id IS NOT NULL OR (v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}')) THEN
            IF v_animal_id IS NULL THEN
                RAISE EXCEPTION 'Caso clínico é por animal: escolha um animal (não um lote) para tratar um caso.';
            END IF;
        END IF;
        IF v_caso_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM sanidade_casos WHERE id = v_caso_id AND tenant_id = v_auth_tenant
                              AND animal_id = v_animal_id AND status IN ('ABERTO', 'CRONICO')) THEN
                RAISE EXCEPTION 'O caso clínico informado não está aberto para este animal.';
            END IF;
        ELSIF v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}') THEN
            IF v_caso_novo IS NULL THEN
                INSERT INTO sanidade_casos (tenant_id, fazenda_id, animal_id, lote_id_na_abertura, doenca_id,
                                            descricao, data_inicio, gravidade, status, created_by)
                VALUES (v_auth_tenant, p_fazenda_id, v_animal_id,
                        (SELECT lote_id FROM animais WHERE id = v_animal_id),
                        NULLIF(v_caso->>'doenca_id', '')::UUID,
                        NULLIF(btrim(COALESCE(v_caso->>'descricao', '')), ''),
                        v_data, COALESCE(NULLIF(v_caso->>'gravidade', '')::SMALLINT, 1), 'ABERTO', auth.uid())
                RETURNING id INTO v_caso_novo;
            END IF;
            v_caso_id := v_caso_novo;
        END IF;

        -- SAN-12: produto que exige responsável técnico / receituário (cadastro do produto) só é aplicado com eles informados.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL THEN
            IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_veterinario)
               AND COALESCE(btrim(COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), '')), '') = '' THEN
                RAISE EXCEPTION 'O produto "%" exige o veterinário responsável. Informe-o no manejo.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
            IF EXISTS (SELECT 1 FROM produtos pr WHERE pr.id = v_produto_id AND pr.exige_receituario)
               AND COALESCE(btrim(COALESCE(item->>'receituario', '')), '') = '' THEN
                RAISE EXCEPTION 'O produto "%" exige o número do receituário veterinário. Informe-o no manejo.', COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
        END IF;
        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            deposito_id, lote_produto, validade_produto, created_at, updated_at,
            origem, protocolo_sanitario_id, calendario_item_id, caso_id, manejo_origem_id, client_uuid,
            alvo_tipo, alvo_qtd, alvo_animais, custo_servico, prestador_id
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            v_tipo, v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            v_deposito_req, NULLIF(btrim(item->>'lote_produto'), ''), v_validade, NOW(), NOW(),
            v_origem, v_proto_id, v_cal_id, v_caso_id, v_origem_id, v_client,
            CASE WHEN v_sel IS NOT NULL THEN 'SELECAO' END, cardinality(v_sel),
            -- SAN-01: agendado ainda não tem sanidade_animais (é ela que gera custo e carência): os escolhidos ficam aqui.
            CASE WHEN v_status = 'PENDENTE' THEN v_sel END,
            v_servico, NULLIF(item->>'prestador_id', '')::UUID
        ) ON CONFLICT (tenant_id, client_uuid) WHERE client_uuid IS NOT NULL DO NOTHING
        RETURNING id INTO v_sanidade_id;
        -- corrida entre dois reenvios: quem perdeu o índice único não repete os efeitos
        IF v_sanidade_id IS NULL THEN
            SELECT id INTO v_sanidade_id FROM sanidade WHERE tenant_id = v_auth_tenant AND client_uuid = v_client;
            v_ids := v_ids || v_sanidade_id;
            CONTINUE;
        END IF;
        v_ids := v_ids || v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, 1, v_produto_nome, v_produto_id);
            END IF;
            CONTINUE;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
            IF v_deposito_req IS NOT NULL THEN
                SELECT id INTO v_deposito_id
                FROM depositos
                WHERE id = v_deposito_req
                  AND tenant_id = v_auth_tenant
                  AND deleted_at IS NULL
                  AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL);
                IF v_deposito_id IS NULL THEN
                    RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
                END IF;
            ELSE
            SELECT id INTO v_deposito_id
            FROM depositos
            WHERE tenant_id = v_auth_tenant
              AND deleted_at IS NULL
              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC,
                     EXISTS (SELECT 1 FROM saldos_estoque se WHERE se.deposito_id = depositos.id AND se.produto_id = v_produto_id AND se.quantidade > 0) DESC,
                     created_at, id
            LIMIT 1;
            END IF;
        END IF;

        -- PCT-32 (SAN-24): produto estocável sem depósito gravaria o manejo e o custo sem nenhuma saída de estoque.
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NULL THEN
            RAISE EXCEPTION 'Nenhum depósito encontrado para dar baixa de "%". Cadastre um depósito nesta fazenda ou escolha o depósito no lançamento.',
                COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
        END IF;

        -- Custo pelo custo médio do produto NA DATA do manejo (lançamento retroativo). Sem histórico de
        -- entradas até a data, vale o custo atual (nunca recalcula com zero).
        v_retro := FALSE;
        IF v_produto_id IS NOT NULL AND v_data < v_hoje THEN
            SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
              FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, v_deposito_id, v_data) i;
            IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                v_custo_medio := v_cm_data;
                v_retro := TRUE;
            END IF;
        END IF;

        -- EST-29: depósito de terceiros (boitel/parceria): o produto é do dono do gado, a saída do razão já sai a custo zero;
        -- o custo do animal acompanha o razão (zero), em vez do custo médio do cadastro. Reaproveita o caminho do custo
        -- retroativo, que grava por UPDATE (não dispara o gatilho) e pede à saída para manter o custo informado.
        IF v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito_id) THEN
            v_custo_medio := 0;
            v_retro := TRUE;
        END IF;

        v_total_qty := 0;
        -- Fase do custo pela DATA do manejo, não pelo dia em que foi digitado (PCT-14): CONFINAMENTO se o lote tinha
        -- confinamento aberto naquele dia. Manejo de um animal só usa o lote em que ele está.
        v_fase := public.fn_fase_custo_em(v_auth_tenant,
                      COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = COALESCE(v_animal_id, v_sel[1]) AND a.tenant_id = v_auth_tenant)),
                      v_data);
        IF v_sel IS NOT NULL THEN
        FOR v_animal IN (SELECT a.id, a.peso_atual FROM animais a WHERE a.id = ANY(v_sel) AND a.tenant_id = v_auth_tenant)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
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
        ELSIF v_lote_id IS NOT NULL THEN

            IF NOT EXISTS (SELECT 1 FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data)) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT c.id, c.peso_atual FROM public.fn_animais_do_lote_em(v_auth_tenant, v_lote_id, v_data) c)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome, v_produto_id)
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
                           THEN public.fn_dose_para_estoque_produto(item->>'dose', v_unidade, v_dose, v_produto_nome, v_produto_id)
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

        -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
        -- (UPDATE só das colunas valor_* não dispara aquele gatilho) e pede à saída para manter o custo informado.
        IF v_retro THEN
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_medio,
                   valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
             WHERE sanidade_id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM set_config('tauze.manter_custo', '1', true);
        END IF;

        -- PCT-21 (SAN-07 / VIVO-05): o lote do frasco é o lote do ESTOQUE de onde a saída baixa, e a validade vem do
        -- razão. Produto sem lote controlado mantém o texto digitado (só rastreio no manejo).
        v_lote_prod := NULLIF(btrim(item->>'lote_produto'), '');
        v_lote_ok := FALSE;
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL THEN
            SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s WHERE s.papel = 'SALDO';
            IF v_lote_prod IS NOT NULL AND v_tem_lotes THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                        v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
                END IF;
                v_lote_ok := TRUE;
                IF v_validade IS NOT NULL AND v_validade < v_data THEN
                    RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                        v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
                END IF;
                UPDATE sanidade SET validade_produto = v_validade WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            END IF;
        END IF;

        -- EST-29: reserva de estoque e receituário veterinário (vale para manejo agendado e realizado).
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade SET reserva_id = NULLIF(item->>'reserva_id', '')::uuid WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, v_sanidade_id, v_produto_id, v_deposito_id,
                CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data);
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, lote, data_validade, centro_custo, lote_pecuario_id, animal_id
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data,
                'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático'),
                CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END,
                'bovinocultura', COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id)), v_animal_id
            );
        END IF;

        PERFORM set_config('tauze.manter_custo', '', true);

        IF v_servico > 0 THEN
            SELECT count(*) INTO v_n_alvos FROM sanidade_animais WHERE sanidade_id = v_sanidade_id;
            IF v_n_alvos > 0 THEN
                UPDATE sanidade_animais
                   SET valor_servico = round(v_servico / v_n_alvos, 4),
                       valor_total_aplicado = COALESCE(valor_total_aplicado, 0) + round(v_servico / v_n_alvos, 4)
                 WHERE sanidade_id = v_sanidade_id;
            END IF;
        END IF;
        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.
        IF v_produto_id IS NOT NULL OR v_servico > 0 THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = v_sanidade_id), custo)
             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
        END IF;
    END LOOP;
END;
$function$;

-- REP-03: data futura ou anterior ao nascimento da matriz é recusada também no servidor.
-- REP-05: toque "Prenha" sem cobertura conhecida e sem dias de gestação é recusado: a previsão de parto sairia da data do toque.
CREATE OR REPLACE FUNCTION public.register_reproduction_event(p_repro_payload jsonb, p_animal_id uuid, p_resultado text, p_produtos jsonb, p_insert_payload jsonb, p_event_id uuid DEFAULT NULL::uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_event_id UUID := p_event_id;
    v_valida_regras BOOLEAN := (p_event_id IS NULL);   -- BOV-B-04: edição que muda data/resultado/tipo/gestação também é validada
    v_mudou BOOLEAN;
    v_total_custo_repro NUMERIC := 0;
    v_produto JSONB;
    v_sanidade_id UUID;
    v_produto_db RECORD;
    v_custo_unit NUMERIC;
    v_qtd NUMERIC;
    v_tem_produtos BOOLEAN;
    v_substituir BOOLEAN := COALESCE((p_repro_payload->>'substituir_produtos')::BOOLEAN, false);
    v_fazenda UUID := NULLIF(p_insert_payload->>'fazenda_id', '')::UUID;
    v_tipo TEXT := p_repro_payload->>'tipo_evento';
    v_data_evento DATE := (p_repro_payload->>'data_evento')::DATE;
    v_dias INT := NULLIF(p_repro_payload->>'dias_gestacao', '')::INT;
    v_cobertura DATE := NULLIF(p_repro_payload->>'data_cobertura', '')::DATE;
    v_responsavel TEXT;
    v_animal RECORD;
    v_carencia INT;
    v_deposito UUID;
    v_is_storable BOOLEAN;
    v_prod_nome TEXT;
    v_inapta TEXT;
    v_crias JSONB;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_sa_id UUID;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_terceiros BOOLEAN;
    v_custo_final NUMERIC;
    v_total_final NUMERIC := 0;
    v_ult_parto DATE;
    v_forcar BOOLEAN := COALESCE(lower(p_repro_payload->>'forcar') IN ('true', 't', '1'), false);
    v_eh_semen BOOLEAN;
BEGIN
    -- PCT-03c: o tenant efetivo e o do payload quando informado (sessao de suporte), senao o do usuario; a guarda confere o acesso.
    v_auth_tenant := COALESCE((p_insert_payload->>'tenant_id')::UUID, auth_helpers.get_auth_tenant());
    p_produtos := COALESCE(p_produtos, '[]'::jsonb);
    v_tem_produtos := jsonb_array_length(p_produtos) > 0;
    v_responsavel := COALESCE(NULLIF(p_repro_payload->>'tecnico', ''), 'Sistema Automático');

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar eventos reprodutivos.';
    END IF;
    -- Gravações em `sanidade` feitas aqui já foram autorizadas pela permissão de Reprodução (SAN-03).
    PERFORM set_config('tauze.origem_reproducao', '1', true);

    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(v_auth_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, brinco, sexo, status, deleted_at, fazenda_id INTO v_animal
      FROM animais WHERE id = p_animal_id AND tenant_id = v_auth_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: animal não pertence ao tenant da sessão.';
    END IF;
    -- PCT-32 (REP-14): sem fazenda no payload (modo "todas as fazendas"), o evento fica na fazenda do animal;
    -- evento sem fazenda some da lista assim que uma fazenda é escolhida.
    IF v_fazenda IS NULL THEN
        v_fazenda := v_animal.fazenda_id;
    END IF;
    -- Evento reprodutivo é da matriz: fêmea, e viva (animal vendido/morto/excluído não recebe
    -- lançamento novo; a edição de um evento antigo continua permitida).
    IF upper(COALESCE(v_animal.sexo::text, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        RAISE EXCEPTION 'O animal % não é fêmea: eventos reprodutivos só podem ser lançados para matrizes.', COALESCE(v_animal.brinco, p_animal_id::text);
    END IF;
    IF p_event_id IS NULL AND (v_animal.deleted_at IS NOT NULL
                               OR upper(COALESCE(v_animal.status, '')) NOT IN ('ATIVO', 'QUARENTENA')) THEN
        RAISE EXCEPTION 'O animal % não está mais no rebanho (status: %); não é possível lançar novo evento.',
            COALESCE(v_animal.brinco, p_animal_id::text), COALESCE(v_animal.status, 'excluído');
    END IF;

    IF v_data_evento IS NULL THEN
        RAISE EXCEPTION 'A data do evento é obrigatória.';
    END IF;
    IF v_data_evento > public.fn_hoje_tenant() AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed' THEN
        RAISE EXCEPTION 'A data do evento (%) está no futuro. Confira a data ou lance como agendado.', to_char(v_data_evento, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    IF p_event_id IS NULL AND EXISTS (SELECT 1 FROM animais n WHERE n.id = p_animal_id AND n.data_nascimento > v_data_evento) THEN
        RAISE EXCEPTION 'A data do evento (%) é anterior ao nascimento da matriz %. Confira o brinco e a data.',
            to_char(v_data_evento, 'DD/MM/YYYY'), COALESCE(v_animal.brinco, p_animal_id::text) USING ERRCODE = 'P0001';
    END IF;
    -- Desmama tem rotina própria (peso, peso ajustado, lote da cria): evento solto não desmamaria ninguém.
    IF v_tipo = 'Desmama' OR EXISTS (
        SELECT 1 FROM eventos_reprodutivos e
         WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant AND e.tipo_evento = 'Desmama') THEN
        RAISE EXCEPTION 'A desmama é lançada e corrigida em "Desmamar lote", no bezerro, com data e peso.';
    END IF;

    -- Cobertura nova e concluída em matriz inapta. Antes só o formulário avisava (e só para
    -- prenhez); o lançamento em lote e qualquer outra tela passavam direto.
    --   Monta: recusa se o último diagnóstico é Prenha.
    --   IATF : também recusa recém-parida e novilha abaixo da idade/peso mínimos.
    -- BOV-B-04: editar só observação/técnico/custo continua livre; mas mudar data, tipo, resultado, dias de gestação ou
    -- status (parto e toque) reaplica as travas de parto e de toque, como num lançamento novo.
    IF p_event_id IS NOT NULL THEN
        SELECT (e.data_evento IS DISTINCT FROM v_data_evento
                OR e.tipo_evento IS DISTINCT FROM v_tipo
                OR COALESCE(e.resultado, '') IS DISTINCT FROM COALESCE(p_resultado, '')
                OR e.dias_gestacao IS DISTINCT FROM v_dias
                OR COALESCE(e.status, 'completed') IS DISTINCT FROM COALESCE(p_repro_payload->>'status', 'completed'))
          INTO v_mudou
          FROM eventos_reprodutivos e WHERE e.id = p_event_id AND e.tenant_id = v_auth_tenant;
        v_valida_regras := COALESCE(v_mudou, false);
    END IF;
    -- Editar um evento antigo continua livre para IATF/Monta (inaptidão) e para edições que não mudam os campos acima.
    IF p_event_id IS NULL
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND v_tipo IN ('IATF', 'Monta') THEN
        v_inapta := public.fn_matrizes_inaptas_mensagem(
            v_auth_tenant, ARRAY[p_animal_id], v_data_evento,
            CASE WHEN v_tipo = 'IATF'
                 THEN ARRAY['PRENHA', 'POS_PARTO', 'IDADE', 'PESO']
                 ELSE ARRAY['PRENHA'] END);
        IF v_inapta IS NOT NULL THEN
            RAISE EXCEPTION 'Não é possível lançar % para esta matriz. % Corrija o histórico reprodutivo (toque "Vazia", parto ou aborto) antes de uma nova cobertura.',
                CASE WHEN v_tipo = 'IATF' THEN 'a inseminação' ELSE 'a monta' END, v_inapta;
        END IF;
    END IF;

    -- PCT-32 (REP-16): coerência do parto no servidor (parto novo e concluído; aborto não conta como parto).
    --   1. intervalo menor que 270 dias desde o último parto; 2. parto antes de 240 dias da cobertura informada.
    -- Quem tem permissão de aprovação pode forçar ("forcar": true) depois de conferir o brinco.
    IF v_tipo = 'Parto' AND v_valida_regras
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND COALESCE(p_repro_payload->>'resultado', '') <> 'Aborto' THEN
        IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar parto fora da regra exige permissão de aprovação em Reprodução.';
        END IF;
        IF NOT v_forcar THEN
            SELECT max(e.data_evento) INTO v_ult_parto FROM eventos_reprodutivos e
             WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
               AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed'
               AND COALESCE(e.resultado, '') <> 'Aborto'
               AND (v_event_id IS NULL OR e.id <> v_event_id)
               AND e.data_evento > v_data_evento - 270 AND e.data_evento < v_data_evento + 270
               AND e.data_evento <> v_data_evento;
            IF v_ult_parto IS NOT NULL THEN
                RAISE EXCEPTION 'Intervalo de % dias desde o último parto desta matriz (menos de 270): confira o brinco e a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    abs(v_data_evento - v_ult_parto) USING ERRCODE = 'P0001';
            END IF;
            IF v_cobertura IS NOT NULL AND v_data_evento - v_cobertura < 240 THEN
                RAISE EXCEPTION 'Parto com % dias desde a cobertura (menos de 240): classifique como Aborto ou corrija a data. Se estiver certo, peça a quem tem permissão de aprovação para lançar forçado.',
                    v_data_evento - v_cobertura USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    -- PCT-32 (REP-13): toque Prenha concluído antes do mínimo de dias desde a cobertura para o método (parâmetros da fazenda:
    -- diasMinDiagnosticoUltrassom 28 e diasMinDiagnosticoPalpacao 45). Aprovação pode forçar ("forcar": true).
    IF v_tipo = 'Palpação' AND p_resultado = 'Prenha' AND v_valida_regras
       AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
       AND (p_repro_payload->>'metodo_diagnostico') IS NOT NULL THEN
        DECLARE
            v_met_min int; v_desde int; v_met text := lower(p_repro_payload->>'metodo_diagnostico');
        BEGIN
            v_met_min := CASE WHEN v_met LIKE '%ultra%' THEN public.fn_pecuaria_parametro(v_auth_tenant, 'diasMinDiagnosticoUltrassom', 14, 60, 28, v_fazenda)::int
                              WHEN v_met LIKE '%palpa%' THEN public.fn_pecuaria_parametro(v_auth_tenant, 'diasMinDiagnosticoPalpacao', 30, 90, 45, v_fazenda)::int END;
            IF v_met_min IS NOT NULL THEN
                v_desde := CASE WHEN v_dias IS NOT NULL AND v_dias > 0 THEN v_dias
                                WHEN v_cobertura IS NOT NULL THEN v_data_evento - v_cobertura
                                ELSE (SELECT v_data_evento - max(e.data_evento) FROM eventos_reprodutivos e
                                       WHERE e.tenant_id = v_auth_tenant AND e.animal_id = p_animal_id AND e.deleted_at IS NULL
                                         AND e.tipo_evento IN ('IATF', 'Monta') AND COALESCE(e.status, 'completed') = 'completed'
                                         AND (v_event_id IS NULL OR e.id <> v_event_id)
                                         AND e.data_evento <= v_data_evento AND e.data_evento >= v_data_evento - 330) END;
                IF v_desde IS NOT NULL AND v_desde < v_met_min THEN
                    IF v_forcar AND auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_reproducao', 'approve') THEN
                        RAISE EXCEPTION 'Acesso Negado: lançar toque fora da regra exige permissão de aprovação em Reprodução.';
                    END IF;
                    IF NOT v_forcar THEN
                        RAISE EXCEPTION 'Toque prenha com % dias desde a cobertura: o mínimo para este método é % dias (configurado na fazenda). Aguarde, ou peça a quem tem permissão de aprovação para lançar forçado.',
                            v_desde, v_met_min USING ERRCODE = 'P0001';
                    END IF;
                END IF;
            END IF;
        END;
    END IF;

    IF v_dias IS NOT NULL AND (v_dias < 0 OR v_dias > 300) THEN
        RAISE EXCEPTION 'Dias de gestação inválidos (0 a 300).';
    END IF;
    IF NULLIF(p_repro_payload->>'peso_nascimento', '') IS NOT NULL
       AND ((p_repro_payload->>'peso_nascimento')::NUMERIC <= 0 OR (p_repro_payload->>'peso_nascimento')::NUMERIC > 90) THEN
        RAISE EXCEPTION 'Peso ao nascer inválido (0 a 90 kg).';
    END IF;

    IF v_cobertura IS NULL THEN
        IF v_tipo IN ('IATF', 'Monta') THEN
            v_cobertura := v_data_evento;
        ELSIF v_tipo = 'Palpação' AND p_resultado = 'Prenha' THEN
            IF v_dias IS NOT NULL AND v_dias > 0 THEN
                v_cobertura := v_data_evento - v_dias;
            ELSE
                SELECT data_evento INTO v_cobertura
                  FROM eventos_reprodutivos
                 WHERE animal_id = p_animal_id
                   AND tenant_id = v_auth_tenant
                   AND deleted_at IS NULL
                   AND tipo_evento IN ('IATF', 'Monta')
                   AND COALESCE(status, 'completed') = 'completed'
                   AND data_evento <= v_data_evento
                   AND data_evento >= v_data_evento - 330
                   AND (v_event_id IS NULL OR id <> v_event_id)
                 ORDER BY data_evento DESC
                 LIMIT 1;
                IF v_cobertura IS NULL AND p_event_id IS NULL AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed'
                   AND NULLIF(p_repro_payload->>'data_parto_previsto', '') IS NULL THEN
                    RAISE EXCEPTION 'GESTACAO_SEM_IDADE: a matriz % não tem cobertura registrada. Informe os dias de gestação vistos no toque para calcular o parto previsto.',
                        COALESCE(v_animal.brinco, p_animal_id::text) USING ERRCODE = 'P0001';
                END IF;
            END IF;
        END IF;
    END IF;

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Quantidade do fármaco deve ser maior que zero.';
            END IF;
            SELECT COALESCE(NULLIF(custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0),
                   is_storable, nome
              INTO v_custo_unit, v_is_storable, v_prod_nome
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Fármaco não encontrado no cadastro de produtos.';
            END IF;
            -- Baixa de estoque só acontece com depósito: sem ele o fármaco seria "aplicado" sem sair do estoque.
            IF v_is_storable = TRUE AND NULLIF(v_produto->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito de onde sai o fármaco "%" para dar baixa no estoque.', COALESCE(v_prod_nome, 'selecionado');
            END IF;
            v_total_custo_repro := v_total_custo_repro + v_qtd * COALESCE(v_custo_unit, 0);
        END LOOP;
    END IF;

    IF v_event_id IS NOT NULL AND v_substituir THEN
        PERFORM public.reproducao_estornar_produtos(v_event_id, v_auth_tenant);
    END IF;

    IF v_event_id IS NOT NULL THEN
        UPDATE eventos_reprodutivos
        SET
            tipo_evento = v_tipo,
            status = p_repro_payload->>'status',
            resultado = p_repro_payload->>'resultado',
            ecc = NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            touro = p_repro_payload->>'touro',
            touro_animal_id = NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            metodo_cobertura = COALESCE(NULLIF(p_repro_payload->>'metodo_cobertura', ''), metodo_cobertura),
            doadora_brinco = CASE WHEN p_repro_payload ? 'metodo_cobertura' THEN NULLIF(btrim(p_repro_payload->>'doadora_brinco'), '') ELSE doadora_brinco END,
            embriao_identificacao = CASE WHEN p_repro_payload ? 'metodo_cobertura' THEN NULLIF(btrim(p_repro_payload->>'embriao_identificacao'), '') ELSE embriao_identificacao END,
            protocolo_nome = CASE WHEN p_repro_payload ? 'protocolo_nome' THEN NULLIF(btrim(p_repro_payload->>'protocolo_nome'), '') ELSE protocolo_nome END,
            semen_produto_id = CASE WHEN p_repro_payload ? 'semen_produto_id' THEN NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID ELSE semen_produto_id END,
            observacoes = p_repro_payload->>'observacoes',
            data_evento = v_data_evento,
            data_cobertura = v_cobertura,
            data_parto_previsto = NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            custo = CASE WHEN v_tem_produtos OR v_substituir THEN v_total_custo_repro ELSE custo END,
            dias_gestacao = v_dias,
            tecnico = p_repro_payload->>'tecnico',
            partida_semen = p_repro_payload->>'partida_semen',
            metodo_diagnostico = p_repro_payload->>'metodo_diagnostico',
            numero_fetos = p_repro_payload->>'numero_fetos',
            peso_nascimento = NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            retencao_placenta = COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            dificuldade_parto = NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            teat_sealant = COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            periodo_secagem = NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            -- A lista de crias cadastradas (id_cria) é mantida por reproducao_registrar_crias.
            sexo_cria = COALESCE(p_repro_payload->>'sexo_cria', CASE WHEN v_tipo = 'Parto' THEN sexo_cria END),
            id_cria = COALESCE(p_repro_payload->>'id_cria', CASE WHEN v_tipo = 'Parto' THEN id_cria END)
        WHERE id = v_event_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Evento reprodutivo não encontrado ou já excluído.';
        END IF;
    ELSE
        INSERT INTO eventos_reprodutivos (
            animal_id, tipo_evento, status, resultado, ecc, touro, observacoes,
            data_evento, data_cobertura, data_parto_previsto, custo,
            dias_gestacao, tecnico, partida_semen, metodo_diagnostico, numero_fetos,
            peso_nascimento, retencao_placenta, dificuldade_parto, teat_sealant,
            periodo_secagem, sexo_cria, id_cria,
            touro_animal_id, semen_produto_id,
            metodo_cobertura, doadora_brinco, embriao_identificacao, protocolo_nome,
            tenant_id, fazenda_id
        )
        VALUES (
            p_animal_id,
            v_tipo,
            COALESCE(p_repro_payload->>'status', 'completed'),
            p_repro_payload->>'resultado',
            NULLIF(p_repro_payload->>'ecc', '')::NUMERIC,
            p_repro_payload->>'touro',
            p_repro_payload->>'observacoes',
            v_data_evento,
            v_cobertura,
            NULLIF(p_repro_payload->>'data_parto_previsto', '')::DATE,
            v_total_custo_repro,
            v_dias,
            p_repro_payload->>'tecnico',
            p_repro_payload->>'partida_semen',
            p_repro_payload->>'metodo_diagnostico',
            p_repro_payload->>'numero_fetos',
            NULLIF(p_repro_payload->>'peso_nascimento', '')::NUMERIC,
            COALESCE((p_repro_payload->>'retencao_placenta')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'dificuldade_parto', '')::INT,
            COALESCE((p_repro_payload->>'teat_sealant')::BOOLEAN, false),
            NULLIF(p_repro_payload->>'periodo_secagem', '')::INT,
            p_repro_payload->>'sexo_cria',
            p_repro_payload->>'id_cria',
            NULLIF(p_repro_payload->>'touro_animal_id', '')::UUID,
            NULLIF(p_repro_payload->>'semen_produto_id', '')::UUID,
            NULLIF(p_repro_payload->>'metodo_cobertura', ''),
            NULLIF(btrim(p_repro_payload->>'doadora_brinco'), ''),
            NULLIF(btrim(p_repro_payload->>'embriao_identificacao'), ''),
            NULLIF(btrim(p_repro_payload->>'protocolo_nome'), ''),
            v_auth_tenant,
            v_fazenda
        ) RETURNING id INTO v_event_id;
    END IF;

    -- REP-07: uma linha por cria (gemelar, natimorto em parto gemelar, sem brinco). O atalho antigo de
    -- cria única (criar_bezerro + id_cria) continua valendo para quem ainda envia assim (fila offline).
    IF v_tipo = 'Parto' AND COALESCE(p_repro_payload->>'status', 'completed') = 'completed' THEN
        v_crias := CASE
            WHEN jsonb_typeof(p_repro_payload->'crias') = 'array' THEN p_repro_payload->'crias'
            WHEN COALESCE((p_repro_payload->>'criar_bezerro')::BOOLEAN, false)
                 AND NULLIF(btrim(COALESCE(p_repro_payload->>'id_cria', '')), '') IS NOT NULL
                THEN jsonb_build_array(jsonb_build_object(
                        'brinco', p_repro_payload->>'id_cria', 'sexo', p_repro_payload->>'sexo_cria',
                        'peso_nascimento', p_repro_payload->>'peso_nascimento', 'vivo', true))
        END;
        PERFORM public.reproducao_registrar_crias(
            v_event_id, v_auth_tenant, v_crias,
            COALESCE((p_repro_payload->>'cadastrar_crias')::BOOLEAN, true),
            NULLIF(btrim(COALESCE(p_repro_payload->>'touro', '')), ''));
    END IF;

    PERFORM public.recalcular_fase_reprodutiva(p_animal_id, v_auth_tenant);

    IF v_tem_produtos THEN
        FOR v_produto IN SELECT * FROM jsonb_array_elements(p_produtos)
        LOOP
            SELECT id, is_storable, nome, custo_medio,
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0) AS carencia_abate,
                   COALESCE(carencia_leite_dias, 0) AS carencia_leite
              INTO v_produto_db
              FROM produtos
             WHERE id = (v_produto->>'produto_id')::UUID AND tenant_id = v_auth_tenant;

            v_qtd := (v_produto->>'quantidade')::NUMERIC;
            v_custo_unit := COALESCE(NULLIF(v_produto_db.custo_medio, 0), (v_produto->>'custo_medio')::NUMERIC, (v_produto->>'valor_unitario')::NUMERIC, 0);
            v_carencia := COALESCE(v_produto_db.carencia_abate, 0);
            v_deposito := NULLIF(v_produto->>'deposito_id', '')::UUID;
            v_sa_id := NULL;
            v_sanidade_id := NULL;
            -- REP-12: dose de sêmen sai do estoque e soma no custo do evento, mas NÃO é medicamento: sem linha de sanidade nem carência.
            SELECT EXISTS (
                SELECT 1 FROM produtos pr JOIN categorias_sistema cs ON cs.id IN (pr.categoria_id, pr.subcategoria_id)
                 WHERE pr.id = v_produto_db.id AND lower(translate(cs.nome, 'êéÊÉ', 'eeEE')) LIKE 'semen%'
            ) INTO v_eh_semen;

            IF v_deposito IS NOT NULL AND NOT EXISTS (
                SELECT 1 FROM depositos WHERE id = v_deposito AND tenant_id = v_auth_tenant
            ) THEN
                RAISE EXCEPTION 'Depósito inválido para a baixa de estoque.';
            END IF;

            -- D-10: o fármaco custa o custo médio do produto NA DATA do evento (lançamento retroativo),
            -- como no manejo sanitário. Sem histórico até a data, vale o custo atual (nunca zero).
            v_retro := FALSE;
            v_terceiros := v_deposito IS NOT NULL AND public.fn_deposito_de_terceiros(v_deposito);
            IF NOT v_terceiros AND v_data_evento < v_hoje THEN
                SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
                  FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_db.id, v_deposito, v_data_evento) i;
                IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                    v_custo_unit := v_cm_data;
                    v_retro := TRUE;
                END IF;
            END IF;

            IF NOT v_eh_semen THEN
                -- A carência do produto vale para a matriz tratada (abate e leite), como no manejo sanitário.
                INSERT INTO sanidade (
                    produto, produto_id, dose, data_manejo, animal_id, status, observacao, tenant_id, fazenda_id,
                    tipo, titulo, carencia_dias, carencia_abate_dias, carencia_leite_dias, deposito_id, veterinario
                ) VALUES (
                    COALESCE(v_produto_db.nome, 'Produto'),
                    v_produto_db.id,
                    v_qtd || ' un',
                    v_data_evento,
                    p_animal_id,
                    'REALIZADO',
                    'Fármaco aplicado em manejo reprodutivo [REF:' || v_event_id || ']',
                    v_auth_tenant,
                    v_fazenda,
                    'medicamento',
                    'Manejo reprodutivo — ' || COALESCE(v_tipo, 'evento'),
                    v_carencia, v_carencia, COALESCE(v_produto_db.carencia_leite, 0),
                    v_deposito,
                    NULLIF(p_repro_payload->>'tecnico', '')
                ) RETURNING id INTO v_sanidade_id;

                INSERT INTO sanidade_animais (
                    sanidade_id, animal_id, produto_id, quantidade_dose, valor_unitario_aplicado,
                    data_aplicacao, valor_total_aplicado, tenant_id, fazenda_id
                ) VALUES (
                    v_sanidade_id, p_animal_id, v_produto_db.id, v_qtd, v_custo_unit,
                    v_data_evento, v_qtd * v_custo_unit, v_auth_tenant, v_fazenda
                ) RETURNING id INTO v_sa_id;
            END IF;
            v_custo_final := v_custo_unit;

            IF v_produto_db.is_storable = TRUE AND v_deposito IS NOT NULL THEN
                IF v_retro THEN
                    PERFORM set_config('tauze.manter_custo', '1', true);
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda, v_produto_db.id, v_deposito, 'SAIDA',
                    v_qtd, v_custo_unit, v_data_evento,
                    'Manejo Reprodutivo [REF:' || v_event_id || ']: ' || COALESCE(v_produto_db.nome, 'Fármaco'),
                    v_responsavel
                );
                PERFORM set_config('tauze.manter_custo', '', true);
                -- O animal leva o MESMO custo que o razão gravou (o gatilho do estoque decide o custo da
                -- saída; em depósito de terceiros é zero).
                SELECT m.custo_unitario INTO v_custo_final
                  FROM movimentacoes_estoque m
                 WHERE m.tenant_id = v_auth_tenant AND m.tipo = 'SAIDA' AND m.produto_id = v_produto_db.id
                   AND m.origem_destino LIKE '%[REF:' || v_event_id || ']%'
                 ORDER BY m.created_at DESC LIMIT 1;
                v_custo_final := COALESCE(v_custo_final, v_custo_unit);
            ELSIF v_terceiros THEN
                v_custo_final := 0;
            END IF;

            -- O gatilho trg_auto_custo_sanidade_animais troca o valor do INSERT pela média atual dos
            -- saldos; este UPDATE só das colunas valor_* não o dispara e deixa o custo certo.
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_final, valor_total_aplicado = v_qtd * v_custo_final
             WHERE id = v_sa_id;
            v_total_final := v_total_final + v_qtd * v_custo_final;
        END LOOP;

        UPDATE eventos_reprodutivos SET custo = v_total_final WHERE id = v_event_id AND tenant_id = v_auth_tenant;
    END IF;

    RETURN v_event_id;
END;
$function$;
