-- Lote 14 (CONF-05 a CONF-08, PAS-02)
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.trg_confinamento_cabecas_entrada()', 'c55f34683f3b3b99f3317210dd18a600'),
    ('public.get_confinamento_ficha(uuid)', '27a0aa3313963c2e9ad5023f38854143'),
    ('public.rpc_soft_delete_confinamento(uuid,uuid)', '3cfc183cd6977b343cbc9e8698e0bc4c'),
    ('public.get_dashboard_custo_arroba_produzida(uuid,uuid,integer)', '97a206ad3565be4c3281370776c19bbf'),
    ('public.register_pasture_renovation_step(json,uuid,uuid)', 'b759aece330d4f36da258b4190568011'),
    ('public.desfazer_etapa_reforma_pasto(uuid,uuid)', '374ff739c4e533ff7a67027a633c058d')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- CONF-05: trocar o lote do curral refaz a contagem de cabeças; com trato já lançado a troca é recusada (o trato é do lote antigo).
CREATE OR REPLACE FUNCTION public.trg_confinamento_cabecas_entrada()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF NEW.lote_id IS NOT DISTINCT FROM OLD.lote_id OR NEW.status IS DISTINCT FROM 'active' THEN
            RETURN NEW;
        END IF;
        IF OLD.lote_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.tratos t WHERE t.tenant_id = OLD.tenant_id AND t.lote_id = OLD.lote_id AND t.data >= OLD.data_inicio) THEN
            RAISE EXCEPTION 'CURRAL_COM_TRATO: este curral já tem trato lançado para o lote atual. Encerre o ciclo e abra outro para o lote novo.' USING ERRCODE = 'P0001';
        END IF;
        NEW.cabecas_entrada := NULL;
    END IF;
    -- Cabeças que entraram = animais vivos do lote na data do check-in (base da mortalidade e do custo/cabeça).
    IF NEW.cabecas_entrada IS NULL AND NEW.lote_id IS NOT NULL THEN
        SELECT count(*) INTO NEW.cabecas_entrada
          FROM public.animais a
         WHERE a.tenant_id = NEW.tenant_id AND a.lote_id = NEW.lote_id AND a.deleted_at IS NULL
           AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA');
    END IF;
    RETURN NEW;
END
$function$;

DROP TRIGGER IF EXISTS trg_confinamento_cabecas_entrada ON public.confinamento;
CREATE TRIGGER trg_confinamento_cabecas_entrada BEFORE INSERT OR UPDATE OF lote_id ON public.confinamento
  FOR EACH ROW EXECUTE FUNCTION public.trg_confinamento_cabecas_entrada();

-- CONF-06: custo da alimentação e de cada trato só para quem lê o Financeiro; curral de fazenda fora do acesso não abre.
CREATE OR REPLACE FUNCTION public.get_confinamento_ficha(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  c record;
  v_ini date; v_fim date;
  v_ve_custo boolean := auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read');
  v_eventos jsonb; v_custo numeric; v_trat int; v_kg numeric;
BEGIN
  SELECT * INTO c FROM confinamento WHERE id = p_id AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Curral não encontrado.'; END IF;
  IF auth.uid() IS NOT NULL THEN
    IF NOT auth_helpers.pode_acessar_tenant(c.tenant_id) THEN
      RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
      RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o confinamento.' USING ERRCODE = '42501';
    END IF;
  END IF;
  PERFORM auth_helpers.exige_fazenda(c.fazenda_id);
  v_ini := c.data_inicio;
  v_fim := coalesce(c.data_fim, (now() AT TIME ZONE 'America/Sao_Paulo')::date);

  SELECT coalesce(sum(t.valor_total), 0), count(*), coalesce(sum(t.fornecido_kg), 0)
    INTO v_custo, v_trat, v_kg
    FROM tratos t
   WHERE t.tenant_id = c.tenant_id AND t.lote_id = c.lote_id AND t.data BETWEEN v_ini AND v_fim;

  SELECT coalesce(jsonb_agg(e ORDER BY e->>'data', e->>'ordem'), '[]'::jsonb) INTO v_eventos FROM (
    SELECT jsonb_build_object('data', t.data, 'ordem', '2', 'tipo', 'trato',
             'titulo', 'Trato' || coalesce(' ' || t.numero_trato || '/' || t.tratos_no_dia, ''),
             'detalhe', round(coalesce(t.fornecido_kg, 0), 1) || ' kg fornecidos',
             'valor', CASE WHEN v_ve_custo THEN round(coalesce(t.valor_total, 0), 2) END) AS e
      FROM tratos t WHERE t.tenant_id = c.tenant_id AND t.lote_id = c.lote_id AND t.data BETWEEN v_ini AND v_fim
    UNION ALL
    SELECT jsonb_build_object('data', p.data_pesagem, 'ordem', '3', 'tipo', 'pesagem', 'titulo', 'Pesagem',
             'detalhe', count(*) || ' animais, média ' || round(avg(p.peso), 1) || ' kg', 'valor', round(avg(p.peso), 1))
      FROM pesagens p JOIN animais a ON a.id = p.animal_id
     WHERE p.tenant_id = c.tenant_id AND p.deleted_at IS NULL AND a.lote_id = c.lote_id AND p.data_pesagem BETWEEN v_ini AND v_fim
     GROUP BY p.data_pesagem
    UNION ALL
    SELECT jsonb_build_object('data', a.baixa_data, 'ordem', '4', 'tipo', 'morte', 'titulo', 'Morte',
             'detalhe', coalesce(a.brinco, left(a.id::text, 8)) || coalesce(' — ' || a.baixa_causa, ''), 'valor', null)
      FROM animais a
     WHERE a.tenant_id = c.tenant_id AND a.lote_id = c.lote_id AND a.status = 'MORTO' AND a.baixa_data BETWEEN v_ini AND v_fim
    UNION ALL
    SELECT jsonb_build_object('data', (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date, 'ordem', '5', 'tipo', 'movimentacao',
             'titulo', CASE WHEN h.lote_destino_id = c.lote_id THEN 'Entrada no lote' ELSE 'Saída do lote' END,
             'detalhe', count(*) || ' animais — ' || coalesce(h.motivo, 'movimentação'), 'valor', null)
      FROM historico_movimentacao_animal h
     WHERE h.tenant_id = c.tenant_id AND (h.lote_origem_id = c.lote_id OR h.lote_destino_id = c.lote_id)
       AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN v_ini AND v_fim
     GROUP BY (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date, h.motivo, (h.lote_destino_id = c.lote_id)
  ) q;

  RETURN jsonb_build_object(
    'curral', c.nome_curral, 'status', c.status, 'data_inicio', c.data_inicio, 'data_fim', c.data_fim,
    'dias', greatest(0, v_fim - v_ini), 'dof_alvo', c.dof_alvo,
    'cabecas_entrada', c.cabecas_entrada, 'cabecas_saida', c.cabecas_saida, 'mortes', c.mortes,
    'peso_entrada', c.peso_entrada, 'peso_final', c.peso_final, 'gmd_realizado', c.gmd_realizado,
    -- custo da @ só para quem lê o Financeiro, e só depois do peso de saída
    'custo_arroba', CASE WHEN (auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read'))
                          AND c.custo_total_ciclo IS NOT NULL AND c.arrobas_produzidas > 0
                         THEN round(c.custo_total_ciclo / c.arrobas_produzidas, 2) END,
    'custo_alimentacao', CASE WHEN v_ve_custo THEN round(v_custo, 2) END, 'tratos', v_trat, 'kg_fornecidos', round(v_kg, 1),
    'eventos', v_eventos);
END
$function$;

-- CONF-07: curral com trato lançado no período não é excluído (a fase dos custos passaria a ser lida como recria).
CREATE OR REPLACE FUNCTION public.rpc_soft_delete_confinamento(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
DECLARE
  v_linhas integer;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'delete') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir confinamentos.' USING ERRCODE = '42501';
  END IF;
  IF EXISTS (SELECT 1 FROM public.confinamento c JOIN public.tratos t ON t.tenant_id = c.tenant_id AND t.lote_id = c.lote_id
                                                                    AND t.data >= c.data_inicio AND t.data <= coalesce(c.data_fim, t.data)
              WHERE c.id = p_id AND c.tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'CURRAL_COM_HISTORICO: este curral tem trato lançado e entra no custo dos animais. Encerre o ciclo em vez de excluir.' USING ERRCODE = 'P0001';
  END IF;
  UPDATE public.confinamento
     SET status = 'INATIVO', deleted_at = NOW()
   WHERE id = p_id AND tenant_id = p_tenant_id;
  GET DIAGNOSTICS v_linhas = ROW_COUNT;
  IF v_linhas = 0 THEN
    RAISE EXCEPTION 'Confinamento não encontrado ou sem permissão para excluir.' USING ERRCODE = '42501';
  END IF;
END;
$function$;

-- CONF-08: o ganho entre duas pesagens entra só na parte dos dias que cai dentro da janela, igual aos custos.
CREATE OR REPLACE FUNCTION public.get_dashboard_custo_arroba_produzida(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 90)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje  date := (timezone('America/Sao_Paulo', now()))::date;
    v_dias  int  := LEAST(GREATEST(COALESCE(p_dias, 90), 1), 730);
    v_rc    numeric;
    v_fixo  numeric;
    v_res   jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;
    v_rc   := public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, p_fazenda_id);
    v_fixo := public.fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0);

    WITH pares AS (
        -- mesmos pares de pesagem do get_dashboard_gmd
        SELECT p.animal_id,
               p.data_pesagem,
               a.fazenda_id,
               p.peso - LAG(p.peso) OVER w AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ), validos AS (
        SELECT animal_id, data_pesagem, fazenda_id,
               ganho * least(dias, data_pesagem - (v_hoje - v_dias)) / dias::numeric AS ganho,
               least(dias, data_pesagem - (v_hoje - v_dias)) AS dias
          FROM pares
         WHERE dias > 0 AND data_pesagem > v_hoje - v_dias AND data_pesagem <= v_hoje
           AND (ganho / dias::numeric) BETWEEN -5 AND 5
    ), tot AS (
        -- BOV-A-02: o ganho de cada animal vira @ pelo rendimento da fazenda dele
        SELECT sum(ganho) AS ganho_kg, sum(dias) AS animal_dias, count(DISTINCT animal_id) AS animais,
               sum(ganho * public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, v.fazenda_id)) / 100.0 / 15.0 AS arrobas
          FROM validos v
    ), custos AS (
        -- custos do período dos animais com pesagem na janela (a compra do animal não é custo de produção)
        SELECT COALESCE(sum(l.valor), 0) AS valor
          FROM public.vw_custo_animal_lancamentos l
         WHERE l.animal_id IN (SELECT animal_id FROM validos)
           AND l.componente <> 'AQUISICAO'
           AND l.data > v_hoje - v_dias AND l.data <= v_hoje
    )
    SELECT jsonb_build_object(
        'janela_dias', v_dias,
        'animais_com_pesagem', t.animais,
        'animal_dias', COALESCE(t.animal_dias, 0),
        'ganho_kg', round(COALESCE(t.ganho_kg, 0), 1),
        'arrobas_produzidas', round(COALESCE(t.arrobas, 0), 3),
        'custos_periodo', round(c.valor, 2),
        'custo_fixo_periodo', round(v_fixo * COALESCE(t.animal_dias, 0), 2),
        'custo_arroba_produzida',
            CASE WHEN COALESCE(t.ganho_kg, 0) > 0
                 THEN round((c.valor + v_fixo * COALESCE(t.animal_dias, 0)) / NULLIF(t.arrobas, 0), 2) END,
        'rendimento_pct', COALESCE(round(t.arrobas * 15.0 * 100.0 / NULLIF(t.ganho_kg, 0), 1), v_rc)
    ) INTO v_res
    FROM tot t, custos c;

    RETURN v_res;
END
$function$;

-- PAS-02: a baixa do insumo da reforma leva o pasto, e a etapa guarda qual foi a baixa (desfazer não procura mais por semelhança).
CREATE OR REPLACE FUNCTION public.register_pasture_renovation_step(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_mov_id      UUID;
    v_auth_tenant UUID;
    v_reforma     JSON := p_payload->'reforma';
    v_etapa       JSON := p_payload->'nova_etapa';
    v_reforma_id  UUID;
    v_item        JSON;
    v_pasto_id    UUID := NULLIF(v_reforma->>'pasto_id', '')::UUID;
    v_fazenda_id  UUID;
    v_data_etapa  DATE := COALESCE(NULLIF(v_etapa->>'data_registro', '')::DATE, public.fn_hoje());
    v_concluida   BOOLEAN := (v_reforma->>'status') = 'concluida';
    v_qtd         NUMERIC;
    v_custo_un    NUMERIC;
    v_insumos     NUMERIC := 0;
    v_itens       JSONB := '[]'::JSONB;
    v_horas       NUMERIC := NULLIF(v_etapa->>'horas_trabalhadas', '')::NUMERIC;
    v_maquina     UUID := NULLIF(v_etapa->>'maquina_id', '')::UUID;
    v_custo_hora  NUMERIC := NULLIF(v_etapa->>'custo_hora', '')::NUMERIC;
    v_servico     NUMERIC := COALESCE(NULLIF(v_etapa->>'servico_terceiros', '')::NUMERIC, 0);
    v_custo_etapa NUMERIC;
    v_area        NUMERIC;
    v_total       NUMERIC;
    v_cat         UUID;
    v_etapa_id    UUID;
    v_titulo      UUID;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão de escrita em Bovinocultura.';
    END IF;

    IF v_pasto_id IS NULL THEN
        RAISE EXCEPTION 'Pasto não informado para a reforma.';
    END IF;

    -- A fazenda é a do PASTO (o cliente pode mandar NULL no modo global ou outra fazenda).
    SELECT fazenda_id INTO v_fazenda_id
    FROM pastos
    WHERE id = v_pasto_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Acesso Negado: pasto não pertence ao tenant da sessão.';
    END IF;
    v_fazenda_id := COALESCE(v_fazenda_id, p_fazenda_id);

    -- Reaproveita a reforma enviada; sem id, reaproveita a em andamento do pasto
    v_reforma_id := NULLIF(v_reforma->>'id', '')::UUID;
    IF v_reforma_id IS NULL THEN
        SELECT id INTO v_reforma_id
        FROM reformas_pasto
        WHERE pasto_id = v_pasto_id AND tenant_id = v_auth_tenant AND status = 'em_andamento'
        ORDER BY created_at DESC
        LIMIT 1;
    END IF;

    IF v_reforma_id IS NOT NULL THEN
        UPDATE reformas_pasto SET
            status            = COALESCE(NULLIF(v_reforma->>'status', ''), status),
            objetivo          = COALESCE(NULLIF(v_reforma->>'objetivo', ''), objetivo),
            analise_v_percent = COALESCE(NULLIF(v_reforma->>'analise_v_percent', '')::NUMERIC, analise_v_percent),
            analise_p_mgdm3   = COALESCE(NULLIF(v_reforma->>'analise_p_mgdm3', '')::NUMERIC, analise_p_mgdm3),
            analise_ca_cmolc  = COALESCE(NULLIF(v_reforma->>'analise_ca_cmolc', '')::NUMERIC, analise_ca_cmolc),
            foto_antes_url    = COALESCE(NULLIF(v_reforma->>'foto_antes_url', ''), foto_antes_url),
            foto_depois_url   = COALESCE(NULLIF(v_reforma->>'foto_depois_url', ''), foto_depois_url),
            observacoes       = COALESCE(NULLIF(v_reforma->>'observacoes', ''), observacoes),
            updated_at        = now()
        WHERE id = v_reforma_id AND tenant_id = v_auth_tenant AND pasto_id = v_pasto_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Reforma não encontrada para este pasto.';
        END IF;
    ELSE
        INSERT INTO reformas_pasto (
            pasto_id, tenant_id, fazenda_id, data_inicio, status, objetivo,
            analise_v_percent, analise_p_mgdm3, analise_ca_cmolc,
            foto_antes_url, foto_depois_url, observacoes
        ) VALUES (
            v_pasto_id, v_auth_tenant, v_fazenda_id,
            COALESCE(NULLIF(v_reforma->>'data_inicio', '')::DATE, v_data_etapa),
            COALESCE(NULLIF(v_reforma->>'status', ''), 'em_andamento'),
            NULLIF(v_reforma->>'objetivo', ''),
            NULLIF(v_reforma->>'analise_v_percent', '')::NUMERIC,
            NULLIF(v_reforma->>'analise_p_mgdm3', '')::NUMERIC,
            NULLIF(v_reforma->>'analise_ca_cmolc', '')::NUMERIC,
            NULLIF(v_reforma->>'foto_antes_url', ''),
            NULLIF(v_reforma->>'foto_depois_url', ''),
            NULLIF(v_reforma->>'observacoes', '')
        ) RETURNING id INTO v_reforma_id;
    END IF;

    -- Baixa de estoque dos insumos (na data da etapa, na fazenda do pasto). O custo unitário é o custo
    -- médio do depósito, decidido pelo razão no INSERT (o valor do navegador é ignorado).
    IF json_typeof(v_etapa->'itens_consumidos') = 'array' THEN
        FOR v_item IN SELECT * FROM json_array_elements(v_etapa->'itens_consumidos')
        LOOP
            IF NULLIF(v_item->>'produto_id', '') IS NOT NULL THEN
                v_qtd := COALESCE(NULLIF(v_item->>'quantidade', '')::NUMERIC, 0);
                IF v_qtd <= 0 THEN
                    RAISE EXCEPTION 'Informe a quantidade usada de cada insumo da etapa (maior que zero).';
                END IF;
                IF NULLIF(v_item->>'deposito_id', '') IS NULL THEN
                    RAISE EXCEPTION 'Informe o depósito de onde sai cada insumo da etapa.';
                END IF;
                INSERT INTO movimentacoes_estoque (
                    tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                    quantidade, custo_unitario, data_movimentacao,
                    origem_destino, responsavel, pasto_id
                ) VALUES (
                    v_auth_tenant, v_fazenda_id, (v_item->>'produto_id')::UUID,
                    (v_item->>'deposito_id')::UUID, 'SAIDA',
                    v_qtd, 0, v_data_etapa, 'REFORMA_PASTO', 'Sistema Automático', v_pasto_id
                ) RETURNING custo_unitario, id INTO v_custo_un, v_mov_id;
                v_custo_un := COALESCE(v_custo_un, 0);
                v_insumos := v_insumos + round(v_qtd * v_custo_un, 2);
                v_itens := v_itens || jsonb_build_array(
                    (v_item::JSONB) || jsonb_build_object('valor_unitario', v_custo_un, 'movimentacao_id', v_mov_id));
            END IF;
        END LOOP;
    END IF;

    -- Custo da máquina: o custo/hora vem do servidor (vw_frota_custo_maquina); sem máquina cadastrada
    -- vale o custo/hora informado (mão de obra ou serviço próprio).
    IF v_maquina IS NOT NULL THEN
        SELECT c.custo_hora INTO v_custo_hora
          FROM vw_frota_custo_maquina c
         WHERE c.maquina_id = v_maquina AND c.tenant_id = v_auth_tenant AND c.custo_hora IS NOT NULL;
        v_custo_hora := COALESCE(v_custo_hora, NULLIF(v_etapa->>'custo_hora', '')::NUMERIC, 0);
    END IF;
    IF v_servico < 0 THEN
        RAISE EXCEPTION 'O serviço de terceiros não pode ser negativo.';
    END IF;
    v_custo_etapa := round(v_insumos + COALESCE(v_horas, 0) * COALESCE(v_custo_hora, 0) + v_servico, 2);

    INSERT INTO reforma_etapas (
        tenant_id, reforma_id, tipo_etapa, data_registro, maquina_id,
        horas_trabalhadas, custo_hora, itens_consumidos, custo_etapa, observacoes
    ) VALUES (
        v_auth_tenant, v_reforma_id, v_etapa->>'tipo_etapa', v_data_etapa,
        v_maquina, v_horas, v_custo_hora, v_itens, v_custo_etapa,
        NULLIF(v_etapa->>'observacoes', '')
    ) RETURNING id INTO v_etapa_id;

    -- Serviço de terceiros: conta a pagar (categoria "Reforma de pastagem")
    IF v_servico > 0 THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar serviço de terceiros gera conta a pagar e exige permissão de escrita no Financeiro.';
        END IF;
        IF NULLIF(v_etapa->>'fornecedor_id', '') IS NULL OR NULLIF(v_etapa->>'vencimento', '') IS NULL THEN
            RAISE EXCEPTION 'Para lançar serviço de terceiros informe o fornecedor e o vencimento.';
        END IF;
        v_cat := public.fn_categoria_financeira(v_auth_tenant, 'Reforma de pastagem', '#16a34a');
        v_titulo := public.fn_frota_titulo_grava(
            NULL, v_auth_tenant, v_fazenda_id, (v_etapa->>'fornecedor_id')::UUID,
            'Reforma de pastagem — ' || COALESCE(v_etapa->>'tipo_etapa', 'etapa'), v_servico,
            (v_etapa->>'vencimento')::DATE, COALESCE(NULLIF(v_etapa->>'metodo', ''), 'BOLETO'), v_cat,
            'Pastagem', NULL, v_data_etapa, NULL);
        UPDATE contas_pagar SET origem_modulo = 'reforma_pasto' WHERE id = v_titulo;
        UPDATE reforma_etapas SET conta_pagar_id = v_titulo WHERE id = v_etapa_id;
    END IF;

    -- Custo acumulado e encerramento da reforma
    UPDATE reformas_pasto SET
        custo_insumos = COALESCE((SELECT SUM(COALESCE((SELECT SUM((i->>'quantidade')::NUMERIC * (i->>'valor_unitario')::NUMERIC)
                                                         FROM jsonb_array_elements(e.itens_consumidos) i
                                                        WHERE NULLIF(i->>'quantidade', '') IS NOT NULL
                                                          AND NULLIF(i->>'valor_unitario', '') IS NOT NULL), 0))
                                    FROM reforma_etapas e WHERE e.reforma_id = v_reforma_id), custo_insumos),
        custo_total = COALESCE((SELECT SUM(custo_etapa) FROM reforma_etapas WHERE reforma_id = v_reforma_id), 0),
        data_fim    = CASE WHEN v_concluida THEN COALESCE(data_fim, v_data_etapa) ELSE data_fim END
    WHERE id = v_reforma_id AND tenant_id = v_auth_tenant
    RETURNING custo_total INTO v_total;

    -- Reforma concluída libera o pasto em DESCANSO (estabelecimento da forrageira);
    -- a volta ao pastejo é decisão manual depois do descanso.
    IF v_concluida THEN
        -- REB-41: o investimento da reforma vira custo de formação por hectare (R$/ha) e data de formação
        SELECT area INTO v_area FROM pastos WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
        UPDATE pastos SET status = 'resting',
               custo_formacao_ha = CASE WHEN COALESCE(v_area, 0) > 0 AND COALESCE(v_total, 0) > 0
                                        THEN round(v_total / v_area, 2) ELSE custo_formacao_ha END,
               data_formacao = COALESCE(data_formacao, v_data_etapa)
         WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
    ELSE
        UPDATE pastos SET status = 'em_reforma' WHERE id = v_pasto_id AND tenant_id = v_auth_tenant;
    END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.desfazer_etapa_reforma_pasto(p_etapa_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_etapa      RECORD;
    v_reforma    RECORD;
    v_item       JSONB;
    v_qtd        NUMERIC;
    v_prod       UUID;
    v_dep        UUID;
    v_mov        UUID;
    v_conta      RECORD;
    v_conta_canc BOOLEAN := false;
    v_r          JSONB;
    v_n          INT := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_pastos', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para desfazer etapas de reforma de pasto.' USING ERRCODE = '42501';
    END IF;

    SELECT e.* INTO v_etapa FROM reforma_etapas e WHERE e.id = p_etapa_id AND e.tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Etapa de reforma não encontrada.' USING ERRCODE = 'P0001';
    END IF;
    SELECT r.* INTO v_reforma FROM reformas_pasto r WHERE r.id = v_etapa.reforma_id AND r.tenant_id = p_tenant_id;
    PERFORM auth_helpers.exige_fazenda(v_reforma.fazenda_id);

    IF v_reforma.status IS DISTINCT FROM 'em_andamento' THEN
        RAISE EXCEPTION 'REFORMA_CONCLUIDA: só dá para desfazer etapa de uma reforma em andamento (a reforma concluída já virou custo de formação do pasto).'
            USING ERRCODE = 'P0001';
    END IF;

    IF v_etapa.conta_pagar_id IS NOT NULL THEN
        SELECT c.id, upper(COALESCE(c.status, '')) AS status, GREATEST(COALESCE(c.valor_baixado, 0), COALESCE(c.valor_pago, 0)) AS pago
          INTO v_conta FROM contas_pagar c WHERE c.id = v_etapa.conta_pagar_id AND c.tenant_id = p_tenant_id FOR UPDATE;
        IF FOUND AND (v_conta.status = 'PAGO' OR v_conta.pago > 0) THEN
            RAISE EXCEPTION 'SERVICO_PAGO: o serviço de terceiros desta etapa já foi pago (R$ %). Estorne o pagamento em Contas a Pagar e depois desfaça a etapa.',
                to_char(v_conta.pago, 'FM999G999G990D00') USING ERRCODE = 'P0001';
        END IF;
        IF FOUND AND v_conta.status <> 'CANCELADO' THEN
            UPDATE contas_pagar SET status = 'CANCELADO' WHERE id = v_conta.id;
            v_conta_canc := true;
        END IF;
    END IF;

    -- devolve ao estoque cada insumo baixado pela etapa (a guarda de documento do razão aceita porque vem pelo documento)
    PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
    FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(v_etapa.itens_consumidos, '[]'::jsonb)) LOOP
        v_prod := NULLIF(v_item->>'produto_id', '')::UUID;
        v_dep  := NULLIF(v_item->>'deposito_id', '')::UUID;
        v_qtd  := NULLIF(v_item->>'quantidade', '')::NUMERIC;
        IF v_prod IS NULL OR v_qtd IS NULL OR v_qtd <= 0 THEN
            CONTINUE;
        END IF;
        SELECT m.id INTO v_mov
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id AND m.tipo = 'SAIDA' AND m.origem_destino = 'REFORMA_PASTO'
           AND m.produto_id = v_prod AND m.deposito_id IS NOT DISTINCT FROM v_dep AND m.quantidade = v_qtd
           AND m.data_movimentacao::date = v_etapa.data_registro
           AND (NULLIF(v_item->>'movimentacao_id', '') IS NULL OR m.id = (v_item->>'movimentacao_id')::uuid)
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                            WHERE x.tenant_id = p_tenant_id AND x.observacao = 'estorno_de:' || m.id::text)
         ORDER BY m.created_at DESC
         LIMIT 1;
        IF v_mov IS NULL THEN
            RAISE EXCEPTION 'SAIDA_NAO_ENCONTRADA: não achei a baixa de estoque desta etapa (produto, quantidade e data) para devolver. Nada foi alterado.'
                USING ERRCODE = 'P0001';
        END IF;
        v_r := public.estornar_movimentacao(v_mov, p_tenant_id);
        IF NOT COALESCE((v_r->>'success')::boolean, false) THEN
            RAISE EXCEPTION '%', COALESCE(v_r->>'error', 'Não foi possível devolver o insumo ao estoque.') USING ERRCODE = 'P0001';
        END IF;
        v_n := v_n + 1;
    END LOOP;
    PERFORM set_config('tauze.estorno_pelo_documento', '', true);

    DELETE FROM reforma_etapas WHERE id = p_etapa_id AND tenant_id = p_tenant_id;

    UPDATE reformas_pasto SET
        custo_insumos = COALESCE((SELECT SUM(COALESCE((SELECT SUM((i->>'quantidade')::NUMERIC * (i->>'valor_unitario')::NUMERIC)
                                                         FROM jsonb_array_elements(e.itens_consumidos) i
                                                        WHERE NULLIF(i->>'quantidade', '') IS NOT NULL
                                                          AND NULLIF(i->>'valor_unitario', '') IS NOT NULL), 0))
                                    FROM reforma_etapas e WHERE e.reforma_id = v_reforma.id), 0),
        custo_total = COALESCE((SELECT SUM(custo_etapa) FROM reforma_etapas WHERE reforma_id = v_reforma.id), 0)
     WHERE id = v_reforma.id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'insumos_devolvidos', v_n, 'conta_cancelada', v_conta_canc);
END;
$function$;
