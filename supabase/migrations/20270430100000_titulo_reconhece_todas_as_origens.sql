-- Lote 8 (FIN-06, PAS-01): título que nasce em outro módulo só muda de valor, favorecido ou existência na origem.
-- Faltavam: comissão e frete de venda, serviço sanitário, etapa de reforma de pasto, venda de máquina,
-- indenização e (EST-06) entrada de estoque. O vínculo passa a ficar gravado no próprio título (origem_modulo).
-- PAS-01: a etapa de reforma guarda a conta do serviço de terceiro, e por isso pode ser desfeita.
alter table public.contas_pagar   add column if not exists origem_modulo text;
alter table public.contas_receber add column if not exists origem_modulo text;
alter table public.contas_pagar   add column if not exists entrada_estoque_ids uuid[];
alter table public.reforma_etapas add column if not exists conta_pagar_id uuid references public.contas_pagar(id) on delete set null;
comment on column public.contas_pagar.origem_modulo is 'Módulo que criou o título quando não há outra coluna de vínculo: sanidade, reforma_pasto, entrada_estoque.';
comment on column public.contas_receber.origem_modulo is 'Módulo que criou o título quando não há outra coluna de vínculo: venda_maquina, indenizacao.';
comment on column public.contas_pagar.entrada_estoque_ids is 'Entradas de estoque (compra sem nota) que este título paga.';
create index if not exists idx_contas_pagar_entrada_estoque on public.contas_pagar using gin (entrada_estoque_ids) where entrada_estoque_ids is not null;
create index if not exists idx_reforma_etapas_conta_pagar on public.reforma_etapas (conta_pagar_id) where conta_pagar_id is not null;

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_titulo_origem(text,uuid)'::regprocedure)) <> 'db4fcecd5b7f07348f72174a569ab64d' then
    raise exception 'fn_titulo_origem mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_titulo_origem_protegido()'::regprocedure)) <> '6d370b8149ebf868296c49ea803609f8' then
    raise exception 'fn_titulo_origem_protegido mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.sanidade_gerar_conta_pagar(uuid,date)'::regprocedure)) <> 'dc3083691ee4e98fb494a52bd5074993' then
    raise exception 'sanidade_gerar_conta_pagar mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.frota_baixar_maquina(uuid,date,text,numeric,uuid,date)'::regprocedure)) <> 'f36c7f96eb14e6c0b144d5456eab90a9' then
    raise exception 'frota_baixar_maquina mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.rpc_registrar_indenizacao(uuid,uuid,date,numeric,text)'::regprocedure)) <> '498b336672b2a4c4555cc8e40132b8b1' then
    raise exception 'rpc_registrar_indenizacao mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.rpc_desfazer_indenizacao(uuid,uuid,text)'::regprocedure)) <> '26f372d8f1e66733e04b7b86d4e9e28b' then
    raise exception 'rpc_desfazer_indenizacao mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.register_pasture_renovation_step(json,uuid,uuid)'::regprocedure)) <> '5f6425b91e72fdc89fdb66dd84b3b9e4' then
    raise exception 'register_pasture_renovation_step mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.desfazer_etapa_reforma_pasto(uuid,uuid)'::regprocedure)) <> 'cc0f553edc7eb769347cd7d650fab28e' then
    raise exception 'desfazer_etapa_reforma_pasto mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- FIN-06: todas as origens
CREATE OR REPLACE FUNCTION public.fn_titulo_origem(p_tipo text, p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_origem text;
BEGIN
    IF upper(coalesce(p_tipo, '')) = 'PAGAR' THEN
        SELECT CASE
                 WHEN c.financiamento_id IS NOT NULL THEN 'um financiamento'
                 WHEN c.nota_entrada_id IS NOT NULL THEN 'uma nota de entrada'
                 WHEN c.compra_id IS NOT NULL THEN 'uma compra de animais'
                 WHEN EXISTS (SELECT 1 FROM public.abastecimentos x WHERE x.conta_pagar_id = c.id) THEN 'um abastecimento (Frota)'
                 WHEN EXISTS (SELECT 1 FROM public.manutencao_frota x WHERE x.conta_pagar_id = c.id) THEN 'uma ordem de serviço (Frota)'
                 WHEN EXISTS (SELECT 1 FROM public.frota_fretes x WHERE x.conta_pagar_id = c.id) THEN 'um frete (Frota)'
                 WHEN c.nota_saida_id IS NOT NULL THEN 'uma nota de saída (comissão ou frete da venda)'
                 WHEN c.romaneio_id IS NOT NULL THEN 'um romaneio (comissão da venda)'
                 WHEN c.origem_modulo = 'sanidade' THEN 'um manejo sanitário'
                 WHEN c.origem_modulo = 'reforma_pasto' THEN 'uma etapa de reforma de pasto'
                 WHEN c.origem_modulo = 'entrada_estoque' THEN 'uma entrada de estoque sem nota'
               END INTO v_origem
          FROM public.contas_pagar c WHERE c.id = p_id AND (v_tenant IS NULL OR c.tenant_id = v_tenant);
    ELSE
        SELECT CASE
                 WHEN c.romaneio_id IS NOT NULL THEN 'um romaneio'
                 WHEN c.nota_saida_id IS NOT NULL THEN 'uma nota de saída'
                 WHEN EXISTS (SELECT 1 FROM public.frota_fretes x WHERE x.conta_receber_id = c.id) THEN 'um frete (Frota)'
                 WHEN c.origem_modulo = 'venda_maquina' THEN 'a venda de uma máquina (Frota)'
                 WHEN c.origem_modulo = 'indenizacao' THEN 'a indenização de um animal'
               END INTO v_origem
          FROM public.contas_receber c WHERE c.id = p_id AND (v_tenant IS NULL OR c.tenant_id = v_tenant);
    END IF;
    RETURN v_origem;
END;
$function$;

-- FIN-06: o vínculo não se apaga pela tela; preencher um favorecido que estava em branco segue livre
CREATE OR REPLACE FUNCTION public.fn_titulo_origem_protegido()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo   text := CASE TG_TABLE_NAME WHEN 'contas_pagar' THEN 'PAGAR' ELSE 'RECEBER' END;
    v_origem text;
    v_parc_o uuid;
    v_parc_n uuid;
BEGIN
    IF current_user NOT IN ('authenticated', 'anon')
       OR COALESCE(current_setting('app.origem_titulo', true), '') = '1'
       OR COALESCE(current_setting('app.fin_baixa', true), '') = '1' THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    IF TG_OP = 'UPDATE' THEN
        NEW.origem_modulo := OLD.origem_modulo;
        IF v_tipo = 'PAGAR' THEN
            NEW.entrada_estoque_ids := OLD.entrada_estoque_ids;
        END IF;
        -- por jsonb: contas_pagar tem fornecedor_id e contas_receber tem cliente_id (o plpgsql não aceita citar o campo que não existe)
        v_parc_o := (to_jsonb(OLD) ->> CASE v_tipo WHEN 'PAGAR' THEN 'fornecedor_id' ELSE 'cliente_id' END)::uuid;
        v_parc_n := (to_jsonb(NEW) ->> CASE v_tipo WHEN 'PAGAR' THEN 'fornecedor_id' ELSE 'cliente_id' END)::uuid;
        IF NEW.valor_total IS NOT DISTINCT FROM OLD.valor_total
           AND (v_parc_o IS NULL OR v_parc_n IS NOT DISTINCT FROM v_parc_o)
           -- o documento é o que liga o título da indenização ao animal
           AND NOT (OLD.origem_modulo = 'indenizacao' AND NEW.documento IS DISTINCT FROM OLD.documento)
           AND NEW.lote_id IS NOT DISTINCT FROM OLD.lote_id
           AND NOT (upper(coalesce(NEW.status, '')) = 'CANCELADO' AND upper(coalesce(OLD.status, '')) <> 'CANCELADO') THEN
            RETURN NEW;          -- vencimento, categoria, centro de custo, forma de pagamento e anexos seguem livres
        END IF;
    END IF;

    v_origem := public.fn_titulo_origem(v_tipo, OLD.id);
    IF v_origem IS NULL THEN
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    RAISE EXCEPTION 'TITULO_DE_ORIGEM: este título veio de %: altere o valor, o parceiro, o lote ou cancele/exclua pela origem. Vencimento, categoria, centro de custo e forma de pagamento continuam livres aqui.', v_origem
        USING ERRCODE = '22023';
END;
$function$;

CREATE OR REPLACE FUNCTION public.sanidade_gerar_conta_pagar(p_sanidade_id uuid, p_vencimento date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_s public.sanidade%ROWTYPE;
    v_tenant uuid;
    v_cat uuid;
    v_id uuid;
BEGIN /*pct05-fazenda*/
    v_tenant := auth_helpers.get_tenant_efetivo();
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write')
       OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode gerar contas a pagar de manejos sanitários.';
    END IF;
    IF p_vencimento IS NULL THEN
        RAISE EXCEPTION 'Informe o vencimento da conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO v_s FROM public.sanidade WHERE id = p_sanidade_id AND tenant_id = v_tenant AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Manejo sanitário não encontrado.' USING ERRCODE = '23503';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_s.fazenda_id);
    IF COALESCE(v_s.custo_servico, 0) <= 0 THEN
        RAISE EXCEPTION 'Este manejo não tem custo de serviço para gerar conta a pagar.' USING ERRCODE = '22023';
    END IF;
    IF v_s.conta_pagar_id IS NOT NULL THEN
        RAISE EXCEPTION 'Este manejo já tem conta a pagar gerada.' USING ERRCODE = '22023';
    END IF;
    v_cat := public.fn_categoria_financeira(v_tenant, 'Serviços veterinários', '#14b8a6');
    INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, origem_modulo)
    VALUES (v_tenant, v_s.fazenda_id, v_s.prestador_id, left('Serviço sanitário: ' || COALESCE(v_s.titulo, 'manejo'), 200),
            v_s.custo_servico, p_vencimento, 'PENDENTE', v_cat, v_s.data_manejo, 'sanidade')
    RETURNING id INTO v_id;
    UPDATE public.sanidade SET conta_pagar_id = v_id WHERE id = v_s.id;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.frota_baixar_maquina(p_id uuid, p_data date, p_motivo text, p_valor numeric DEFAULT NULL::numeric, p_comprador_id uuid DEFAULT NULL::uuid, p_vencimento date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
    v_m public.maquinas%ROWTYPE;
    v_uso numeric; v_dep numeric; v_res numeric; v_contabil numeric; v_tit uuid; v_cat uuid;
BEGIN
    SELECT * INTO v_m FROM public.maquinas WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Máquina não encontrada.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_m.fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode dar baixa em máquinas.' USING ERRCODE = '42501';
    END IF;
    IF v_m.data_baixa IS NOT NULL THEN RAISE EXCEPTION 'Esta máquina já teve baixa em %.', to_char(v_m.data_baixa, 'DD/MM/YYYY'); END IF;
    IF p_motivo IS NULL OR p_motivo NOT IN ('VENDA', 'SUCATA', 'PERDA_TOTAL', 'DEVOLUCAO', 'DOACAO') THEN
        RAISE EXCEPTION 'Informe o motivo da baixa.';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN RAISE EXCEPTION 'A data da baixa é obrigatória e não pode ser futura.'; END IF;
    IF coalesce(p_valor, 0) < 0 THEN RAISE EXCEPTION 'O valor não pode ser negativo.'; END IF;
    IF p_motivo = 'VENDA' AND coalesce(p_valor, 0) <= 0 THEN RAISE EXCEPTION 'Informe o valor da venda.'; END IF;
    IF EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.maquina_id = p_id AND lower(coalesce(o.status, '')) NOT IN ('completed', 'cancelled')) THEN
        RAISE EXCEPTION 'Há ordem de serviço aberta para esta máquina: conclua ou cancele antes da baixa.';
    END IF;

    -- valor contábil = compra - depreciação pelo uso, sem passar do valor residual
    v_uso := greatest(coalesce(CASE WHEN public.fn_maquina_usa_km(v_m.tipo_medidor) THEN v_m.quilometragem_atual ELSE v_m.horimetro_atual END, 0)
             + coalesce(v_m.medidor_deslocamento, 0) - coalesce(v_m.medidor_aquisicao, 0), 0);
    v_dep := public.fn_frota_depreciacao_unidade(p_id);
    SELECT coalesce(v_m.valor_residual_pct, d.valor_residual_pct, 0) INTO v_res FROM public.fn_frota_depreciacao_padrao(v_m.tipo, v_m.tipo_medidor) d;
    IF v_m.valor_compra IS NOT NULL THEN
        v_contabil := round(greatest(v_m.valor_compra - coalesce(v_dep, 0) * v_uso, v_m.valor_compra * coalesce(v_res, 0) / 100), 2);
    END IF;

    IF p_motivo = 'VENDA' THEN
        IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
            RAISE EXCEPTION 'Acesso Negado: a venda gera um título a receber e seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
        END IF;
        SELECT c.id INTO v_cat FROM public.categorias_sistema c
         WHERE c.tenant_id = v_tenant AND c.modulo = 'financeiro' AND lower(c.nome) = 'venda de imobilizado' LIMIT 1;
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, categoria_id, origem_modulo)
        VALUES (v_tenant, v_m.fazenda_id, p_comprador_id, 'Venda de imobilizado - ' || v_m.nome, round(p_valor, 2),
                coalesce(p_vencimento, p_data), 'PENDENTE', v_cat, 'venda_maquina')
        RETURNING id INTO v_tit;
    END IF;

    UPDATE public.maquinas
       SET status = 'inactive', data_baixa = p_data, motivo_baixa = p_motivo, valor_baixa = p_valor,
           valor_contabil_baixa = v_contabil, baixa_conta_receber_id = v_tit
     WHERE id = p_id AND tenant_id = v_tenant;

    RETURN jsonb_build_object('valor_contabil', v_contabil,
        'resultado', CASE WHEN p_motivo = 'VENDA' AND v_contabil IS NOT NULL THEN round(p_valor - v_contabil, 2) END,
        'conta_receber_id', v_tit);
END $function$;

CREATE OR REPLACE FUNCTION public.rpc_registrar_indenizacao(p_tenant_id uuid, p_animal_id uuid, p_data date, p_valor numeric, p_documento text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_doc  text := nullif(btrim(coalesce(p_documento, '')), '');
    a      record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar receita de indenização.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF p_data IS NULL OR p_data > v_hoje THEN
        RAISE EXCEPTION 'Informe a data do recebimento (não pode ser futura).' USING ERRCODE = 'P0001';
    END IF;
    IF p_valor IS NULL OR p_valor <= 0 THEN
        RAISE EXCEPTION 'Informe o valor efetivamente recebido (maior que zero).' USING ERRCODE = 'P0001';
    END IF;

    SELECT x.id, x.brinco, x.baixa_tipo, x.baixa_data, x.baixa_valor, x.baixa_documento,
           x.baixa_indenizacao_recebida_em AS recebida_em
      INTO a
      FROM public.animais x
     WHERE x.id = p_animal_id AND x.tenant_id = p_tenant_id AND x.deleted_at IS NULL
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Animal não encontrado neste tenant.' USING ERRCODE = 'P0001';
    END IF;
    IF a.baixa_tipo IS NULL OR a.baixa_tipo NOT IN ('MORTE', 'ROUBO_EXTRAVIO') OR coalesce(a.baixa_valor, 0) <= 0 THEN
        RAISE EXCEPTION 'O animal % não tem indenização esperada (só morte ou roubo/extravio com valor informado na baixa).', a.brinco
            USING ERRCODE = 'P0001';
    END IF;
    IF a.recebida_em IS NOT NULL THEN
        RAISE EXCEPTION 'A indenização do animal % já foi registrada como recebida em %.', a.brinco, to_char(a.recebida_em, 'DD/MM/YYYY')
            USING ERRCODE = 'P0001';
    END IF;
    IF p_data < a.baixa_data THEN
        RAISE EXCEPTION 'O recebimento (%) não pode ser anterior à baixa (%).',
            to_char(p_data, 'DD/MM/YYYY'), to_char(a.baixa_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    -- Sem laudo não há receita: baixas antigas sem documento o recebem aqui.
    IF nullif(btrim(coalesce(a.baixa_documento, '')), '') IS NULL THEN
        IF v_doc IS NULL OR char_length(v_doc) < 3 THEN
            RAISE EXCEPTION 'Informe o nº do laudo ou B.O.: sem ele a indenização não pode ser reconhecida.' USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_doc := NULL;
    END IF;

    UPDATE public.animais x
       SET baixa_indenizacao_recebida_em = p_data,
           baixa_indenizacao_recebida_valor = p_valor,
           baixa_documento = coalesce(v_doc, x.baixa_documento)
     WHERE x.id = a.id;

    /*lote7*/
    INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status,
                                       categoria_id, documento, data_emissao, centro_custo, lote_id, origem_modulo)
    SELECT p_tenant_id, x.fazenda_id, 'Indenização do animal ' || x.brinco, p_valor, p_data, 'PENDENTE',
           (SELECT c.id FROM public.categorias_sistema c
             WHERE c.nome = 'Indenizações e Seguros Recebidos' AND (c.tenant_id = p_tenant_id OR c.tenant_id IS NULL)
             ORDER BY c.tenant_id NULLS LAST LIMIT 1),
           'IND-' || x.id::text, p_data, 'bovinocultura', coalesce(x.lote_saida_id, x.lote_id), 'indenizacao'
      FROM public.animais x WHERE x.id = a.id;

    PERFORM public.registrar_auditoria(
        'INDENIZACAO_RECEBIDA',
        'animais',
        NULL,
        'Indenização recebida do animal ' || a.brinco || ' em ' || to_char(p_data, 'DD/MM/YYYY'),
        NULL,
        jsonb_build_object('animal_id', a.id, 'esperado', a.baixa_valor, 'recebido', p_valor,
                               'data', p_data, 'documento', coalesce(v_doc, a.baixa_documento)));

    RETURN jsonb_build_object('animal_id', a.id, 'esperado', a.baixa_valor, 'recebido', p_valor);
END;
$function$;

-- Desfazer é a própria origem: pode cancelar o título que o Financeiro não pode
CREATE OR REPLACE FUNCTION public.rpc_desfazer_indenizacao(p_tenant_id uuid, p_animal_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_motivo text := nullif(btrim(coalesce(p_motivo, '')), '');
    a        record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para desfazer receita de indenização.' USING ERRCODE = '42501';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
    END IF;
    IF v_motivo IS NULL OR char_length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).' USING ERRCODE = 'P0001';
    END IF;
    SELECT x.id, x.brinco, x.baixa_indenizacao_recebida_em AS em, x.baixa_indenizacao_recebida_valor AS valor
      INTO a
      FROM public.animais x
     WHERE x.id = p_animal_id AND x.tenant_id = p_tenant_id AND x.deleted_at IS NULL
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Animal não encontrado neste tenant.' USING ERRCODE = 'P0001';
    END IF;
    IF a.em IS NULL THEN
        RAISE EXCEPTION 'O animal % não tem indenização recebida para desfazer.', a.brinco USING ERRCODE = 'P0001';
    END IF;

    /*lote7*/
    IF EXISTS (SELECT 1 FROM public.contas_receber t
                WHERE t.tenant_id = p_tenant_id AND t.documento = 'IND-' || a.id::text
                  AND (coalesce(t.valor_baixado, 0) > 0 OR upper(t.status) IN ('RECEBIDO', 'PAGO'))) THEN
        RAISE EXCEPTION 'O título da indenização já foi recebido no Financeiro: estorne o recebimento antes de desfazer.' USING ERRCODE = 'P0001';
    END IF;
    PERFORM set_config('app.origem_titulo', '1', true);
    UPDATE public.contas_receber t SET status = 'CANCELADO'
     WHERE t.tenant_id = p_tenant_id AND t.documento = 'IND-' || a.id::text AND upper(t.status) = 'PENDENTE';
    PERFORM set_config('app.origem_titulo', '', true);

    UPDATE public.animais x
       SET baixa_indenizacao_recebida_em = NULL, baixa_indenizacao_recebida_valor = NULL
     WHERE x.id = a.id;

    PERFORM public.registrar_auditoria(
        'INDENIZACAO_ESTORNADA',
        'animais',
        NULL,
        'Recebimento de indenização desfeito (animal ' || a.brinco || '): ' || v_motivo,
        jsonb_build_object('data', a.em, 'valor', a.valor),
        jsonb_build_object('animal_id', a.id, 'motivo', v_motivo));

    RETURN jsonb_build_object('animal_id', a.id, 'desfeito', a.valor);
END;
$function$;

-- PAS-01: a etapa guarda a conta a pagar do serviço de terceiro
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

-- PAS-01: a conta do serviço em aberto é cancelada junto; já paga, bloqueia; já cancelada ou excluída, segue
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

-- Serviço sanitário com valor ou vencimento errado: desfaz a conta pela origem e gera outra.
create or replace function public.sanidade_desfazer_conta_pagar(p_sanidade_id uuid)
returns void language plpgsql security definer set search_path to 'public' as $function$
declare
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_s public.sanidade%rowtype;
    v_c record;
begin
    if auth.uid() is null or v_tenant is null
       or not public.fn_pode_modulo('bovinocultura_sanidade', 'write')
       or not public.fn_pode_modulo('financeiro', 'write') then
        raise exception 'Acesso Negado: seu perfil não pode desfazer contas a pagar de manejos sanitários.' using errcode = '42501';
    end if;
    select * into v_s from public.sanidade where id = p_sanidade_id and tenant_id = v_tenant and deleted_at is null for update;
    if not found then raise exception 'Manejo sanitário não encontrado.' using errcode = '23503'; end if;
    perform auth_helpers.exige_fazenda(v_s.fazenda_id);
    if v_s.conta_pagar_id is null then
        raise exception 'Este manejo não tem conta a pagar.' using errcode = '22023';
    end if;
    select upper(coalesce(c.status, '')) as status, greatest(coalesce(c.valor_baixado, 0), coalesce(c.valor_pago, 0)) as pago
      into v_c from public.contas_pagar c where c.id = v_s.conta_pagar_id for update;
    if found and (v_c.status = 'PAGO' or v_c.pago > 0) then
        raise exception 'A conta deste manejo já tem pagamento. Estorne em Contas a Pagar antes de desfazer.' using errcode = '22023';
    end if;
    update public.contas_pagar set status = 'CANCELADO' where id = v_s.conta_pagar_id and upper(coalesce(status, '')) <> 'CANCELADO';
    update public.sanidade set conta_pagar_id = null where id = v_s.id;
end $function$;
revoke all on function public.sanidade_desfazer_conta_pagar(uuid) from public, anon;
grant execute on function public.sanidade_desfazer_conta_pagar(uuid) to authenticated;

-- Títulos que já existem ganham o vínculo (nenhum valor muda).
update public.contas_pagar c set origem_modulo = 'sanidade'
  from public.sanidade s where s.conta_pagar_id = c.id and c.origem_modulo is null;
update public.contas_receber c set origem_modulo = 'venda_maquina'
  from public.maquinas m where m.baixa_conta_receber_id = c.id and c.origem_modulo is null;
update public.contas_receber c set origem_modulo = 'indenizacao'
  from public.animais a where c.documento = 'IND-' || a.id::text and a.tenant_id = c.tenant_id and c.origem_modulo is null;
