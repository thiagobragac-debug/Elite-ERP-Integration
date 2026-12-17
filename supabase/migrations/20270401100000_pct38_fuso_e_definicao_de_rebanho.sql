-- PCT-38 / INT-18 + INT-21: fuso de Brasilia e uma unica definicao de "rebanho".
--
-- INT-18: o banco roda em UTC; entre 21h e meia-noite CURRENT_DATE ja e o dia seguinte (romaneio concluido as 22h de 30/11
--   grava chegada e vencimento em 01/12). Cria public.fn_hoje() = data de Brasilia e troca CURRENT_DATE por ela nas funcoes
--   de uso do produtor. Ficam de fora (prazo em dias / rotina da plataforma): lgpd_*, fn_saas_*, fn_tenant_dias_em_atraso,
--   process_billing_status, seed_demo_tenant, get_saas_global_metrics, fn_market_alerts_*.
-- INT-21: public.fn_no_rebanho(status) = ATIVO, QUARENTENA, EM_EMBARQUE, EM_TRANSITO (animal embarcado ainda e da fazenda ate a
--   conclusao do romaneio); public.fn_no_pasto(status) = ATIVO, QUARENTENA. get_dashboard_resumo.cabecas e
--   get_dashboard_custeio passam a contar o rebanho com fn_no_rebanho.
-- Cada funcao e recriada por inteiro (CREATE OR REPLACE) a partir da definicao VIVA; a migration aborta se o corpo vivo mudou (md5).
BEGIN;

CREATE OR REPLACE FUNCTION public.fn_hoje() RETURNS date LANGUAGE sql STABLE
AS $$ SELECT (now() AT TIME ZONE 'America/Sao_Paulo')::date $$;
CREATE OR REPLACE FUNCTION public.fn_no_rebanho(p_status text) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$ SELECT upper(coalesce(p_status, '')) IN ('ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO') $$;
CREATE OR REPLACE FUNCTION public.fn_no_pasto(p_status text) RETURNS boolean LANGUAGE sql IMMUTABLE PARALLEL SAFE
AS $$ SELECT upper(coalesce(p_status, '')) IN ('ATIVO','QUARENTENA') $$;
REVOKE ALL ON FUNCTION public.fn_hoje(), public.fn_no_rebanho(text), public.fn_no_pasto(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_hoje(), public.fn_no_rebanho(text), public.fn_no_pasto(text) TO authenticated, service_role;

-- get_reproductive_stats(uuid,uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.get_reproductive_stats(uuid,uuid)'::regprocedure)) <> '2e09689dbbf4c6ca3a67374ca54a499a' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de get_reproductive_stats(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.get_reproductive_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores de reprodução.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT jsonb_build_object(
      'eventos_total', COUNT(*),
      'ias_mes', COUNT(*) FILTER (WHERE tipo_evento='IATF' AND data_evento >= date_trunc('month',public.fn_hoje())),
      'taxa_sucesso', ROUND(100.0*COUNT(*) FILTER (WHERE resultado='Positivo') / NULLIF(COUNT(*) FILTER (WHERE resultado IS NOT NULL),0),1)
    ) INTO v_result
    FROM public.eventos_reprodutivos
    WHERE tenant_id = v_auth_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    RETURN v_result;
END;
$function$;

-- criar_pedido_venda(jsonb,jsonb): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.criar_pedido_venda(jsonb,jsonb)'::regprocedure)) <> '36c916754727400cbaf3a0cfa8f66ce0' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de criar_pedido_venda(jsonb,jsonb) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.criar_pedido_venda(p_pedido jsonb, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (p_pedido->>'tenant_id')::uuid;
    v_num    text := nullif(trim(p_pedido->>'numero_pedido'), '');
    v_id     uuid;
    v_cred   jsonb;
    v_forma  text := lower(coalesce(p_pedido->>'forma_pagamento', ''));
BEGIN
    PERFORM public.validar_cliente_para_venda((p_pedido->>'cliente_id')::uuid);
    IF jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Adicione pelo menos um item ao pedido.';
    END IF;

    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'pedido_venda');
    ELSIF EXISTS (SELECT 1 FROM public.pedidos_venda WHERE tenant_id = v_tenant AND numero_pedido = v_num) THEN
        RAISE EXCEPTION 'Já existe um pedido com o número %.', v_num;
    END IF;

    -- Venda a prazo respeita o limite de crédito do cliente.
    IF v_forma <> '' AND v_forma NOT LIKE '%vista%' AND v_forma NOT LIKE '%pix%' THEN
        v_cred := public.verificar_credito_cliente((p_pedido->>'cliente_id')::uuid, (p_pedido->>'valor_total')::numeric);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, este pedido R$ %. Ajuste o limite do cliente ou venda à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.pedidos_venda (
        numero_pedido, cliente_id, produto_id, quantidade, unidade, valor_total, data_pedido, status,
        transportadora, placa_veiculo, numero_gta, forma_pagamento, comissao_percentual,
        data_entrega_prevista, observacoes, tenant_id, fazenda_id, contrato_id)
    SELECT v_num, r.cliente_id, r.produto_id, r.quantidade, r.unidade, r.valor_total,
           COALESCE(r.data_pedido, public.fn_hoje()), COALESCE(r.status, 'pending'),
           r.transportadora, r.placa_veiculo, r.numero_gta, r.forma_pagamento, r.comissao_percentual,
           r.data_entrega_prevista, r.observacoes, r.tenant_id, r.fazenda_id, r.contrato_id
      FROM jsonb_populate_record(null::public.pedidos_venda, p_pedido) r
    RETURNING id INTO v_id;

    INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, produto_id, descricao, quantidade, unidade,
                                            preco_unitario, desconto, total)
    SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, i->>'descricao', (i->>'quantidade')::numeric, i->>'unidade',
           COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
           COALESCE((i->>'total')::numeric, 0)
      FROM jsonb_array_elements(p_itens) i;

    RETURN jsonb_build_object('id', v_id, 'numero_pedido', v_num);
END
$function$;

-- get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid): 2 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid)'::regprocedure)) <> '76d3626bb252d0a5c0bbf5a17ec9f81d' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_rend NUMERIC;
    v_fixo NUMERIC;
    v_pfixo NUMERIC;
    v_sem BOOLEAN;
    v_result JSONB;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    -- Custo e margem são dado financeiro: sem a permissão, nada é calculado nem devolvido.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    v_rend := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_pfixo := public.fn_pecuaria_parametro(v_auth_tenant, 'custoFixoCabDia', 0, 1000, 0);
    v_fixo := GREATEST(COALESCE(p_custo_fixo_dia, 0), v_pfixo, 0);
    v_sem := public.fn_pecuaria_parametro(v_auth_tenant, 'custoArrobaSemPerdas', 0, 1, 0) >= 1;

    WITH custo AS (
        -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id
          FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               (l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365)) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - a.created_at::date), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          LEFT JOIN public.lotes l ON l.id = a.lote_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, (peso * v_rend / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
          FROM public.fn_resultado_lotes_calc(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   p_fazenda_id) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM base), 0),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM base), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM base), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM base),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(ap.custo_total) FROM public.frota_apontamentos ap
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM base),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round((CASE WHEN v_sem THEN ps ELSE pc END + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round((pc + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round((ps + ex) / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round((pc + ex) / cd, 2) END FROM rl),
        'animais_engorda',   (SELECT COUNT(*) FROM base WHERE engorda),
        'custo_fixo_cab_dia', v_fixo,
        'custos_extra_lotes', (SELECT round(ex, 2) FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    v_rend,
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- protocolo_template_revisar(uuid,uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.protocolo_template_revisar(uuid,uuid)'::regprocedure)) <> '6a96f82dda56937d4b554cfe46f11f8c' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de protocolo_template_revisar(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.protocolo_template_revisar(p_template_id uuid, p_responsavel_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar revisão técnica de modelos.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.protocolo_templates WHERE id = p_template_id AND revisao_tecnica) THEN
        RAISE EXCEPTION 'Este modelo não está em revisão técnica.' USING ERRCODE = '22023';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.responsaveis_tecnicos WHERE id = p_responsavel_id AND tenant_id = v_tenant AND ativo AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Cadastre um responsável técnico ativo antes de registrar a revisão.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.protocolo_template_revisoes (tenant_id, template_id, responsavel_id)
    VALUES (v_tenant, p_template_id, p_responsavel_id)
    ON CONFLICT (tenant_id, template_id) DO UPDATE SET responsavel_id = EXCLUDED.responsavel_id, revisado_em = public.fn_hoje();
END;
$function$;

-- trg_historico_mov_data_valida(): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.trg_historico_mov_data_valida()'::regprocedure)) <> '688c4f79ce7faa36d0d37182be4b38ac' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de trg_historico_mov_data_valida() mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.trg_historico_mov_data_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_data    date := (NEW.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date;
  v_entrada date;
  v_ultima  date;
  v_brinco  text;
BEGIN
  IF NEW.data_movimentacao IS NULL OR NEW.animal_id IS NULL THEN
    RETURN NEW;
  END IF;

  SELECT a.brinco, COALESCE(a.data_entrada, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_brinco, v_entrada
    FROM public.animais a WHERE a.id = NEW.animal_id;

  -- tolerância de fuso: rotinas do servidor que usam public.fn_hoje() (UTC) gravam o dia seguinte depois das 21h em Brasília
  IF v_data > GREATEST(v_hoje, (now() AT TIME ZONE 'UTC')::date) THEN
    RAISE EXCEPTION 'Data da movimentação (%) está no futuro. Informe hoje ou uma data passada.',
      to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  IF v_entrada IS NOT NULL AND v_data < v_entrada THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à entrada dele na fazenda (%).',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;

  SELECT max((h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date)
    INTO v_ultima
    FROM public.historico_movimentacao_animal h
   WHERE h.animal_id = NEW.animal_id AND h.id IS DISTINCT FROM NEW.id;
  -- a ordem vale para entrada/troca de lote; a saída (baixa, romaneio) tem a data do fato e já é conferida por quem baixa
  IF NEW.lote_destino_id IS NOT NULL AND v_ultima IS NOT NULL AND v_data < v_ultima THEN
    RAISE EXCEPTION 'Animal %: a data da movimentação (%) é anterior à última movimentação dele (%). Use uma data igual ou posterior.',
      v_brinco, to_char(v_data, 'DD/MM/YYYY'), to_char(v_ultima, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;

-- register_pasture_renovation_step(json,uuid,uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.register_pasture_renovation_step(json,uuid,uuid)'::regprocedure)) <> 'fe689888efec003d8952bfa54e5e1629' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de register_pasture_renovation_step(json,uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.register_pasture_renovation_step(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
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
                    origem_destino, responsavel
                ) VALUES (
                    v_auth_tenant, v_fazenda_id, (v_item->>'produto_id')::UUID,
                    (v_item->>'deposito_id')::UUID, 'SAIDA',
                    v_qtd, 0, v_data_etapa, 'REFORMA_PASTO', 'Sistema Automático'
                ) RETURNING custo_unitario INTO v_custo_un;
                v_custo_un := COALESCE(v_custo_un, 0);
                v_insumos := v_insumos + round(v_qtd * v_custo_un, 2);
                v_itens := v_itens || jsonb_build_array(
                    (v_item::JSONB) || jsonb_build_object('valor_unitario', v_custo_un));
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
    );

    -- Serviço de terceiros: conta a pagar (categoria "Reforma de pastagem")
    IF v_servico > 0 THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: lançar serviço de terceiros gera conta a pagar e exige permissão de escrita no Financeiro.';
        END IF;
        IF NULLIF(v_etapa->>'fornecedor_id', '') IS NULL OR NULLIF(v_etapa->>'vencimento', '') IS NULL THEN
            RAISE EXCEPTION 'Para lançar serviço de terceiros informe o fornecedor e o vencimento.';
        END IF;
        v_cat := public.fn_categoria_financeira(v_auth_tenant, 'Reforma de pastagem', '#16a34a');
        PERFORM public.fn_frota_titulo_grava(
            NULL, v_auth_tenant, v_fazenda_id, (v_etapa->>'fornecedor_id')::UUID,
            'Reforma de pastagem — ' || COALESCE(v_etapa->>'tipo_etapa', 'etapa'), v_servico,
            (v_etapa->>'vencimento')::DATE, COALESCE(NULLIF(v_etapa->>'metodo', ''), 'BOLETO'), v_cat,
            'Pastagem', NULL, v_data_etapa, NULL);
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

-- get_dashboard_resumo(uuid,uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.get_dashboard_resumo(uuid,uuid)'::regprocedure)) <> '3721780f18d302a625f7ab69f763eabe' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de get_dashboard_resumo(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.get_dashboard_resumo(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_result JSONB;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver os indicadores do rebanho.' USING ERRCODE = '42501'; END IF;
 /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    WITH rebanho AS (
        SELECT a.id, a.lote_id, UPPER(a.status) AS status
        FROM public.animais a
        WHERE a.tenant_id = v_auth_tenant
          AND a.deleted_at IS NULL
          AND public.fn_no_rebanho(a.status)
          AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ),
    manejos_em_carencia AS (
        SELECT s.id, s.animal_id, s.lote_id
        FROM public.sanidade s
        WHERE s.tenant_id = v_auth_tenant
          AND s.deleted_at IS NULL
          AND s.status = 'REALIZADO'
          AND GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) > 0
          AND s.data_manejo
              + (GREATEST(COALESCE(s.carencia_dias, 0), COALESCE(s.carencia_abate_dias, 0)) * interval '1 day')
              >= public.fn_hoje()
    ),
    animais_em_carencia AS (
        -- animal direto no manejo
        SELECT m.animal_id AS animal_id FROM manejos_em_carencia m WHERE m.animal_id IS NOT NULL
        UNION
        -- animais tratados (sanidade_animais)
        SELECT sa.animal_id
        FROM manejos_em_carencia m
        JOIN public.sanidade_animais sa ON sa.sanidade_id = m.id
        UNION
        -- manejo de lote sem lista de animais: vale para o lote todo
        SELECT r.id
        FROM manejos_em_carencia m
        JOIN rebanho r ON r.lote_id = m.lote_id
        WHERE m.animal_id IS NULL
          AND m.lote_id IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM public.sanidade_animais sa2 WHERE sa2.sanidade_id = m.id)
    )
    SELECT jsonb_build_object(
        'cabecas',    (SELECT COUNT(*) FROM rebanho),
        'ativos',     (SELECT COUNT(*) FROM rebanho WHERE status = 'ATIVO'),
        'quarentena', (SELECT COUNT(*) FROM rebanho WHERE status = 'QUARENTENA'),
        'carencia_animais', (SELECT COUNT(*) FROM rebanho r WHERE r.id IN (SELECT animal_id FROM animais_em_carencia))
    ) INTO v_result;

    RETURN v_result;
END;
$function$;

-- reproducao_estornar_produtos(uuid,uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.reproducao_estornar_produtos(uuid,uuid)'::regprocedure)) <> 'c010eb5e1c87ff60eb543782d9c4d674' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de reproducao_estornar_produtos(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.reproducao_estornar_produtos(p_event_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at
    )
    SELECT m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
           m.quantidade, m.custo_unitario, public.fn_hoje(),
           '[ESTORNO] [REFMOV:' || m.id || '] ' || m.origem_destino, m.responsavel, NOW()
      FROM movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo = 'SAIDA'
       AND m.origem_destino LIKE '%[REF:' || p_event_id || ']%'
       AND m.origem_destino NOT LIKE '[ESTORNO%'
       AND NOT EXISTS (
           SELECT 1 FROM movimentacoes_estoque e
            WHERE e.tenant_id = p_tenant_id
              AND e.tipo = 'ENTRADA'
              AND e.origem_destino LIKE '[ESTORNO] [REFMOV:' || m.id || ']%'
       );

    DELETE FROM sanidade_animais
     WHERE tenant_id = p_tenant_id
       AND sanidade_id IN (
           SELECT id FROM sanidade
            WHERE tenant_id = p_tenant_id
              AND deleted_at IS NULL
              AND observacao LIKE '%[REF:' || p_event_id || ']%'
       );

    UPDATE sanidade
       SET deleted_at = NOW(), status = 'CANCELADO'
     WHERE tenant_id = p_tenant_id
       AND deleted_at IS NULL
       AND observacao LIKE '%[REF:' || p_event_id || ']%';
END;
$function$;

-- conclude_romaneio(uuid,text,uuid,jsonb): 2 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.conclude_romaneio(uuid,text,uuid,jsonb)'::regprocedure)) <> 'b2ab8ecc5e45dda2def2a423aac3cd26' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de conclude_romaneio(uuid,text,uuid,jsonb) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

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
    v_brincos     text;   -- PCT-13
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
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para concluir romaneios.';
    END IF;

    v_auth_tenant := p_tenant_id;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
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
    v_chegada := coalesce(nullif(p_chegada->>'data_chegada', '')::date, public.fn_hoje());
    IF v_chegada > public.fn_hoje() THEN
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
        v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant,
            ARRAY(SELECT a.id FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                   AND a.status = 'EM_TRANSITO' AND a.id <> ALL (v_mortos)), v_rom.fazenda_destino_id);
        IF v_brincos IS NOT NULL THEN
            RAISE EXCEPTION 'Já existe animal com o mesmo brinco na fazenda de destino: %. Edite o brinco em Animais antes de confirmar a chegada.', left(v_brincos, 300);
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
            baixa_tipo = CASE v_destino WHEN 'VENDA' THEN 'VENDA' WHEN 'ABATE' THEN 'ABATE' ELSE 'TRANSFERENCIA' END,
            baixa_motivo = CASE v_destino WHEN 'VENDA' THEN 'Venda' WHEN 'ABATE' THEN 'Abate' ELSE 'Transferência' END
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

            -- PCT-15: lote, emissão, documento e parcela do título (rateado se o romaneio sai de mais de um lote).
            PERFORM public.fn_romaneio_vincula_lote(p_id);
        END IF;
    END IF;
END;
$function$;

-- notificacoes_pendentes(): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.notificacoes_pendentes()'::regprocedure)) <> '02cec8827b9edbeb927f0ae0cfbf4ebd' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de notificacoes_pendentes() mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.notificacoes_pendentes()
 RETURNS TABLE(tenant_id uuid, tipo text, ref_id text, email text, nome text, dados jsonb)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    WITH base AS (
        SELECT t.id, t.nome, t.email, t.plano, t.status, t.trial_ends_at, t.created_at, t.updated_at
          FROM tenants t
         WHERE COALESCE(t.is_demo, false) = false AND COALESCE(t.is_template, false) = false AND t.email IS NOT NULL
    ), eventos AS (
        SELECT b.id, 'boas_vindas'::text AS tipo, b.id::text AS ref, '{}'::jsonb AS dados
          FROM base b WHERE b.created_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'trial_3_dias', to_char(b.trial_ends_at, 'YYYY-MM-DD'), jsonb_build_object('fim', b.trial_ends_at)
          FROM base b WHERE b.plano ILIKE '%trial%' AND b.trial_ends_at::date = public.fn_hoje() + 3
        UNION ALL
        SELECT b.id, 'trial_fim', to_char(b.trial_ends_at, 'YYYY-MM-DD'), jsonb_build_object('fim', b.trial_ends_at)
          FROM base b WHERE b.plano ILIKE '%trial%' AND b.trial_ends_at <= now() AND b.trial_ends_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'fatura_emitida', i.id::text, jsonb_build_object('valor', i.amount, 'vencimento', i.due_date, 'plano', i.plan_name)
          FROM base b JOIN saas_invoices i ON i.tenant_id = b.id
         WHERE i.status = 'pendente' AND i.created_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'fatura_atrasada', i.id::text, jsonb_build_object('valor', i.amount, 'vencimento', i.due_date)
          FROM base b JOIN saas_invoices i ON i.tenant_id = b.id WHERE i.status = 'atrasado'
        UNION ALL
        SELECT b.id, 'pagamento_confirmado', i.id::text, jsonb_build_object('valor', i.amount, 'pago_em', i.paid_at)
          FROM base b JOIN saas_invoices i ON i.tenant_id = b.id
         WHERE i.status = 'pago' AND i.paid_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'acesso_somente_leitura', to_char(b.updated_at, 'YYYY-MM-DD'), '{}'::jsonb
          FROM base b WHERE b.status = 'somente_leitura' AND b.updated_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'acesso_suspenso', to_char(b.updated_at, 'YYYY-MM-DD'), '{}'::jsonb
          FROM base b WHERE b.status = 'suspenso' AND b.updated_at > now() - interval '3 days'
        UNION ALL
        SELECT b.id, 'aprovacao_pendente', q.id::text, jsonb_build_object('descricao', q.description, 'valor', q.amount)
          FROM base b JOIN approval_queue q ON q.tenant_id = b.id
         WHERE q.status = 'pending' AND q.created_at > now() - interval '1 day'
    )
    SELECT b.id, e.tipo, e.ref, b.email, b.nome, e.dados
      FROM eventos e JOIN base b ON b.id = e.id
     WHERE NOT EXISTS (SELECT 1 FROM notificacoes_enviadas n WHERE n.tenant_id = e.id AND n.tipo = e.tipo AND n.ref_id = e.ref);
$function$;

-- mercado_base_sugerida(uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.mercado_base_sugerida(uuid)'::regprocedure)) <> '79102f866ae91b9237abab997ed804e1' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de mercado_base_sugerida(uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.mercado_base_sugerida(p_fazenda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid; v_rend numeric; v_out jsonb;
BEGIN
    SELECT f.tenant_id INTO v_tenant FROM fazendas f WHERE f.id = p_fazenda_id;
    IF v_tenant IS NULL OR NOT auth_helpers.pode_acessar_tenant(v_tenant) THEN
        RAISE EXCEPTION 'Fazenda não encontrada.' USING ERRCODE = '42501';
    END IF;
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT fn_mercado_coleta_ativa() OR NOT (fn_pode_modulo('vendas', 'read') OR fn_pode_modulo('financeiro', 'read')) THEN
        RETURN jsonb_build_object('base', NULL, 'vendas', 0);
    END IF;
    v_rend := fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, 52);

    SELECT jsonb_build_object('base', round(avg(v.preco - q.value), 2), 'vendas', count(*),
                              'de', min(v.data), 'ate', max(v.data))
      INTO v_out
      FROM (SELECT r.data,
                   -- @ viva (30 kg) convertida para @ de carcaça (15 kg), a unidade do indicador
                   CASE r.acerto_base WHEN 'CARCACA' THEN r.preco_acerto
                                      ELSE r.preco_acerto * 0.5 / (v_rend / 100) END AS preco
              FROM romaneios r
             WHERE r.tenant_id = v_tenant AND r.fazenda_id = p_fazenda_id
               AND r.status = 'Concluído' AND COALESCE(r.tipo_destino, 'ABATE') IN ('ABATE', 'VENDA')
               AND r.acerto_base IN ('CARCACA', 'PESO_VIVO') AND r.preco_acerto > 0
               AND r.data >= public.fn_hoje() - 365
               AND NOT EXISTS (SELECT 1 FROM romaneios_animais ra JOIN animais a ON a.id = ra.animal_id
                                WHERE ra.romaneio_id = r.id AND upper(COALESCE(a.sexo, '')) LIKE 'F%')) v
     CROSS JOIN LATERAL (SELECT m.value FROM market_quotes m
                          WHERE m.indicator = 'boi_gordo_cepea' AND m.date BETWEEN v.data - 6 AND v.data
                          ORDER BY m.date DESC LIMIT 1) q;
    RETURN v_out;
END $function$;

-- mercado_ponto_equilibrio(uuid,uuid,uuid,numeric,numeric): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.mercado_ponto_equilibrio(uuid,uuid,uuid,numeric,numeric)'::regprocedure)) <> 'c6ec8e073520e99cc58812cc29136666' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de mercado_ponto_equilibrio(uuid,uuid,uuid,numeric,numeric) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.mercado_ponto_equilibrio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_lote_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_custo_fixo_dia numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rend   numeric := CASE WHEN p_rendimento_pct BETWEEN 40 AND 65 THEN p_rendimento_pct ELSE 52 END;
    v_preco  jsonb; v_cust jsonb; v_res jsonb; v_pesos jsonb;
    v_oper   numeric := 0;
    v_desp   numeric; v_frete numeric; v_fazenda_lote uuid;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_gmd    numeric;
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT fn_pode_modulo('financeiro', 'read') THEN
        RETURN jsonb_build_object('sem_permissao', true);
    END IF;

    IF p_lote_id IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda_lote FROM lotes l
         WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        p_fazenda_id := COALESCE(v_fazenda_lote, p_fazenda_id);      -- a praça é a da fazenda do lote
    END IF;
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    v_preco := fn_preco_boi_praca(p_tenant_id, p_fazenda_id);
    v_cust  := get_dashboard_custeio(p_tenant_id, p_fazenda_id, v_rend, (v_preco->>'valor')::numeric,
                                     GREATEST(COALESCE(p_custo_fixo_dia, 0), 0), p_lote_id);

    IF p_lote_id IS NOT NULL THEN
        v_res := resultado_lote(p_lote_id);
        -- diária do confinamento é custo do lote (fora dos animais): entra a parte de quem ainda está nele
        v_oper := COALESCE((v_res->>'custo_operacional_confinamento')::numeric, 0)
                  * COALESCE((v_res->>'cabecas_atuais')::numeric, 0)
                  / NULLIF(COALESCE((v_res->>'cabecas_atuais')::numeric, 0) + COALESCE((v_res->>'vendidas')::numeric, 0), 0);
    END IF;

    SELECT jsonb_build_object(
               'peso_medio', round(avg(p.peso), 1),
               'data_peso_mais_antiga', min(p.ultima),
               'data_peso_mais_recente', max(p.ultima),
               'animais_sem_pesagem', count(*) FILTER (WHERE p.ultima IS NULL))
      INTO v_pesos
      FROM (SELECT COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0)) AS peso,
                   (SELECT max(w.data_pesagem) FROM pesagens w WHERE w.animal_id = a.id AND w.deleted_at IS NULL) AS ultima
              FROM animais a
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)) p;

    -- ganho de peso dos últimos 30 dias: mesma conta de calculate_herd_gmd, com recorte por lote
    SELECT round(sum(x.ganho) / NULLIF(sum(x.dias), 0)::numeric, 3) INTO v_gmd
      FROM (SELECT w.data_pesagem, w.peso - lag(w.peso) OVER o AS ganho, w.data_pesagem - lag(w.data_pesagem) OVER o AS dias
              FROM pesagens w
              JOIN animais a ON a.id = w.animal_id AND a.tenant_id = w.tenant_id AND a.deleted_at IS NULL
                            AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
             WHERE w.tenant_id = p_tenant_id AND w.deleted_at IS NULL
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR w.fazenda_id = p_fazenda_id)
            WINDOW o AS (PARTITION BY w.animal_id ORDER BY w.data_pesagem, w.created_at)) x
     WHERE x.dias > 0 AND x.data_pesagem > v_hoje - 30 AND x.data_pesagem <= v_hoje
       AND x.ganho / x.dias::numeric BETWEEN -5 AND 5;

    -- despesa de venda (contribuição sobre a comercialização, comissão e outras): parâmetro do cliente, padrão 1,5%
    v_desp := public.fn_pecuaria_parametro(p_tenant_id, 'despesaVendaPct', 0, 100, 1.5);

    -- frete de venda por @: só fretes com peso informado; o peso do frete é vivo
    SELECT round(sum(v.custo_total) / NULLIF(sum(v.peso_kg * v_rend / 100 / 15), 0), 2) INTO v_frete
      FROM vw_frota_fretes v
     WHERE v.tenant_id = p_tenant_id AND v.tipo = 'VENDA' AND v.peso_kg > 0 AND v.custo_total > 0
       AND v.data >= public.fn_hoje() - 365
       AND (p_fazenda_id IS NULL OR v.fazenda_id = p_fazenda_id);

    RETURN v_cust || v_pesos || jsonb_build_object(
        'lote_id', p_lote_id,
        'lote_nome', v_res->>'lote_nome',
        'preco', v_preco,
        'custo_confinamento', round(COALESCE(v_oper, 0), 2),
        'gmd_30d', v_gmd,
        'custo_fixo_parametro', fn_pecuaria_parametro(p_tenant_id, 'custoFixoCabDia', 0, 1000, 0),
        'despesa_venda_pct', v_desp,
        'frete_venda_arroba', v_frete);
END $function$;

-- fn_os_item_baixa_estoque(): 2 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_os_item_baixa_estoque()'::regprocedure)) <> '927f3242ea6a838423ade4ff95f8cf94' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de fn_os_item_baixa_estoque() mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.fn_os_item_baixa_estoque()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_os record;
    v_maquina text;
    v_mov uuid;
    v_custo numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar peças em ordens de serviço.' USING ERRCODE = '42501';
    END IF;

    SELECT o.id, o.tenant_id, o.fazenda_id, o.maquina_id, o.status, o.responsavel INTO v_os
      FROM public.manutencao_frota o WHERE o.id = NEW.manutencao_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF auth.uid() IS NOT NULL AND v_os.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(v_os.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: a ordem de serviço é de outro cliente.' USING ERRCODE = '42501';
    END IF;
    IF v_os.status = 'cancelled' THEN
        RAISE EXCEPTION 'Esta ordem de serviço está cancelada: reabra a OS antes de lançar peças.' USING ERRCODE = '22023';
    END IF;

    NEW.id := COALESCE(NEW.id, gen_random_uuid());
    NEW.tenant_id := v_os.tenant_id;
    NEW.fazenda_id := v_os.fazenda_id;

    IF NOT EXISTS (SELECT 1 FROM public.produtos p
                    WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id AND p.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Peça inválida ou excluída do cadastro de produtos.' USING ERRCODE = '23503';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.depositos d
                    WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id AND d.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde a peça sai.' USING ERRCODE = '23503';
    END IF;

    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_os.maquina_id;

    -- A saída é registrada no dia em que a peça é lançada (é quando ela deixa o almoxarifado).
    -- A data segue a mesma base do estorno do Estoque (public.fn_hoje() do banco): o kardex ordena
    -- por data e depois por horário, e saída + devolução + nova saída precisam cair na mesma data.
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
        origem_destino, responsavel, observacao, created_at
    ) VALUES (
        NEW.tenant_id, NEW.fazenda_id, NEW.produto_id, NEW.deposito_id, 'SAIDA', NEW.quantidade,
        public.fn_hoje(),
        'Manutenção: ' || COALESCE(v_maquina, 'máquina'),
        COALESCE(NULLIF(btrim(COALESCE(v_os.responsavel, '')), ''), 'Sistema'),
        'manutencao_item:' || NEW.id::text,
        -- horário real (não o do início da transação): ao trocar a quantidade de uma peça, a
        -- devolução e a nova saída acontecem na mesma gravação e o kardex ordena por este campo
        clock_timestamp()
    ) RETURNING id, custo_unitario INTO v_mov, v_custo;

    NEW.movimentacao_id := v_mov;
    NEW.custo_unitario := COALESCE(v_custo, 0);
    RETURN NEW;
END;
$function$;

-- get_inventory_health(uuid,uuid): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.get_inventory_health(uuid,uuid)'::regprocedure)) <> '4fff105c11560367f8d246fa38f0a75e' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de get_inventory_health(uuid,uuid) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.get_inventory_health(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT jsonb_build_object(
    'total_patrimonio', COALESCE(SUM(p.estoque_atual * p.custo_medio), 0),
    'itens_falta', COUNT(*) FILTER (WHERE p.estoque_atual <= p.estoque_minimo),
    'acuracidade', (SELECT ROUND(AVG(a.accuracy), 1)
                      FROM public.auditorias_estoque a
                     WHERE a.tenant_id = p_tenant_id
                       AND a.status = 'completed'
                       AND a.accuracy IS NOT NULL
                       AND a.data >= public.fn_hoje() - 180
                       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)))
    FROM public.produtos p
   WHERE p.tenant_id = p_tenant_id
     AND p.deleted_at IS NULL
     AND p.is_storable = true
     AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id);
$function$;

-- registrar_nota_saida(jsonb,jsonb,jsonb): 5 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.registrar_nota_saida(jsonb,jsonb,jsonb)'::regprocedure)) <> 'e2ab32aae9b9a34ddeb2d602ff2920ce' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de registrar_nota_saida(jsonb,jsonb,jsonb) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := (p_nota->>'tenant_id')::uuid;
    v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
    v_num     text := nullif(trim(p_nota->>'numero_nota'), '');
    v_id      uuid;
    v_origem  text;
    v_romaneio uuid := nullif(p_nota->>'romaneio_id', '')::uuid;
    v_pedido  uuid := nullif(p_nota->>'pedido_id', '')::uuid;
    v_total_titulos numeric := 0;
    v_cred    jsonb;
    v_ped_ok  boolean := false;
    v_n       int;
    v_rom     public.romaneios%ROWTYPE;
    v_pnum    text;
    v_cat     uuid;
    v_grupo   uuid := gen_random_uuid();
    v_q       numeric;
    v_u       text;
    v_pr      numeric;
    v_base    text;
    v_desc    text;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF v_tenant IS NULL OR (v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar notas de saída.' USING ERRCODE = '42501';
    END IF;
    -- Sem a RLS, tudo que vem no payload precisa ser do tenant da sessão.
    IF v_fazenda IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = v_fazenda AND f.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.parceiros c WHERE c.id = (p_nota->>'cliente_id')::uuid AND c.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Cliente inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_romaneio IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Romaneio inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
                WHERE (nullif(i->>'produto_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.produtos pr WHERE pr.id = (i->>'produto_id')::uuid AND pr.tenant_id = v_tenant))
                   OR (nullif(i->>'deposito_id', '') IS NOT NULL
                       AND NOT EXISTS (SELECT 1 FROM public.depositos dp WHERE dp.id = (i->>'deposito_id')::uuid AND dp.tenant_id = v_tenant))) THEN
        RAISE EXCEPTION 'Produto ou depósito inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;

    PERFORM public.validar_cliente_para_venda((p_nota->>'cliente_id')::uuid);
    IF v_num IS NULL THEN
        v_num := public.proximo_numero_documento(v_tenant, 'nota_saida');
    END IF;

    IF EXISTS (SELECT 1 FROM public.notas_saida
                WHERE tenant_id = v_tenant AND cliente_id = (p_nota->>'cliente_id')::uuid
                  AND numero_nota = v_num AND coalesce(serie, '') = coalesce(p_nota->>'serie', '')
                  AND coalesce(modelo_fiscal, '') = coalesce(p_nota->>'modelo_fiscal', '')
                  AND status <> 'canceled') THEN
        RAISE EXCEPTION 'Já existe uma nota com o número %, série % e modelo % para este cliente.',
            v_num, coalesce(nullif(p_nota->>'serie', ''), 's/n'), coalesce(p_nota->>'modelo_fiscal', '');
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > public.fn_hoje()), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    IF v_total_titulos > 0 AND v_romaneio IS NULL THEN
        v_cred := public.verificar_credito_cliente((p_nota->>'cliente_id')::uuid, v_total_titulos);
        IF (v_cred->>'excede')::boolean THEN
            RAISE EXCEPTION 'Limite de crédito excedido: limite R$ %, em aberto R$ %, parcelas a prazo desta nota R$ %. Ajuste o limite do cliente ou receba à vista.',
                public.fmt_brl((v_cred->>'limite')::numeric),
                public.fmt_brl((v_cred->>'em_aberto')::numeric),
                public.fmt_brl((v_cred->>'novo')::numeric);
        END IF;
    END IF;

    INSERT INTO public.notas_saida (
        numero_nota, serie, cliente_id, natureza_operacao, data_emissao, valor_total, transportadora,
        observacoes, status, iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido,
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, public.fn_hoje()),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio;

        -- PCT-26 (VEN-01): a nota do romaneio grava UM item na unidade em que o acerto foi fechado
        -- (@ de carcaça, kg vivo ou cabeça): é dele que o contrato tira o volume entregue.
        -- Fica fora do bloco BEGIN..EXCEPTION do pedido, para não sumir junto com ele.
        SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
        SELECT h.quantidade, h.unidade, h.base_peso, h.preco_unitario, h.descricao
          INTO v_q, v_u, v_base, v_pr, v_desc
          FROM public.fn_romaneio_item_nota(v_romaneio, (p_nota->>'valor_total')::numeric) h;
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, quantidade,
                                              unidade, base_peso, preco_unitario, desconto, despesa_adicional, total)
        VALUES (v_tenant, v_id, NULL, NULL, v_desc, v_q, v_u, v_base, v_pr, 0, 0, (p_nota->>'valor_total')::numeric);

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_pedido IS NULL THEN
            BEGIN
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, public.fn_hoje()), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido: o mesmo da nota (unidade em que o acerto foi fechado).
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                VALUES (v_tenant, v_pedido, v_desc, v_q, v_u, v_pr, 0, (p_nota->>'valor_total')::numeric);
                UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
            EXCEPTION WHEN OTHERS THEN
                v_pedido := NULL;
            END;
        END IF;
    ELSE
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, ncm,
                                              quantidade, unidade, preco_unitario, desconto, despesa_adicional, total)
        SELECT v_tenant, v_id, nullif(i->>'produto_id', '')::uuid, nullif(i->>'deposito_id', '')::uuid,
               i->>'descricao', i->>'ncm', (i->>'quantidade')::numeric, i->>'unidade',
               COALESCE((i->>'preco_unitario')::numeric, 0), COALESCE((i->>'desconto')::numeric, 0),
               COALESCE((i->>'despesa_adicional')::numeric, 0), COALESCE((i->>'total')::numeric, 0)
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0;

        -- Baixa de estoque (o razão recusa saldo insuficiente e aborta tudo).
        INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, tipo, quantidade,
                data_movimentacao, origem_destino, responsavel, deposito_id, custo_unitario, origem)
        SELECT v_tenant, v_fazenda, (i->>'produto_id')::uuid, 'SAIDA',
               (i->>'quantidade')::numeric * COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               COALESCE((p_nota->>'data_emissao')::date, public.fn_hoje()), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        -- PCT-16 (FIN-08): categoria de receita ligada à categoria do produto de maior valor; sem ela, Receita Operacional.
        SELECT COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) INTO v_cat
          FROM public.notas_saida_itens i
          JOIN public.produtos pr ON pr.id = i.produto_id
          LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
          LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
         WHERE i.nota_id = v_id ORDER BY i.total DESC, i.id LIMIT 1;
        -- a mesma ligação serve à compra: aqui só vale se for categoria de receita
        IF v_cat IS NULL OR NOT EXISTS (SELECT 1 FROM public.categorias_sistema x
                                         WHERE x.id = v_cat AND x.tenant_id = v_tenant AND x.tipo_financeiro = 'RECEITA') THEN
            v_cat := public.fn_categoria_financeira(v_tenant, 'Receita Operacional', '#10b981');
        END IF;

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento,
                categoria_id, data_emissao, documento, parcela_num, parcela_total, grupo_parcelas)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto'),
               v_cat, COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()),
               v_num || COALESCE('/' || nullif(btrim(p_nota->>'serie'), ''), ''), x.ord::int,
               jsonb_array_length(p_titulos), v_grupo
          FROM jsonb_array_elements(p_titulos) WITH ORDINALITY AS x(t, ord);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok);
END
$function$;

-- verificar_credito_cliente(uuid,numeric): 1 CURRENT_DATE
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.verificar_credito_cliente(uuid,numeric)'::regprocedure)) <> 'da84d2d5100df7591b47a1afbcca3deb' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de verificar_credito_cliente(uuid,numeric) mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.verificar_credito_cliente(p_cliente uuid, p_valor numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_tenant_efetivo();
    v_limite  numeric;
    v_aberto  numeric;
    v_vencido numeric;
    v_adiant  numeric;
    v_desconta boolean;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_modulo('comercial_pedidos', 'read') OR public.fn_pode_modulo('financeiro', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o crédito do cliente.' USING ERRCODE = '42501';
    END IF;
    SELECT limite_credito INTO v_limite FROM public.parceiros WHERE id = p_cliente AND tenant_id = v_tenant;
    SELECT COALESCE(SUM(valor_total), 0),
           COALESCE(SUM(valor_total) FILTER (WHERE data_vencimento < public.fn_hoje()), 0)
      INTO v_aberto, v_vencido
      FROM public.contas_receber
     WHERE cliente_id = p_cliente AND status = 'PENDENTE' AND tenant_id = v_tenant;
    SELECT COALESCE(SUM(valor - valor_utilizado), 0) INTO v_adiant
      FROM public.adiantamentos
     WHERE parceiro_id = p_cliente AND tipo = 'CLIENTE' AND status = 'ABERTO' AND tenant_id = v_tenant;
    SELECT COALESCE((SELECT adiantamento_desconta_limite FROM public.tenant_config_fiscal WHERE tenant_id = v_tenant), true)
      INTO v_desconta;
    RETURN jsonb_build_object(
        'limite', v_limite,
        'em_aberto', v_aberto,
        'vencido', v_vencido,
        'adiantamentos', v_adiant,
        'novo', p_valor,
        'excede', v_limite IS NOT NULL
                  AND (CASE WHEN v_desconta THEN GREATEST(v_aberto - v_adiant, 0) ELSE v_aberto END) + COALESCE(p_valor, 0) > v_limite
    );
END
$function$;

COMMIT;
