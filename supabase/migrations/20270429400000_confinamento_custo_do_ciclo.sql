-- LOTE 7 / CONF-01, CONF-02 e CONF-03: custo e cabeças do ciclo de confinamento.
-- CONF-01: o custo do ciclo somava tudo que o animal gastou no período, mesmo em outro lote, e perdia o que foi gasto
--   no curral por quem já mudou de lote. Agora vale o lote do lançamento e a data. A compra continua por animal.
-- CONF-02: lote reaproveitado contava mortos e vendidos de ciclos antigos.
-- CONF-03: devolve custo_arroba = custo do ciclo (sem o boi magro) ÷ arrobas ganhas, arroba de 15 kg de carcaça.
SET LOCAL lock_timeout = '8s';

do $guarda$
begin
  if md5(pg_get_functiondef('public.fn_confinamento_fechamento(uuid,uuid,date,numeric)'::regprocedure)) <> 'a2eefa24a92cbc8a4b0fb622750467fe' then
    raise exception 'fn_confinamento_fechamento mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.custo_lotes_lancamentos(uuid,uuid[],date)'::regprocedure)) <> '8d8448c1c68f757289c2cd30b708ec64' then
    raise exception 'custo_lotes_lancamentos mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.previa_encerramento_confinamento(uuid,uuid,date,numeric)'::regprocedure)) <> 'a74e0fee6028d7be80cda7572c466c9a' then
    raise exception 'previa_encerramento_confinamento mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.encerrar_ciclo_confinamento(uuid,uuid,date,numeric,text,text,boolean)'::regprocedure)) <> '4d5fbcc3f746ea05fbc69d099fed4888' then
    raise exception 'encerrar_ciclo_confinamento mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.get_confinamento_ficha(uuid)'::regprocedure)) <> 'f5e43f3b633b495556374cd5678dc8cc' then
    raise exception 'get_confinamento_ficha mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_confinamento_fechamento(p_tenant uuid, p_id uuid, p_data_fim date, p_peso_final numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_c       public.confinamento%ROWTYPE;
    v_rend    numeric;
    v_diaria  numeric := public.fn_pecuaria_parametro(p_tenant, 'diariaOperacionalConfinamento', 0, 500, 0);
    v_dof     int;
    v_gmd     numeric;
    v_vivos   int;
    v_entrada int;
    v_saida   int;
    v_mortes  int;
    v_arrobas numeric;
    v_dias    numeric;
    v_aq      numeric;
    v_nu      numeric;
    v_sa      numeric;
    v_ou      numeric;
    v_op      numeric;
    v_tem     boolean;
    v_custo   numeric;
    v_pode_fin boolean := (auth.uid() IS NULL OR public.fn_pode_modulo('financeiro', 'read'));
    cr        public.resultado_lote_calc;
    v_margem  numeric;
BEGIN
    SELECT * INTO v_c FROM public.confinamento WHERE id = p_id AND tenant_id = p_tenant AND deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    -- BOV-A-02: rendimento da fazenda do lote do curral (senão o da organização, senão 52).
    v_rend := public.fn_pecuaria_parametro(p_tenant, 'rendimentoCarcaca', 40, 65, 52, COALESCE((SELECT l.fazenda_id FROM public.lotes l WHERE l.id = v_c.lote_id AND l.tenant_id = p_tenant), v_c.fazenda_id));

    v_dof := GREATEST(1, p_data_fim - COALESCE(v_c.data_inicio, p_data_fim));
    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_gmd := round((p_peso_final - v_c.peso_entrada) / v_dof, 3);
        IF v_gmd > 5 THEN
            RAISE EXCEPTION 'GMD de % kg/dia é impossível (máximo 5). Confira o peso de entrada (%), o peso de saída (%) e as datas.',
                replace(v_gmd::text, '.', ','), v_c.peso_entrada, p_peso_final;
        END IF;
    END IF;

    IF v_c.lote_id IS NULL THEN
        v_vivos := 0; v_mortes := 0; v_saida := 0;
    ELSE
        -- BOV-A-06: conta quem está no lote e quem já saiu por romaneio/venda dentro deste ciclo
        SELECT count(*) FILTER (WHERE (a.lote_id = v_c.lote_id AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO'))
                                   OR (upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO')
                                       AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = a.romaneio_id AND r.data < v_c.data_inicio))),
               count(*) FILTER (WHERE upper(coalesce(a.baixa_tipo, '')) = 'MORTE'
                                  AND (v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.baixa_data <= p_data_fim),
               count(*) FILTER (WHERE upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO'))
          INTO v_vivos, v_mortes, v_saida
          FROM public.animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
           -- CONF-02: quem saiu antes deste ciclo é de outro ciclo do mesmo lote
           AND (a.baixa_data IS NULL OR v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.status IS DISTINCT FROM 'A_CHEGAR';
    END IF;
    v_entrada := COALESCE(v_c.cabecas_entrada, v_saida + v_mortes);

    IF COALESCE(v_c.peso_entrada, 0) > 0 AND p_peso_final IS NOT NULL THEN
        v_arrobas := round(v_vivos * (p_peso_final * v_rend / 100.0 - v_c.peso_entrada * (v_rend - 4) / 100.0) / 15.0, 3);
    END IF;

    -- Animal-dias: presença de cada animal no lote dentro do ciclo (vw_frota_estadias_lote).
    SELECT COALESCE(sum(GREATEST(LEAST(e.fim, p_data_fim) - GREATEST(e.ini, COALESCE(v_c.data_inicio, e.ini)), 0)), 0)
      INTO v_dias
      FROM public.vw_frota_estadias_lote e
     WHERE e.tenant_id = p_tenant AND e.lote_id = v_c.lote_id;

    -- Custo do ciclo: tudo que o lote consumiu entre a entrada e a saída (motor único), por natureza.
    -- Aquisição à parte (não entra no custo do ciclo, PCT-14). Sem nenhum lançamento: desconhecido (NULL), não R$ 0.
    IF v_c.lote_id IS NOT NULL THEN
        SELECT sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO'),
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO') AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               sum(l.valor) FILTER (WHERE l.componente NOT IN ('AQUISICAO', 'NUTRICAO', 'SANIDADE', 'SANIDADE_SERVICO')
                                      AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim),
               bool_or(l.componente <> 'AQUISICAO' AND l.data BETWEEN COALESCE(v_c.data_inicio, DATE '1900-01-01') AND p_data_fim)
          INTO v_aq, v_nu, v_sa, v_ou, v_tem
          FROM public.vw_custo_animal_lancamentos l
          JOIN public.animais a ON a.id = l.animal_id AND a.tenant_id = p_tenant
         WHERE l.tenant_id = p_tenant
           -- CONF-01: aquisição é do animal; o resto é do lote em que foi gasto (a data já está no FILTER)
           AND CASE WHEN l.componente = 'AQUISICAO'
                    THEN COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
                         AND (a.baixa_data IS NULL OR v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.status IS DISTINCT FROM 'A_CHEGAR'
                    ELSE l.lote_id = v_c.lote_id END;
    END IF;
    -- bezerro nascido entra com o custo de formação, como se fosse o preço de compra
    IF v_c.lote_id IS NOT NULL THEN
        SELECT CASE WHEN COALESCE(sum(f.valor), 0) > 0 THEN COALESCE(v_aq, 0) + sum(f.valor) ELSE v_aq END
          INTO v_aq
          FROM public.animais a
         CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) = v_c.lote_id
           AND (a.baixa_data IS NULL OR v_c.data_inicio IS NULL OR a.baixa_data >= v_c.data_inicio) AND a.status IS DISTINCT FROM 'A_CHEGAR'
           AND COALESCE(a.valor_compra, 0) <= 0
           AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
           AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant, 'diasDesmama', 90, 365, 205)::int) <= p_data_fim
                OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'));
    END IF;
    v_op := round(v_diaria * v_dias, 2);
    IF COALESCE(v_tem, false) OR v_op > 0 THEN
        v_custo := round(COALESCE(v_nu, 0) + COALESCE(v_sa, 0) + COALESCE(v_ou, 0) + v_op, 2);
    END IF;

    -- Receita e margem (só com permissão do Financeiro): lê o MESMO resultado do lote (resultado_lote).
    IF v_pode_fin AND v_c.lote_id IS NOT NULL THEN
        SELECT * INTO cr FROM public.fn_resultado_lotes_calc(p_tenant, ARRAY[v_c.lote_id],
               CASE WHEN auth_helpers.fazendas_do_usuario() IS NULL THEN NULL ELSE v_c.fazenda_id END);
        IF cr.lote_id IS NOT NULL THEN
            v_margem := round(cr.receita - cr.custo_vendidos - cr.custo_perdas - v_op, 2);
        END IF;
    END IF;

    RETURN jsonb_build_object(
        'dof_real', v_dof,
        'gmd_realizado', v_gmd,
        'cabecas', v_vivos,
        'arrobas_produzidas', v_arrobas,
        'rendimento_pct', v_rend,
        'cabecas_entrada', v_entrada,
        'cabecas_saida', v_saida,
        'mortes', v_mortes,
        'mortalidade_pct', CASE WHEN v_entrada > 0 THEN round(v_mortes::numeric / v_entrada * 100, 2) END,
        'animal_dias', v_dias,
        'custo_aquisicao', round(v_aq, 2),
        'custo_nutricao', round(v_nu, 2),
        'custo_sanidade', round(v_sa, 2),
        'custo_operacional', CASE WHEN v_diaria > 0 THEN v_op END,
        'custo_outros', round(v_ou, 2),
        'custo_total_ciclo', v_custo,
        'custo_arroba', CASE WHEN v_custo IS NOT NULL AND v_arrobas > 0 THEN round(v_custo / v_arrobas, 2) END,
        'custo_cabeca_dia', CASE WHEN v_custo IS NOT NULL AND v_dias > 0 THEN round(v_custo / v_dias, 2) END,
        'diaria_operacional', v_diaria,
        'receita', CASE WHEN cr.lote_id IS NOT NULL THEN cr.receita END,
        'resultado_pendente_acerto', CASE WHEN cr.lote_id IS NOT NULL THEN (cr.vendidas = 0 OR cr.receita_estimada) END,
        'margem', v_margem,
        'margem_cabeca', CASE WHEN v_margem IS NOT NULL AND cr.vendidas > 0 THEN round(v_margem / cr.vendidas, 2) END
    );
END
$function$;

CREATE OR REPLACE FUNCTION public.custo_lotes_lancamentos(p_tenant_id uuid, p_lote_ids uuid[], p_desde date)
 RETURNS TABLE(lote_id uuid, data date, componente text, valor numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN /*pct05-fazenda*/ IF (SELECT auth_helpers.fazendas_do_usuario()) IS NOT NULL THEN p_lote_ids := ARRAY(SELECT l.id FROM public.lotes l WHERE l.id = ANY (p_lote_ids) AND (l.fazenda_id IS NULL OR auth_helpers.pode_fazenda(l.fazenda_id))); END IF;

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    RETURN QUERY
    SELECT l.lote_id AS lid,
           l.data,
           CASE WHEN l.componente = 'SANIDADE_SERVICO' THEN 'SANIDADE' ELSE l.componente END AS comp,
           sum(l.valor)
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id
       AND l.lote_id = ANY (p_lote_ids)
       AND l.componente <> 'AQUISICAO'
       AND (p_desde IS NULL OR l.data >= p_desde)
     GROUP BY 1, 2, 3
     ORDER BY 2, 3;
END
$function$;

CREATE OR REPLACE FUNCTION public.previa_encerramento_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_j jsonb;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT c.fazenda_id FROM public.confinamento c WHERE c.id = p_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o confinamento.' USING ERRCODE = '42501';
    END IF;
    IF p_data_fim IS NULL THEN
        RAISE EXCEPTION 'Informe a data de saída.';
    END IF;
    v_j := public.fn_confinamento_fechamento(p_tenant_id, p_id, p_data_fim, p_peso_final);
    -- Custo é dado financeiro: sem a permissão, só os números zootécnicos.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_j := v_j - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'custo_arroba', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_j;
END
$function$;

CREATE OR REPLACE FUNCTION public.encerrar_ciclo_confinamento(p_id uuid, p_tenant_id uuid, p_data_fim date, p_peso_final numeric, p_destino text, p_gta text, p_liberar_animais boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant   uuid := p_tenant_id;
    v_hoje     date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_ciclo    RECORD;
    v_destino  text := upper(btrim(COALESCE(p_destino, '')));
    v_bloq     int;
    v_lib      date;
    v_liberados int := 0;
    v_f        jsonb;
BEGIN
    PERFORM set_config('tauze.mover_animal', '1', true);  -- PCT-20g: troca de lote/pasto só por aqui
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar ciclos de confinamento.';
    END IF;
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    SELECT id, lote_id, data_inicio, status INTO v_ciclo
      FROM confinamento
     WHERE id = p_id AND tenant_id = v_tenant AND deleted_at IS NULL
       FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Curral não encontrado.';
    END IF;
    IF v_ciclo.status = 'archived' THEN
        RAISE EXCEPTION 'Este curral não está mais ativo (já foi encerrado). Atualize a página.';
    END IF;

    IF p_data_fim IS NULL OR p_data_fim > v_hoje THEN
        RAISE EXCEPTION 'A data de saída não pode ser futura.';
    END IF;
    IF v_ciclo.data_inicio IS NOT NULL AND p_data_fim < v_ciclo.data_inicio THEN
        RAISE EXCEPTION 'A data de saída não pode ser anterior à entrada (%).', v_ciclo.data_inicio;
    END IF;
    IF p_peso_final IS NULL OR p_peso_final <= 0 OR p_peso_final > 1500 THEN
        RAISE EXCEPTION 'Peso médio de saída inválido (informe entre 1 e 1500 kg).';
    END IF;
    IF v_destino NOT IN ('ABATE', 'PASTO', 'VENDA', 'OUTRO') THEN
        RAISE EXCEPTION 'Destino inválido: %.', COALESCE(p_destino, '(vazio)');
    END IF;
    IF v_destino IN ('ABATE', 'VENDA') AND NULLIF(btrim(COALESCE(p_gta, '')), '') IS NULL THEN
        RAISE EXCEPTION 'A GTA é obrigatória para o destino selecionado.';
    END IF;

    -- BOV-A-06: para abate ou venda os animais saem por romaneio (ou venda) ANTES de encerrar o curral;
    -- senão eles continuariam ativos no lote, recebendo custo, com o ciclo já fechado.
    IF v_destino IN ('ABATE', 'VENDA') AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(*) INTO v_bloq FROM animais a
         WHERE a.tenant_id = v_tenant AND a.deleted_at IS NULL AND a.lote_id = v_ciclo.lote_id
           AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA');
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Ainda há % animal(is) do lote fora de romaneio. Monte o romaneio (ou registre a venda) antes de encerrar o curral, ou remaneje os animais que vão ficar.', v_bloq;
        END IF;
    END IF;

    -- Abate: animal em carência de abate na data de saída não pode sair (mesma regra do embarque).
    IF v_destino = 'ABATE' AND v_ciclo.lote_id IS NOT NULL THEN
        SELECT count(DISTINCT a.id), max(c.liberacao) INTO v_bloq, v_lib
          FROM public.fn_animais_em_carencia_abate(v_tenant, p_data_fim) c
          JOIN animais a ON a.id = c.animal_id AND a.tenant_id = v_tenant AND a.deleted_at IS NULL
                        AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
         WHERE a.lote_id = v_ciclo.lote_id;
        IF v_bloq > 0 THEN
            RAISE EXCEPTION 'Bloqueio sanitário: % animal(is) do lote estão em carência de abate (liberação em %). Aguarde a liberação ou escolha outro destino.',
                v_bloq, to_char(v_lib, 'DD/MM/YYYY');
        END IF;
    END IF;

    -- Tudo calculado aqui: nenhum número vindo do navegador vale (CONF-01).
    v_f := public.fn_confinamento_fechamento(v_tenant, p_id, p_data_fim, p_peso_final);

    UPDATE confinamento
       SET data_fim = p_data_fim,
           peso_final = p_peso_final,
           destino = v_destino,
           status = 'archived',
           gmd_realizado = (v_f->>'gmd_realizado')::numeric,
           dof_real = (v_f->>'dof_real')::int,
           arrobas_produzidas = (v_f->>'arrobas_produzidas')::numeric,
           custo_total_ciclo = (v_f->>'custo_total_ciclo')::numeric,
           cabecas_entrada = (v_f->>'cabecas_entrada')::int,
           cabecas_saida = (v_f->>'cabecas_saida')::int,
           mortes = (v_f->>'mortes')::int,
           mortalidade_pct = (v_f->>'mortalidade_pct')::numeric,
           animal_dias = (v_f->>'animal_dias')::numeric::int,
           custo_aquisicao = (v_f->>'custo_aquisicao')::numeric,
           custo_nutricao = (v_f->>'custo_nutricao')::numeric,
           custo_sanidade = (v_f->>'custo_sanidade')::numeric,
           custo_operacional = (v_f->>'custo_operacional')::numeric,
           custo_outros = (v_f->>'custo_outros')::numeric,
           gta = NULLIF(btrim(COALESCE(p_gta, '')), '')
     WHERE id = p_id;

    -- Recria/Pasto: só os animais VIVOS do lote saem do confinamento (vendido/morto/excluído ficam
    -- como estão). Abate e venda têm fluxo próprio (romaneio).
    IF v_destino = 'PASTO' AND COALESCE(p_liberar_animais, false) AND v_ciclo.lote_id IS NOT NULL THEN
        UPDATE animais SET lote_id = NULL
         WHERE tenant_id = v_tenant AND lote_id = v_ciclo.lote_id AND deleted_at IS NULL
           AND upper(status) IN ('ATIVO', 'QUARENTENA');
        GET DIAGNOSTICS v_liberados = ROW_COUNT;
    END IF;

    -- Custo e margem só voltam para quem lê o Financeiro (a função é DEFINER).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        v_f := v_f - ARRAY['custo_aquisicao', 'custo_nutricao', 'custo_sanidade', 'custo_operacional', 'custo_outros',
                           'custo_total_ciclo', 'custo_cabeca_dia', 'custo_arroba', 'receita', 'margem', 'margem_cabeca'];
    END IF;
    RETURN v_f || jsonb_build_object('success', true, 'animais_liberados', v_liberados);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_confinamento_ficha(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  c record;
  v_ini date; v_fim date;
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
             'valor', round(coalesce(t.valor_total, 0), 2)) AS e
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
    'custo_alimentacao', round(v_custo, 2), 'tratos', v_trat, 'kg_fornecidos', round(v_kg, 1),
    'eventos', v_eventos);
END
$function$;
