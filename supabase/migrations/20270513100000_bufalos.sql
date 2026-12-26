-- Etapa 5 das criações: búfalos.
-- A espécie nasce guardada: nenhum cliente vê nem cadastra enquanto o administrador não mudar a situação dela.
-- Gado: nada muda. O que falava só de boi passa a perguntar a espécie, e o preço do boi deixa de valer para o búfalo.
do $guarda$
declare
  r record;
begin
  for r in select * from (values
    ('public.custo_animais_resumo(uuid,uuid[],uuid,uuid)', '3c9badac1f740c2696e34712fa49d28b'),
    ('public.custo_animal_itens(uuid,uuid)', 'ce76a717d5a898a234d104a1fd6e3ed5'),
    ('public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid)', 'a37e48780ddadf331d4af7d1f49c5bf7'),
    ('public.get_dashboard_custo_arroba_produzida(uuid,uuid,integer)', '8155f909110ee6aeb90d95d9babe1dc2'),
    ('public.margem_romaneio(uuid)', '8797149f9cb1012eeddaa9459d21b936'),
    ('public.mercado_lotes_equilibrio(uuid,uuid)', '9a1bbf46d243f36daefb25c4a6228671'),
    ('public.mercado_ponto_equilibrio(uuid,uuid,uuid,numeric,numeric)', '10c2ffb5e465e05ae265962a72b1a819'),
    ('public.registrar_nota_saida(jsonb,jsonb,jsonb)', '2978a97a72e17d68b350fb7ef5518082'),
    ('public.rpc_importar_animais(uuid,uuid,jsonb)', '88ade95526b61b18caa16627492c085d'),
    ('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)', '746671a63ac8fba590ab047b8f181d81'),
    ('public.trg_sanidade_bloqueia_lactante()', '1373248c1132a6682e24add677ef45c0')
  ) x(funcao, esperado) loop
    if md5(pg_get_functiondef(r.funcao::regprocedure)) <> r.esperado then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.funcao;
    end if;
  end loop;
end
$guarda$;

insert into public.especies (id, nome, criacao_limite, vende_por_arroba, kg_por_arroba, rendimento_padrao_pct, rendimento_min_pct, rendimento_max_pct, gestacao_padrao_dias, gestacao_min_dias, gestacao_max_dias, cobertura_ate_parto_max_dias, intervalo_entre_partos_min_dias, parto_min_dias, toque_max_dias, peso_nascer_max_kg, desmama_min_dias, desmama_max_dias, gmd_min_kg, gmd_max_kg, peso_min_kg, peso_max_kg, cria_max_meses, jovem_max_meses, matriz_idade_meses, peso_terminado_kg, peso_terminado_femea_kg, peso_sem_pesagem_kg, idade_min_cobertura_meses, dias_min_pos_parto) values ('bubalino', 'Búfalos', 'bufalos', true, 15, 50, 40, 60, 310, 290, 345, 355, 295, 265, 330, 90, 90, 365, 0.05, 2.5, 15, 1300, 12, 24, 42, 480, 440, 500, 18, 30);

insert into public.especies_categorias (especie_id, papel, nome, reconhece, ua_sem_pesagem) values
  ('bubalino', 'cria_macho', 'Bezerro', '^bezerr', 0.3),
  ('bubalino', 'cria_femea', 'Bezerra', '^bezerr', 0.3),
  ('bubalino', 'jovem_inteiro', 'Garrote', '^garrote', 0.6),
  ('bubalino', 'jovem_castrado', 'Novilho', '^novilh', 0.6),
  ('bubalino', 'jovem_femea', 'Novilha', '^novilh', 0.6),
  ('bubalino', 'matriz', 'Búfala', '^(b[uú]fala|matriz)', 1.1),
  ('bubalino', 'reprodutor', 'Touro', '^touro', 1.4),
  ('bubalino', 'terminado', 'Búfalo Gordo', '^b[uú]falo gordo', 1.1),
  ('bubalino', 'magro', 'Búfalo Magro', '^b[uú]falo magro', 1),
  ('bubalino', 'adulto', 'Búfalo', '^b[uú]falo$', 1.1);

insert into public.especies_racas (especie_id, raca, gestacao_dias, peso_terminado_kg, peso_terminado_femea_kg) values
  ('bubalino', 'Murrah', 308, 490, 450),
  ('bubalino', 'Mediterrâneo', 312, 480, 440),
  ('bubalino', 'Jafarabadi', 310, 520, 470),
  ('bubalino', 'Carabao', 325, 440, 400);

-- custo de formação do bezerro: búfalo de corte segue a mesma conta do gado
CREATE OR REPLACE FUNCTION public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL::uuid[], p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
 SET plan_cache_mode TO 'force_custom_plan'
AS $function$
#variable_conflict use_column
DECLARE
    v_desmama int;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    -- Custo é dado financeiro: sem a permissão, nada é calculado.
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;
    v_desmama := public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int;

    RETURN QUERY
    WITH alvo AS (
        SELECT a.id, a.status AS st, COALESCE(a.lote_id, a.lote_saida_id) AS lote,
               -- bezerro nascido na fazenda: custo zero até a desmama real (data_desmama) ou, sem ela, nascimento + diasDesmama (D-06)
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                    THEN COALESCE(a.data_desmama, a.data_nascimento + v_desmama) END AS fim_cria,
               -- custo de formação (parâmetro da fazenda): entra no bezerro nascido já desmamado ou vendido.
               -- É gerencial: não altera valor_compra, DRE de resultado nem LCDPR.
               CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                     AND (COALESCE(a.data_desmama, a.data_nascimento + v_desmama) <= public.fn_hoje()
                          OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
                     AND a.especie_id IN ('bovino', 'bubalino') AND COALESCE(a.valor_compra, 0) <= 0  -- V-11: valor de implantação digitado substitui a formação
                    THEN public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id)
                    ELSE 0 END AS formacao
          FROM public.animais a
         WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
           AND (p_animal_ids IS NULL OR a.id = ANY (p_animal_ids))
           AND (p_lote_id IS NULL OR COALESCE(a.lote_id, a.lote_saida_id) = p_lote_id)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
    ), soma AS (
        SELECT l.animal_id AS aid,
               sum(l.valor) FILTER (WHERE l.componente = 'AQUISICAO') AS aq,
               sum(l.valor) FILTER (WHERE l.componente = 'NUTRICAO') AS nu,
               sum(l.valor) FILTER (WHERE l.componente IN ('SANIDADE', 'SANIDADE_SERVICO')) AS sa,
               sum(l.valor) FILTER (WHERE l.componente = 'REPRODUCAO') AS re,
               sum(l.valor) FILTER (WHERE l.componente IN ('ESTOQUE', 'PASTO')) AS es,
               sum(l.valor) FILTER (WHERE l.componente = 'MAQUINARIO') AS ma,
               sum(l.valor) FILTER (WHERE l.componente = 'FRETE') AS fr,
               sum(l.valor) FILTER (WHERE l.componente = 'DESPESA') AS de,
               sum(l.valor) AS tot
          FROM public.vw_custo_animal_lancamentos l
          JOIN alvo al0 ON al0.id = l.animal_id
         WHERE l.tenant_id = p_tenant_id
           AND (p_animal_ids IS NULL OR l.animal_id = ANY (p_animal_ids))
           AND NOT (al0.fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < al0.fim_cria)
         GROUP BY l.animal_id
    )
    SELECT al.id,
           COALESCE(s.aq, 0), COALESCE(s.nu, 0), COALESCE(s.sa, 0), COALESCE(s.re, 0) + al.formacao,
           COALESCE(s.es, 0), COALESCE(s.ma, 0), COALESCE(s.fr, 0), COALESCE(s.de, 0),
           COALESCE(s.tot, 0) + al.formacao,
           al.st,
           al.lote,
           upper(coalesce(al.st, '')) IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO')
      FROM alvo al
      LEFT JOIN soma s ON s.aid = al.id;
END
$function$;

CREATE OR REPLACE FUNCTION public.custo_animal_itens(p_tenant_id uuid, p_animal_id uuid)
 RETURNS TABLE(data date, componente text, valor numeric, descricao text, fase text, origem text, origem_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_fim_cria date;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id));

    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver custos.' USING ERRCODE = '42501';
    END IF;

    -- Bezerro nascido: o custo anterior à desmama não entra (D-06), igual a custo_animais_resumo.
    SELECT CASE WHEN lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
                 AND (a.data_desmama IS NOT NULL OR a.data_nascimento IS NOT NULL)
                THEN COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) END
      INTO v_fim_cria
      FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id;

    RETURN QUERY
    SELECT l.data, l.componente, l.valor,
           CASE l.componente
               WHEN 'AQUISICAO' THEN 'Compra do animal'
               WHEN 'NUTRICAO' THEN COALESCE((SELECT d.nome FROM public.custos_animal c
                                               JOIN public.dietas d ON d.id = c.dieta_id WHERE c.id = l.origem_id), 'Trato')
               WHEN 'SANIDADE' THEN COALESCE((SELECT COALESCE(s.titulo, s.produto) FROM public.sanidade_animais sa
                                               JOIN public.sanidade s ON s.id = sa.sanidade_id WHERE sa.id = l.origem_id), 'Manejo sanitário')
               WHEN 'SANIDADE_SERVICO' THEN COALESCE((SELECT s.titulo FROM public.sanidade s WHERE s.id = l.origem_id), 'Serviço sanitário')
               WHEN 'REPRODUCAO' THEN COALESCE((SELECT e.tipo_evento FROM public.eventos_reprodutivos e WHERE e.id = l.origem_id), 'Manejo reprodutivo')
               WHEN 'ESTOQUE' THEN COALESCE((SELECT p.nome FROM public.movimentacoes_estoque m
                                              JOIN public.produtos p ON p.id = m.produto_id WHERE m.id = l.origem_id), 'Insumo do estoque')
               WHEN 'MAQUINARIO' THEN 'Maquinário do lote'
               WHEN 'FRETE' THEN 'Frete do lote'
               WHEN 'PASTO' THEN COALESCE(
                    (SELECT 'Manejo do pasto ' || ps.nome FROM public.pasto_manejos pm JOIN public.pastos ps ON ps.id = pm.pasto_id WHERE pm.id = l.origem_id),
                    (SELECT 'Reforma do pasto ' || ps.nome FROM public.reforma_etapas re JOIN public.reformas_pasto rp ON rp.id = re.reforma_id
                       JOIN public.pastos ps ON ps.id = rp.pasto_id WHERE re.id = l.origem_id), 'Pasto') || ' (rateio por UA-dia)'
               WHEN 'DESPESA' THEN COALESCE((SELECT k.nome FROM public.categorias_sistema k WHERE k.id = l.origem_id), 'Despesa sem categoria') || ' (rateio do mês)'
               ELSE l.componente
           END,
           l.fase, l.origem, l.origem_id
      FROM public.vw_custo_animal_lancamentos l
     WHERE l.tenant_id = p_tenant_id AND l.animal_id = p_animal_id
       AND NOT (v_fim_cria IS NOT NULL AND l.data IS NOT NULL AND l.data < v_fim_cria)
    UNION ALL
    -- custo de formação do bezerro nascido: o mesmo valor que custo_animais_resumo soma
    SELECT COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int),
           'REPRODUCAO'::text, f.valor::numeric, 'Formação do bezerro (até a desmama)'::text, NULL::text, 'animais'::text, a.id
      FROM public.animais a
     CROSS JOIN LATERAL (SELECT public.fn_pecuaria_parametro(p_tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) AS valor) f
     WHERE a.id = p_animal_id AND a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND a.especie_id IN ('bovino', 'bubalino') AND f.valor > 0 AND COALESCE(a.valor_compra, 0) <= 0
       AND lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda')
       AND (COALESCE(a.data_desmama, a.data_nascimento + public.fn_pecuaria_parametro(p_tenant_id, 'diasDesmama', 90, 365, 205)::int) <= public.fn_hoje()
            OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
     ORDER BY 1 DESC NULLS LAST, 2;
END
$function$;

CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'public'
AS $function$
DECLARE
    r           public.romaneios%ROWTYPE;
    v_receita   numeric;
    v_total     int := 0;
    v_sem       int := 0;
    v_vend      int := 0;
    v_sem_orig  int := 0;
    v_aquis     numeric := 0;
    v_nut       numeric := 0;
    v_san       numeric := 0;
    v_maq       numeric := 0;
    v_outros    numeric := 0;
    v_custo     numeric := 0;
    v_perdas    numeric := 0;
    v_ids       uuid[];
    v_lotes     jsonb;
BEGIN
    -- Custo e margem são dado financeiro (PCT-04).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o resultado da venda.' USING ERRCODE = '42501';
    END IF;

    SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    v_receita := COALESCE(r.valor_liquido, r.valor_bruto, r.valor_estimado, 0);

    SELECT array_agg(ra.animal_id) INTO v_ids
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id AND a.tenant_id = r.tenant_id
     WHERE ra.romaneio_id = p_romaneio;

    -- Motor único: o custo do animal é o mesmo do painel, do dossiê e do Financeiro, antes e depois de concluir.
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE NOT c.e_perda AND c.total <= 0),
           COALESCE(SUM(c.aquisicao), 0),
           COALESCE(SUM(c.nutricao), 0),
           COALESCE(SUM(c.sanidade), 0),
           COALESCE(SUM(c.maquinario + c.frete), 0),
           COALESCE(SUM(c.estoque + c.despesas + c.reproducao), 0),
           COALESCE(SUM(c.total), 0),
           COALESCE(SUM(c.total) FILTER (WHERE c.e_perda), 0)
      INTO v_total, v_sem, v_aquis, v_nut, v_san, v_maq, v_outros, v_custo, v_perdas
      FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c;

    -- V-11: vendidos sem custo de origem (a margem deles está superestimada)
    SELECT count(*),
           count(*) FILTER (WHERE COALESCE(a.valor_compra, 0) <= 0
                              AND NOT (lower(coalesce(a.origem, '')) IN ('nascido', 'nascimento', 'nascimento na fazenda') AND a.especie_id IN ('bovino', 'bubalino')
                                       AND public.fn_pecuaria_parametro(r.tenant_id, 'custoFormacaoBezerro', 0, 1000000, 0, a.fazenda_id) > 0))
      INTO v_vend, v_sem_orig
      FROM public.animais a
     WHERE a.id = ANY (COALESCE(v_ids, ARRAY[]::uuid[])) AND a.tenant_id = r.tenant_id
       AND upper(coalesce(a.status, '')) NOT IN ('MORTO', 'DESCARTADO', 'EXTRAVIADO');

    -- PCT-15: o resultado do(s) lote(s) de onde os animais saíram (a mesma conta do detalhe do lote e do Financeiro).
    SELECT jsonb_agg(jsonb_build_object(
               'lote_id', x.lid, 'lote_nome', rl->>'lote_nome',
               'custo_arroba_produzida', rl->'custo_arroba_produzida', 'custo_cabeca_dia', rl->'custo_cabeca_dia',
               'margem', rl->'margem', 'margem_arroba', rl->'margem_arroba', 'fechado', rl->'fechado'))
      INTO v_lotes
      FROM (SELECT DISTINCT c.lote_id AS lid
              FROM public.custo_animais_resumo(r.tenant_id, COALESCE(v_ids, ARRAY[]::uuid[])) c
             WHERE c.lote_id IS NOT NULL) x
     CROSS JOIN LATERAL (SELECT public.resultado_lote(x.lid) AS rl) y;

    RETURN jsonb_build_object(
        'lotes', COALESCE(v_lotes, '[]'::jsonb),
        'receita', v_receita,
        'custo_aquisicao', round(v_aquis, 2),
        'margem', v_receita - v_aquis,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_aquis) / v_receita * 100, 1) END,
        'custo_sanidade', round(v_san, 2),
        'custo_nutricao', round(v_nut, 2),
        'custo_maquinario', round(v_maq, 2),
        'custo_outros', round(v_outros, 2),
        'custo_perdas', round(v_perdas, 2),
        'custo_total', round(v_custo, 2),
        'margem_completa', round(v_receita - v_custo, 2),
        'margem_completa_pct', CASE WHEN v_receita > 0
              THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem,
        'animais_vendidos', v_vend,
        'animais_sem_origem', v_sem_orig
    );
END
$function$;

-- custo da arroba por criação; sem escolha, a margem só conta gado, porque o preço que chega é o do boi
drop function public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid);
CREATE FUNCTION public.get_dashboard_custeio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_rendimento_pct numeric DEFAULT 52, p_preco_arroba numeric DEFAULT NULL::numeric, p_custo_fixo_dia numeric DEFAULT 0, p_lote_id uuid DEFAULT NULL::uuid, p_especie text DEFAULT NULL::text)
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
    v_linhas public.custo_animal_linha[];
    v_rc_org NUMERIC;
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

    v_rc_org := public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52);

    -- Motor único (custo_animais_resumo): aquisição, trato, sanidade, reprodução, estoque, maquinário, frete.
    -- Roda uma vez só; o custeio e o resultado dos lotes usam as mesmas linhas.
    SELECT array_agg(r::public.custo_animal_linha) INTO v_linhas
      FROM public.custo_animais_resumo(v_auth_tenant, NULL, p_lote_id, p_fazenda_id) r;

    WITH custo AS (
        SELECT r.animal_id, r.total, r.e_perda, r.lote_id FROM unnest(v_linhas) r
    ),
    animal_custo AS (
        SELECT a.id,
               a.lote_id,
               a.especie_id,
               -- BOV-A-02: rendimento da fazenda do animal (senão o da organização, senão 52)
               CASE WHEN a.especie_id = 'bovino' THEN COALESCE(fz.rc, v_rc_org) ELSE sp.rendimento_padrao_pct END AS rc,
               -- PNL-01: margem só de animal de engorda (lote de engorda/corte/terminação/confinamento ou macho com 12+ meses)
               COALESCE(l.finalidade ILIKE ANY (ARRAY['%engorda%', '%corte%', '%termina%', '%confin%'])
                OR EXISTS (SELECT 1 FROM public.confinamento cf WHERE cf.lote_id = a.lote_id AND cf.tenant_id = v_auth_tenant AND cf.status = 'active')
                OR (upper(coalesce(a.sexo, '')) = 'M' AND a.data_nascimento IS NOT NULL AND a.data_nascimento <= public.fn_hoje() - 365), false) AS engorda,
               COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0), 0) AS peso,
               c.total + (v_fixo * GREATEST((public.fn_hoje() - COALESCE(a.data_entrada, a.data_nascimento, a.created_at::date)), 0)) AS custo
          FROM public.animais a
          JOIN custo c ON c.animal_id = a.id
          -- quem não vende por arroba fica fora do custeio da @
          JOIN public.especies sp ON sp.id = a.especie_id AND sp.vende_por_arroba
          LEFT JOIN public.lotes l ON l.id = a.lote_id
          LEFT JOIN (SELECT f.id, public.fn_pecuaria_parametro(v_auth_tenant, 'rendimentoCarcaca', 40, 65, 52, f.id) AS rc
                       FROM public.fazendas f WHERE f.tenant_id = v_auth_tenant) fz ON fz.id = a.fazenda_id
         WHERE a.tenant_id = v_auth_tenant
           AND a.deleted_at IS NULL
           AND public.fn_no_rebanho(a.status)
           AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
    ),
    base AS (
        -- só entra quem tem peso E custo registrado; sem custo, o "custo/@" seria fictício
        SELECT id, peso, custo, engorda, rc, (p_especie IS NOT NULL OR especie_id = 'bovino') AS com_preco, (peso * rc / 100.0 / 15.0) AS arrobas
          FROM animal_custo
         WHERE peso > 0 AND custo > 0
    ),
    eng AS (
        -- BOV-A-03: o custo da @ em estoque é só do gado de engorda
        SELECT * FROM base WHERE engorda
    ),
    perdas AS (
        -- Animal morto, descartado ou extraviado de um lote que ainda tem animal vivo: o custo dele é do lote.
        SELECT c.animal_id, c.total
          FROM custo c
         WHERE c.e_perda AND c.lote_id IS NOT NULL
           AND c.lote_id IN (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL AND ac.engorda)
    ),
    rl AS (
        -- PCT-15 (INT-08): custo da @ PRODUZIDA e custo cabeça-dia, pela mesma conta do resultado_lote() dos lotes com
        -- animal vivo (custo sem a aquisição ÷ @ ganhas). Não depende do p_rendimento_pct: vale o parâmetro da fazenda.
        SELECT sum(x.custo_producao_com_perdas) AS pc, sum(x.custo_producao_sem_perdas) AS ps,
               sum(x.arrobas_produzidas) AS ap, sum(x.cabeca_dias) AS cd, count(*) AS n,
               -- custos do lote fora dos animais: custo fixo por cabeça-dia + diária operacional do confinamento (a mesma soma do resultado_lote)
               sum(x.cabeca_dias) * v_pfixo + COALESCE((SELECT sum(cf.custo_operacional) FROM public.confinamento cf
                    WHERE cf.tenant_id = v_auth_tenant AND cf.lote_id = ANY (SELECT ac.lote_id FROM animal_custo ac WHERE ac.lote_id IS NOT NULL)), 0) AS ex
          FROM public.fn_resultado_lotes_das_linhas(v_auth_tenant,
                   (SELECT array_agg(DISTINCT ac.lote_id) FROM animal_custo ac WHERE ac.lote_id IS NOT NULL),
                   v_linhas) x
    )
    SELECT jsonb_build_object(
        'animais_total',     (SELECT COUNT(*) FROM animal_custo),
        'animais_na_base',   (SELECT COUNT(*) FROM base),
        'animais_sem_custo', (SELECT COUNT(*) FROM animal_custo WHERE custo <= 0 OR peso <= 0),
        'custo_total',       COALESCE((SELECT SUM(custo) FROM eng), 0),
        'base_engorda',      true,
        'custo_cabeca_cria', (SELECT round(AVG(custo), 2) FROM base WHERE NOT engorda),
        'animais_cria',      (SELECT COUNT(*) FROM base WHERE NOT engorda),
        'custo_perdas',      COALESCE((SELECT SUM(total) FROM perdas), 0),
        'animais_perdas',    (SELECT COUNT(*) FROM perdas),
        'custo_total_com_perdas', COALESCE((SELECT SUM(custo) FROM eng), 0) + COALESCE((SELECT SUM(total) FROM perdas), 0),
        'arrobas_carcaca',   COALESCE((SELECT SUM(arrobas) FROM eng), 0),
        -- D-06: os dois números sempre calculados; o principal (padrão "com perdas") é custo_arroba.
        'custo_arroba',      (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_com_perdas', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_sem_perdas', (SELECT SUM(custo) / NULLIF(SUM(arrobas), 0) FROM eng),
        'margem_cabeca',     CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT (SUM(arrobas * p_preco_arroba - custo) - COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(COUNT(*), 0) FROM base WHERE engorda AND com_preco) END,
        'margem_cabeca_sem_perdas', CASE WHEN p_preco_arroba IS NULL OR p_preco_arroba <= 0 THEN NULL
                                  ELSE (SELECT AVG(arrobas * p_preco_arroba - custo) FROM base WHERE engorda AND com_preco) END,
        'custo_frete_lotes', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),
        'custo_maquinario_lotes', COALESCE((SELECT SUM(COALESCE(ap.custo_total, 0) + CASE WHEN fr.tenant_id IS NULL THEN ap.custo_operador ELSE 0 END)
                                                          FROM public.frota_apontamentos ap
                                                          LEFT JOIN public.vw_frota_folha_rateada fr ON fr.tenant_id = ap.tenant_id
                                                         WHERE ap.tenant_id = v_auth_tenant AND ap.lote_id IS NOT NULL), 0),
        -- PCT-15: custo da @ produzida (D-06: o principal segue o parâmetro custoArrobaSemPerdas, padrão "com perdas").
        'custo_arroba_estoque', (SELECT (SUM(custo) + COALESCE((SELECT SUM(total) FROM perdas), 0)) / NULLIF(SUM(arrobas), 0) FROM eng),
        'custo_arroba_produzida', (SELECT CASE WHEN ap > 0 THEN round((CASE WHEN v_sem THEN ps ELSE pc END + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_com_perdas', (SELECT CASE WHEN ap > 0 THEN round((pc + ex) / ap, 2) END FROM rl),
        'custo_arroba_produzida_sem_perdas', (SELECT CASE WHEN ap > 0 THEN round((ps + ex) / ap, 2) END FROM rl),
        'arrobas_produzidas', (SELECT round(ap, 3) FROM rl),
        'cabeca_dias',       (SELECT round(cd, 0) FROM rl),
        'custo_cabeca_dia',  (SELECT CASE WHEN cd > 0 THEN round((pc + ex) / cd, 2) END FROM rl),
        'animais_engorda',   (SELECT COUNT(*) FROM base WHERE engorda),
        'custo_fixo_cab_dia', v_fixo,
        'custos_extra_lotes', (SELECT round(ex, 2) FROM rl),
        'lotes_na_conta',    (SELECT n FROM rl),
        'principal_sem_perdas', v_sem,
        'rendimento_pct',    COALESCE((SELECT round(SUM(peso * rc) / NULLIF(SUM(peso), 0), 1) FROM eng), v_rend),
        'preco_arroba',      p_preco_arroba
    ) INTO v_result;

    RETURN v_result;
END;
$function$;
revoke all on function public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid,text) from public, anon;
grant execute on function public.get_dashboard_custeio(uuid,uuid,numeric,numeric,numeric,uuid,text) to authenticated, service_role;

drop function public.get_dashboard_custo_arroba_produzida(uuid,uuid,integer);
CREATE FUNCTION public.get_dashboard_custo_arroba_produzida(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid, p_dias integer DEFAULT 90, p_especie text DEFAULT NULL::text)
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
               a.fazenda_id, a.especie_id, sp.rendimento_padrao_pct,
               p.peso - LAG(p.peso) OVER w AS ganho,
               (p.data_pesagem - LAG(p.data_pesagem) OVER w) AS dias
          FROM public.pesagens p
          JOIN public.animais a ON a.id = p.animal_id AND a.deleted_at IS NULL
                               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
          -- quem não vende por arroba fica fora do ganho e do custo
          JOIN public.especies sp ON sp.id = a.especie_id AND sp.vende_por_arroba
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
           AND (p_especie IS NULL OR a.especie_id = p_especie)
        WINDOW w AS (PARTITION BY p.animal_id ORDER BY p.data_pesagem, p.created_at)
    ), validos AS (
        SELECT animal_id, data_pesagem, fazenda_id, especie_id, rendimento_padrao_pct,
               ganho * least(dias, data_pesagem - (v_hoje - v_dias)) / dias::numeric AS ganho,
               least(dias, data_pesagem - (v_hoje - v_dias)) AS dias
          FROM pares
         WHERE dias > 0 AND data_pesagem > v_hoje - v_dias AND data_pesagem <= v_hoje
           AND (ganho / dias::numeric) BETWEEN -5 AND 5
    ), tot AS (
        -- BOV-A-02: o ganho de cada animal vira @ pelo rendimento da fazenda dele
        SELECT sum(ganho) AS ganho_kg, sum(dias) AS animal_dias, count(DISTINCT animal_id) AS animais,
               sum(ganho * CASE WHEN v.especie_id = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant_id, 'rendimentoCarcaca', 40, 65, 52, v.fazenda_id)
                                ELSE v.rendimento_padrao_pct END) / 100.0 / 15.0 AS arrobas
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
revoke all on function public.get_dashboard_custo_arroba_produzida(uuid,uuid,integer,text) from public, anon;
grant execute on function public.get_dashboard_custo_arroba_produzida(uuid,uuid,integer,text) to authenticated, service_role;

-- ponto de equilíbrio compara com a cotação do boi: só gado
CREATE OR REPLACE FUNCTION public.mercado_lotes_equilibrio(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, nome text, finalidade text, cabecas integer, peso_medio numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT l.id, l.nome, l.finalidade, count(*)::int,
           round(avg(COALESCE(NULLIF(a.peso_atual, 0), NULLIF(a.peso_inicial, 0))), 1)
      FROM lotes l
      JOIN animais a ON a.lote_id = l.id AND a.tenant_id = l.tenant_id AND a.deleted_at IS NULL
                    AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
     WHERE l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND l.especie_id = 'bovino'
     GROUP BY l.id, l.nome, l.finalidade
     ORDER BY 5 DESC NULLS LAST, l.nome
$function$;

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
                                     GREATEST(COALESCE(p_custo_fixo_dia, 0), 0), p_lote_id, 'bovino');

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
              JOIN especies sp ON sp.id = a.especie_id AND sp.id = 'bovino'
             WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
               AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
               AND lower(COALESCE(a.categoria, '')) !~ '^touro'
               AND NOT (lower(COALESCE(a.categoria, '')) ~ '^(vaca|matriz)' AND COALESCE(a.finalidade, '') !~* 'corte|engorda|descarte')
               AND (p_lote_id IS NULL OR a.lote_id = p_lote_id)
               AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id)) p;

    -- ganho de peso dos últimos 30 dias: mesma conta de calculate_herd_gmd, com recorte por lote
    SELECT round(sum(x.ganho) / NULLIF(sum(x.dias), 0)::numeric, 3) INTO v_gmd
      FROM (SELECT w.data_pesagem, w.peso - lag(w.peso) OVER o AS ganho, w.data_pesagem - lag(w.data_pesagem) OVER o AS dias
              FROM pesagens w
              JOIN animais a ON a.id = w.animal_id AND a.tenant_id = w.tenant_id AND a.deleted_at IS NULL
                            AND upper(a.status) IN ('ATIVO', 'QUARENTENA')
              JOIN especies sp ON sp.id = a.especie_id AND sp.id = 'bovino'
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
     WHERE v.tenant_id = p_tenant_id AND v.tipo = 'VENDA' AND COALESCE(v.especie_id, 'bovino') = 'bovino' AND v.peso_kg > 0 AND v.custo_total > 0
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

-- búfalo também só sai por romaneio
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
    v_pedido_falhou boolean := false;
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
    -- PCT-35b (VEN-09/VEN-12)
    v_chave   text := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '\D', '', 'g'), '');
    v_cfop    text := nullif(btrim(coalesce(p_nota->>'cfop', '')), '');
    v_frete   numeric := coalesce(nullif(p_nota->>'valor_frete', '')::numeric, 0);
    v_transp  uuid := nullif(p_nota->>'transportadora_id', '')::uuid;
    v_fpc     text := nullif(p_nota->>'frete_por_conta', '');
    v_comis   uuid;
    v_pct     numeric;
    v_vcom    numeric;
    v_cbase   text;
    v_cmodo   text;
    v_venc    date;
    -- ROM-05: complemento da nota emitida no embarque
    v_compl   public.notas_saida%ROWTYPE;
    v_eh_compl boolean := false;
    v_falta   numeric;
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
    IF v_romaneio IS NOT NULL THEN
        PERFORM 1 FROM public.romaneios r WHERE r.id = v_romaneio FOR UPDATE;
        SELECT * INTO v_compl FROM public.notas_saida n
         WHERE n.tenant_id = v_tenant AND n.romaneio_id = v_romaneio AND n.status IS DISTINCT FROM 'canceled'
         ORDER BY n.created_at LIMIT 1;
        v_eh_compl := FOUND;
        IF v_eh_compl THEN
            v_falta := -COALESCE(public.fn_romaneio_nota_diferenca(v_romaneio), 0);
            IF NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio AND r.acerto_data IS NOT NULL) OR v_falta <= 0.05 THEN
                RAISE EXCEPTION 'NOTA_REPETIDA: este romaneio já tem a nota % e não há diferença a complementar.', v_compl.numero_nota USING ERRCODE = 'P0001';
            END IF;
            IF (p_nota->>'valor_total')::numeric > v_falta + 0.05 THEN
                RAISE EXCEPTION 'O complemento é de no máximo R$ % (diferença entre o acerto e as notas já emitidas).', public.fmt_brl(v_falta) USING ERRCODE = 'P0001';
            END IF;
        ELSIF EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = v_romaneio
                         AND (r.status NOT IN ('Pendente', 'Em Trânsito', 'Concluído') OR r.tipo_destino NOT IN ('VENDA', 'ABATE'))) THEN
            RAISE EXCEPTION 'Só romaneio de venda ou abate, não cancelado, tem nota de saída.' USING ERRCODE = 'P0001';
        END IF;
    END IF;
    /*lote7*/
    IF v_romaneio IS NULL AND EXISTS (
        SELECT 1 FROM jsonb_array_elements(COALESCE(p_itens, '[]'::jsonb)) i
          LEFT JOIN public.produtos pr ON pr.id = nullif(i->>'produto_id', '')::uuid AND pr.tenant_id = v_tenant
         WHERE regexp_replace(COALESCE(nullif(i->>'ncm', ''), pr.ncm, ''), '\D', '', 'g') LIKE '0102%'
            -- VEN-03: animal cadastrado sem NCM também é gado, quando sai por cabeça ou arroba
            OR (COALESCE(nullif(i->>'ncm', ''), pr.ncm, '') = ''
                AND lower(btrim(COALESCE(nullif(i->>'unidade', ''), pr.unidade, ''))) IN ('cab', 'cabeça', 'cabeca', 'cabeças', 'cabecas', '@', 'arroba', 'arrobas')
                AND lower(COALESCE(nullif(i->>'descricao', ''), pr.nome, '')) ~ '\m(bois?|vacas?|novilh[ao]s?|garrotes?|bezerr[ao]s?|touros?|bovinos?|b[uú]fal[oa]s?|bubalin[oa]s?|gado)\M')) THEN
        RAISE EXCEPTION 'Gado só pode ser vendido por romaneio de embarque: monte o romaneio e emita a nota a partir dele.' USING ERRCODE = 'P0001';
    END IF;
    IF v_pedido IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Pedido inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF nullif(p_nota->>'contrato_id', '') IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.contratos k WHERE k.id = (p_nota->>'contrato_id')::uuid AND k.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Contrato inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros t WHERE t.id = v_transp AND t.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Transportadora inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF v_frete < 0 THEN RAISE EXCEPTION 'O valor do frete não pode ser negativo.' USING ERRCODE = '22023'; END IF;
    IF v_fpc IS NOT NULL AND v_fpc NOT IN ('EMITENTE', 'DESTINATARIO') THEN
        RAISE EXCEPTION 'Frete por conta de: use EMITENTE ou DESTINATARIO.' USING ERRCODE = '22023';
    END IF;
    IF v_chave IS NOT NULL THEN
        IF NOT public.fn_chave_acesso_valida(v_chave) THEN
            RAISE EXCEPTION 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos com dígito verificador correto.' USING ERRCODE = '22023';
        END IF;
        IF EXISTS (SELECT 1 FROM public.notas_saida x WHERE x.tenant_id = v_tenant AND x.chave_acesso = v_chave) THEN
            RAISE EXCEPTION 'CHAVE_REPETIDA: já existe uma nota com esta chave de acesso.' USING ERRCODE = '23505';
        END IF;
    END IF;
    IF v_cfop IS NOT NULL AND v_cfop !~ '^[0-9]{4}$' THEN
        RAISE EXCEPTION 'O CFOP deve ter 4 dígitos.' USING ERRCODE = '22023';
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

    -- FIN-06: as parcelas têm de fechar com o líquido da nota (com ou sem o Funrural já descontado).
    IF jsonb_typeof(p_titulos) = 'array' AND jsonb_array_length(p_titulos) > 0 THEN
        DECLARE
            v_soma numeric;
            v_liq numeric := COALESCE(nullif(p_nota->>'valor_liquido', '')::numeric, nullif(p_nota->>'valor_total', '')::numeric, 0);
            v_fun numeric := COALESCE(nullif(p_nota->>'funrural_retido', '')::numeric, 0);
        BEGIN
            SELECT COALESCE(SUM((t->>'valor_total')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_titulos) t;
            IF abs(v_soma - v_liq) > 0.05 AND abs(v_soma - (v_liq - v_fun)) > 0.05 THEN
                RAISE EXCEPTION 'PARCELAS_DIFEREM: as parcelas somam R$ % e o líquido da nota é R$ %. Ajuste as parcelas.',
                    public.fmt_brl(v_soma), public.fmt_brl(v_liq) USING ERRCODE = '22023';
            END IF;
        END;
    END IF;

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > public.fn_hoje()), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    -- FIN-11: o limite de crédito vale também para a venda de gado (nota de romaneio) a prazo.
    IF v_total_titulos > 0 THEN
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
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id,
        chave_acesso, cfop, data_autorizacao, valor_frete, transportadora_id, frete_por_conta)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, public.fn_hoje()),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id,
           v_chave, v_cfop, r.data_autorizacao, NULLIF(v_frete, 0), v_transp, v_fpc
      FROM jsonb_populate_record(null::public.notas_saida, p_nota) r
    RETURNING id INTO v_id;

    v_origem := 'Nota Fiscal Saída ' || v_num || ' #' || left(v_id::text, 8);

    IF v_romaneio IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM public.romaneios WHERE id = v_romaneio AND nullif(trim(coalesce(gta_numero, '')), '') IS NOT NULL) THEN
            RAISE EXCEPTION 'O romaneio não tem GTA: informe o número da GTA no romaneio antes de emitir a nota.';
        END IF;
        -- O título nasceu no acerto do romaneio: a nota só se liga a ele.
        UPDATE public.contas_receber SET nota_saida_id = v_id
         WHERE tenant_id = v_tenant AND romaneio_id = v_romaneio AND NOT v_eh_compl;
        IF v_eh_compl THEN
            UPDATE public.notas_saida SET nota_complementada_id = v_compl.id WHERE id = v_id;
        END IF;

        -- PCT-26 (VEN-01): a nota do romaneio grava UM item na unidade em que o acerto foi fechado
        -- (@ de carcaça, kg vivo ou cabeça): é dele que o contrato tira o volume entregue.
        -- Fica fora do bloco BEGIN..EXCEPTION do pedido, para não sumir junto com ele.
        SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
        SELECT h.quantidade, h.unidade, h.base_peso, h.preco_unitario, h.descricao
          INTO v_q, v_u, v_base, v_pr, v_desc
          FROM public.fn_romaneio_item_nota(v_romaneio, (p_nota->>'valor_total')::numeric) h;
        IF v_eh_compl THEN
            v_desc := 'Complemento de valor da nota ' || v_compl.numero_nota || ' - ' || v_desc;
            -- O volume já contou na primeira nota; se ela saiu por cabeça (antes do acerto), o contrato conta as @ aqui.
            IF EXISTS (SELECT 1 FROM public.notas_saida_itens i JOIN public.notas_saida n2 ON n2.id = i.nota_id
                        WHERE n2.romaneio_id = v_romaneio AND n2.id <> v_id AND n2.status IS DISTINCT FROM 'canceled' AND i.unidade IN ('@', 'kg')) THEN
                v_q := 1; v_u := 'un'; v_base := NULL;
            END IF;
            v_pr := round((p_nota->>'valor_total')::numeric / v_q, 4);
        END IF;
        INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, quantidade,
                                              unidade, base_peso, preco_unitario, desconto, despesa_adicional, total)
        VALUES (v_tenant, v_id, NULL, NULL, v_desc, v_q, v_u, v_base, v_pr, 0, 0, (p_nota->>'valor_total')::numeric);

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_eh_compl THEN
            v_pedido := v_compl.pedido_id;
            UPDATE public.notas_saida SET pedido_id = v_pedido WHERE id = v_id;
        ELSIF v_pedido IS NULL THEN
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
                -- a nota segue sem o pedido (acessório), mas o motivo não se perde: log no banco e aviso na tela
                RAISE WARNING 'registrar_nota_saida: pedido do romaneio % não foi gerado: %', v_romaneio, SQLERRM;
                v_pedido_falhou := true;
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

    -- PCT-35b (VEN-09): comissão do pedido e frete por conta do emitente viram contas a pagar ligadas à nota.
    IF v_pedido IS NOT NULL AND v_romaneio IS NULL THEN
        SELECT p.comissionado_id, p.comissao_percentual, p.comissao_base, p.comissao_modo
          INTO v_comis, v_pct, v_cbase, v_cmodo FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant;
        IF v_comis IS NOT NULL AND COALESCE(v_pct, 0) > 0 THEN
            -- FIN-13: base bruta ou líquida (sem o Funrural retido) e vencimento na emissão ou parcela a parcela.
            v_vcom := (p_nota->>'valor_total')::numeric
                      - CASE WHEN v_cbase = 'LIQUIDO' THEN coalesce(nullif(p_nota->>'funrural_retido', '')::numeric, 0) ELSE 0 END;
            SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
            PERFORM public.fn_gerar_comissao_pagar(v_tenant, v_fazenda, v_comis, v_pct, v_vcom, v_cmodo,
                    'Comissão ' || v_pct || '% - NF Saída ' || v_num, v_num,
                    COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_id, NULL, v_venc);
        END IF;
    END IF;
    IF v_fpc = 'EMITENTE' AND v_frete > 0 AND v_transp IS NOT NULL THEN
        SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                                         categoria_id, data_emissao, documento, nota_saida_id)
        VALUES (v_tenant, v_fazenda, v_transp, 'Frete - NF Saída ' || v_num, v_frete, COALESCE(v_venc, public.fn_hoje()), 'PENDENTE',
                public.fn_categoria_financeira(v_tenant, 'Fretes sobre Vendas', '#0ea5e9'),
                COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_num, v_id);
    END IF;

    -- Nota de um pedido: o pedido passa a entregue (se o perfil puder alterá-lo).
    IF v_pedido IS NOT NULL THEN
        -- FIN-09: o pedido só vira "entregue" quando as notas cobrem todos os itens; antes disso segue pendente
        -- (faturamento parcial). Pedido de romaneio mantém a regra antiga (uma nota fecha).
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending'
           AND (v_romaneio IS NOT NULL OR romaneio_id IS NOT NULL OR public.fn_pedido_totalmente_faturado(v_pedido, v_tenant, NULL));
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending')
                    OR NOT public.fn_pedido_totalmente_faturado(v_pedido, v_tenant, NULL);
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok,
                              'pedido_romaneio_falhou', v_pedido_falhou);
END
$function$;

-- o item da nota de compra leva o nome da criação
CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(p_tenant_id uuid, p_lote jsonb, p_animais jsonb, p_nota jsonb DEFAULT NULL::jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE v_nota_propria boolean := false; v_nchave text; v_ndesc numeric; v_nbruto numeric; v_ntipo text; v_devido numeric; v_soma numeric; v_soma_an numeric; v_n_vc int;
    v_lote_id     uuid;
    v_nota_id     uuid := NULL;
    v_qtd         int;
    v_nf          text;
    v_forn        uuid;
    v_n_animais   int;
    v_n_contas    int := 0;
    v_n_pes       int := 0;
    v_hoje        date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data_compra date;
    v_data_pes    date;
    v_data_ent    date;
    v_created     timestamptz;
    v_n_sem_lote  int;
    v_n_lotes     int;
    v_lote_dest   uuid := NULL;
    v_lt          public.lotes%ROWTYPE;
    v_vagas       jsonb;
    v_custo       numeric;
    v_forn_nome   text;
    v_n_exist     int;
    v_qtd_antes   int;
    v_kg_antes    numeric;
    v_n_peso      int;
    v_kg_novo     numeric;
    v_qtd_rec     int;
    v_custo_tot   numeric;
    v_nf_lote     text;
    v_forn_lote   text;
    -- PCT-25c (COM-18 item 5): retenção configurável de Funrural/SENAR
    v_cfg         record;
    v_pf          record;
    v_ret_aplica  boolean := false;
    v_ret_base    numeric := 0;
    v_ret_inss    numeric := 0;
    v_ret_senar   numeric := 0;
    v_ret_total   numeric := 0;
    v_ret_motivo  text;
    v_vend_total  numeric := 0;
    v_vend_ult    bigint;
    v_novas       jsonb := '[]'::jsonb;
    v_elem        jsonb;
    v_ord         bigint;
    v_novo        numeric;
    v_acum        numeric := 0;
    v_venc_ret    date;
    v_fazenda_ret uuid;
    -- PCT-18 (CPA-02): como o preço foi fechado e de que peso
    v_forma       text;
    v_base_peso   text;
    v_quebra_comb numeric;
    v_morte_conta text;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id     := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd         := (p_lote->>'quantidade_cabecas')::int;
    v_nf          := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn        := nullif(p_lote->>'fornecedor_id', '')::uuid;
    v_data_compra := nullif(p_lote->>'data_compra', '')::date;
    v_data_pes    := nullif(p_lote->>'data_pesagem', '')::date;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;
    IF v_data_compra IS NULL THEN
        RAISE EXCEPTION 'Informe a data da compra.';
    END IF;
    IF v_data_compra > v_hoje THEN
        RAISE EXCEPTION 'A data da compra não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;
    IF v_data_pes IS NOT NULL AND v_data_pes > v_hoje THEN
        RAISE EXCEPTION 'A data da pesagem não pode ser futura.' USING ERRCODE = 'P0001';
    END IF;

    -- Data da pesagem de entrada = data da pesagem da compra (senão a data da compra).
    -- A trigger fn_valida_data_pesagem (20261208110000) toma como ENTRADA do animal a
    -- data_compra do lote de compra: a pesagem não pode ser anterior a ela.
    -- animais.created_at também é a data da compra (a entrada nunca fica depois da pesagem).
    v_data_ent := coalesce(v_data_pes, v_data_compra);
    IF v_data_ent < v_data_compra THEN
        RAISE EXCEPTION 'A data da pesagem (%) não pode ser anterior à data da compra (%).',
            to_char(v_data_ent, 'DD/MM/YYYY'), to_char(v_data_compra, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_created  := (v_data_compra::timestamp AT TIME ZONE 'America/Sao_Paulo');

    -- Sexo obrigatório (antes: lote fechado gravava NULL)
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(sexo text)
                WHERE a.sexo IS NULL OR upper(btrim(a.sexo)) NOT IN ('M', 'F')) THEN
        RAISE EXCEPTION 'Informe o sexo (macho ou fêmea) de todos os animais da compra.' USING ERRCODE = 'P0001';
    END IF;

    -- Peso individual na mesma faixa do CHECK de pesagens
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_animais) AS a(peso_inicial numeric)
                WHERE a.peso_inicial IS NOT NULL AND (a.peso_inicial < 5 OR a.peso_inicial > 1500)) THEN
        RAISE EXCEPTION 'Peso individual fora da faixa aceita (5 a 1500 kg).' USING ERRCODE = 'P0001';
    END IF;

    -- Lote destino: um só para todos os animais; do tenant; ATIVO/PENDENTE
    SELECT count(*) FILTER (WHERE a.lote_id IS NULL),
           count(DISTINCT a.lote_id),
           (array_agg(DISTINCT a.lote_id) FILTER (WHERE a.lote_id IS NOT NULL))[1]
      INTO v_n_sem_lote, v_n_lotes, v_lote_dest
      FROM jsonb_to_recordset(p_animais) AS a(lote_id uuid);
    IF v_n_lotes > 1 OR (v_n_lotes = 1 AND v_n_sem_lote > 0) THEN
        RAISE EXCEPTION 'Todos os animais da compra devem ir para o mesmo lote de destino.' USING ERRCODE = 'P0001';
    END IF;
    IF v_lote_dest IS NOT NULL THEN
        SELECT l.* INTO v_lt
          FROM public.lotes l
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Lote de destino não encontrado.' USING ERRCODE = 'P0001';
        END IF;
        IF upper(coalesce(v_lt.status, 'ATIVO')) NOT IN ('ATIVO', 'PENDENTE') THEN
            RAISE EXCEPTION 'O lote de destino está % e não recebe animais. Escolha um lote Ativo ou Pendente.',
                upper(v_lt.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Limite do plano (o trigger só conta linha a linha; aqui conferimos a compra inteira)
    -- valem as vagas da criação comprada: gado cheio não impede comprar outra, nem o contrário
    v_vagas := public.fn_animais_vagas(p_tenant_id, coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino'));
    IF v_vagas->>'incluida' = 'false' THEN
        RAISE EXCEPTION 'O seu plano não inclui a criação "%". Fale com o suporte.', v_vagas->>'nome' USING ERRCODE = 'P0001';
    END IF;
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_qtd THEN
        RAISE EXCEPTION 'Limite de % animais do plano seria ultrapassado%: restam % vaga(s) e a compra tem % cabeças.',
            v_vagas->>'limite', CASE WHEN v_vagas->>'criacao' = 'bovinos' THEN '' ELSE ' em "' || (v_vagas->>'nome') || '"' END,
            v_vagas->>'vagas', v_qtd USING ERRCODE = 'P0001';
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- PCT-18 (CPA-02): forma de negociação, base do peso e quem arca com a morte no transporte.
    v_forma       := upper(coalesce(nullif(btrim(p_lote->>'forma_negociacao'), ''), 'TOTAL'));
    v_base_peso   := upper(coalesce(nullif(btrim(p_lote->>'base_peso'), ''), 'ORIGEM'));
    v_morte_conta := upper(coalesce(nullif(btrim(p_lote->>'morte_por_conta'), ''), 'COMPRADOR'));
    v_quebra_comb := nullif(p_lote->>'quebra_combinada_pct', '')::numeric;
    IF v_forma NOT IN ('ARROBA', 'KG', 'CABECA', 'TOTAL') THEN
        RAISE EXCEPTION 'Forma de negociação inválida.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso NOT IN ('ORIGEM', 'DESTINO', 'ORIGEM_COM_QUEBRA') THEN
        RAISE EXCEPTION 'Base do peso inválida (origem, destino ou origem com quebra).' USING ERRCODE = 'P0001';
    END IF;
    IF v_morte_conta NOT IN ('COMPRADOR', 'VENDEDOR') THEN
        RAISE EXCEPTION 'Informe se a morte no transporte é por conta do comprador ou do vendedor.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso <> 'ORIGEM' AND v_forma NOT IN ('ARROBA', 'KG') THEN
        RAISE EXCEPTION 'Acertar pelo peso de chegada ou com quebra combinada só vale para negociação por @ ou por kg.' USING ERRCODE = 'P0001';
    END IF;
    IF v_base_peso = 'ORIGEM_COM_QUEBRA' THEN
        IF v_quebra_comb IS NULL OR v_quebra_comb <= 0 OR v_quebra_comb > 15 THEN
            RAISE EXCEPTION 'Informe a quebra combinada (maior que 0 e até 15%%).' USING ERRCODE = 'P0001';
        END IF;
        IF coalesce(nullif(p_lote->>'peso_total_kg', '')::numeric, 0) <= 0 THEN
            RAISE EXCEPTION 'Informe o peso de origem para acertar com quebra combinada.' USING ERRCODE = 'P0001';
        END IF;
    ELSE
        v_quebra_comb := NULL;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF nullif(p_nota->>'nota_existente_id', '') IS NOT NULL THEN
            -- "NF já lançada": vincula a nota escolhida, que precisa ser deste fornecedor
            SELECT n.id INTO v_nota_id FROM public.notas_entrada n
             WHERE n.id = (p_nota->>'nota_existente_id')::uuid AND n.tenant_id = p_tenant_id
               AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_lote->>'fornecedor_id', '')::uuid;
            IF v_nota_id IS NULL THEN
                RAISE EXCEPTION 'A nota de entrada escolhida não existe ou não é deste fornecedor.' USING ERRCODE = 'P0001';
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM public.notas_entrada n
                        WHERE n.tenant_id = p_tenant_id
                          AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                          AND n.numero_nota = p_nota->>'numero_nota') THEN
                RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                    USING ERRCODE = 'P0001';
            END IF;
            v_ntipo := upper(nullif(btrim(p_nota->>'tipo_documento'), ''));
            IF v_ntipo IS NOT NULL AND v_ntipo NOT IN ('NFE', 'NOTA_PRODUTOR', 'SEM_NOTA') THEN
                RAISE EXCEPTION 'Tipo de documento inválido.' USING ERRCODE = 'P0001';
            END IF;
            v_nchave := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '[^0-9]', '', 'g'), '');
            IF v_nchave IS NOT NULL AND NOT public.fn_chave_nfe_valida(v_nchave) THEN
                RAISE EXCEPTION 'A chave de acesso da NF-e é inválida (44 dígitos com dígito verificador correto).' USING ERRCODE = 'P0001';
            END IF;
            v_nbruto := coalesce(nullif(p_nota->>'valor_total', '')::numeric, nullif(p_lote->>'valor_total', '')::numeric, 0);
            v_ndesc := least(greatest(coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0), v_nbruto);
            INSERT INTO public.notas_entrada
                (tenant_id, fazenda_id, fornecedor_id, numero_nota, serie, data_emissao, data_entrada,
                 valor_liquido, valor_total, desconto, observacoes, tipo_documento, chave_xml, modelo_fiscal)
            SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, nullif(btrim(r.serie), ''), r.data_emissao,
                   coalesce(r.data_entrada, r.data_emissao), v_nbruto - v_ndesc, v_nbruto, v_ndesc, r.observacoes,
                   v_ntipo, v_nchave, CASE WHEN v_ntipo = 'NFE' THEN '55' END
              FROM jsonb_to_record(p_nota) AS r(
                    fazenda_id uuid, fornecedor_id uuid, numero_nota text, serie text, data_emissao date,
                    data_entrada date, observacoes text)
            RETURNING id INTO v_nota_id;
            v_nota_propria := true;
            INSERT INTO public.notas_entrada_itens
                (tenant_id, nota_id, descricao, quantidade, unidade, embalagem_fator, quantidade_estoque,
                 preco_unitario, desconto, valor_total, custo_unitario_estoque, is_storable)
            VALUES (p_tenant_id, v_nota_id,
                    coalesce((SELECT e.nome FROM public.especies e WHERE e.id = coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id)), 'Bovinos') || ' - ' || v_qtd || ' cab.' || coalesce(' ' || nullif(btrim(p_lote->>'categoria_predominante'), ''), ''),
                    v_qtd, 'CAB', 1, v_qtd, round(v_nbruto / v_qtd, 4), v_ndesc, v_nbruto - v_ndesc,
                    round((v_nbruto - v_ndesc) / v_qtd, 4), false);
        END IF;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id, forma_negociacao, preco_negociado, base_peso, quebra_combinada_pct,
         morte_por_conta, valor_original)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id,
           v_forma, r.preco_negociado, v_base_peso, v_quebra_comb, v_morte_conta, coalesce(r.valor_total, 0)
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date, preco_negociado numeric);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual, created_at,
         data_nascimento, data_nascimento_estimada, castrado, especie_id, aptidao_id)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), 
           -- V-12: quem decide é a situação da compra, não a tela
           CASE WHEN upper(coalesce(nullif(btrim(p_lote->>'status'), ''), 'PENDENTE')) IN ('PENDENTE', 'EM_TRANSITO')
                THEN 'A_CHEGAR' ELSE coalesce(a.status, 'ATIVO') END,
           btrim(a.brinco), a.brinco_eletronico,
           upper(btrim(a.sexo)), a.peso_inicial, a.peso_atual, v_created,
           -- nascimento estimado pela idade média informada na compra (nunca depois da compra)
           CASE WHEN a.data_nascimento IS NOT NULL
                 AND a.data_nascimento <= coalesce(v_data_compra, (now() AT TIME ZONE 'America/Sao_Paulo')::date)
                THEN a.data_nascimento END,
           coalesce(a.data_nascimento IS NOT NULL AND a.data_nascimento_estimada, false),
           coalesce(a.castrado, false) AND upper(btrim(a.sexo)) = 'M' /*lote1-castrado*/,
           -- a espécie da compra; sem ela, a do lote de destino
           coalesce(nullif(p_lote->>'especie_id', ''), v_lt.especie_id, 'bovino'),
           coalesce(nullif(p_lote->>'aptidao_id', ''), v_lt.aptidao_id, 'corte')
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text,
            data_nascimento date, data_nascimento_estimada boolean, castrado boolean);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Pesagem de entrada: uma por animal com peso (dá base ao GMD). Instrução separada da
    -- dos animais para os triggers de pesagens enxergarem as linhas já gravadas.
    INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
    SELECT p_tenant_id, an.fazenda_id, an.id, an.peso_inicial, v_data_ent, 'Pesagem de entrada — compra'
      FROM public.animais an
     WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id
       AND an.deleted_at IS NULL AND an.peso_inicial IS NOT NULL AND an.peso_inicial > 0;
    GET DIAGNOSTICS v_n_pes = ROW_COUNT;

    -- Lote destino: soma custo, quantidade e peso de entrada
    IF v_lote_dest IS NOT NULL THEN
        SELECT greatest(0, coalesce(c.valor_total, 0) - coalesce(c.valor_desconto, 0))
               + CASE WHEN c.frete_por_conta = 'FOB' THEN coalesce(c.valor_frete, 0) ELSE 0 END
               + coalesce(c.comissao_corretor, 0)
          INTO v_custo
          FROM public.lotes_compra c WHERE c.id = v_lote_id;

        SELECT count(*) INTO v_n_exist
          FROM public.animais an
         WHERE an.lote_id = v_lote_dest AND an.tenant_id = p_tenant_id AND an.deleted_at IS NULL
           AND an.lote_compra_id IS DISTINCT FROM v_lote_id
           AND upper(coalesce(an.status, '')) NOT IN
               ('ABATIDO','MORTO','VENDIDO','EXCLUIDO','TRANSFERIDO','DESCARTADO','EXTRAVIADO');

        SELECT count(*) FILTER (WHERE an.peso_inicial > 0),
               coalesce(sum(an.peso_inicial) FILTER (WHERE an.peso_inicial > 0), 0)
          INTO v_n_peso, v_kg_novo
          FROM public.animais an
         WHERE an.tenant_id = p_tenant_id AND an.lote_compra_id = v_lote_id AND an.deleted_at IS NULL;

        v_qtd_antes := greatest(coalesce(v_lt.quantidade_recebida, 0), v_n_exist);
        v_kg_antes  := coalesce(v_lt.peso_entrada, 0) * v_qtd_antes;
        v_qtd_rec   := coalesce(v_lt.quantidade_recebida, 0) + v_n_animais;
        v_custo_tot := coalesce(v_lt.custo_total_aquisicao, 0) + coalesce(v_custo, 0);

        SELECT p.nome INTO v_forn_nome FROM public.parceiros p WHERE p.id = v_forn;
        v_nf_lote   := v_nf;
        v_forn_lote := v_forn_nome;

        UPDATE public.lotes l
           SET custo_total_aquisicao = v_custo_tot,
               quantidade_recebida   = v_qtd_rec,
               custo_por_cabeca      = round(v_custo_tot / nullif(v_qtd_rec, 0), 2),
               peso_entrada          = CASE
                                         WHEN v_n_peso > 0 AND (v_qtd_antes + v_n_peso) > 0
                                           THEN round((v_kg_antes + v_kg_novo) / (v_qtd_antes + v_n_peso), 2)
                                         ELSE l.peso_entrada
                                       END,
               data_inicio           = coalesce(l.data_inicio,
                                                nullif(p_lote->>'data_chegada', '')::date, v_data_compra),
               finalidade            = CASE WHEN nullif(btrim(l.finalidade), '') IS NULL
                                            THEN nullif(btrim(p_lote->>'finalidade'), '')
                                            ELSE l.finalidade END,
               nf_numero             = CASE
                                         WHEN v_nf_lote IS NULL THEN l.nf_numero
                                         WHEN nullif(btrim(l.nf_numero), '') IS NULL THEN v_nf_lote
                                         WHEN position(v_nf_lote IN l.nf_numero) > 0 THEN l.nf_numero
                                         ELSE l.nf_numero || ', ' || v_nf_lote
                                       END,
               fornecedor            = CASE
                                         WHEN v_forn_lote IS NULL THEN l.fornecedor
                                         WHEN nullif(btrim(l.fornecedor), '') IS NULL THEN v_forn_lote
                                         WHEN position(v_forn_lote IN l.fornecedor) > 0 THEN l.fornecedor
                                         ELSE l.fornecedor || ' / ' || v_forn_lote
                                       END
         WHERE l.id = v_lote_dest AND l.tenant_id = p_tenant_id;

        UPDATE public.lotes_compra
           SET lote_destino_id       = v_lote_dest,
               lote_custo_aplicado   = coalesce(v_custo, 0),
               lote_qtd_aplicada     = v_n_animais,
               lote_peso_aplicado_kg = v_kg_novo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- PCT-25c (COM-18 item 5): Funrural/SENAR retido do produtor rural PF. Só retém quando a empresa liga a opção em
    -- Configuração fiscal, é pessoa jurídica (adquirente sub-rogado) e o fornecedor é produtor rural PF que não
    -- foi marcado como "não retém". A base é o valor da compra menos o desconto (o que se deve ao vendedor).
    -- O usuário pode zerar a retenção desta compra informando o motivo. O servidor calcula; o valor enviado pela
    -- tela não é usado. A retenção sai das parcelas do vendedor e vira dois títulos a recolher.
    IF jsonb_array_length(p_contas) > 0 AND v_forn IS NOT NULL THEN
        SELECT c.funrural_animais_retem AS retem, c.funrural_animais_aliq_inss AS inss,
               c.funrural_animais_aliq_senar AS senar, c.funrural_animais_dia_venc AS dia, c.tipo_pessoa
          INTO v_cfg
          FROM public.tenant_config_fiscal c WHERE c.tenant_id = p_tenant_id;
        IF FOUND AND coalesce(v_cfg.retem, false) AND coalesce(v_cfg.tipo_pessoa, '') = 'PJ' THEN
            SELECT p.produtor_rural, p.tipo_pessoa, p.funrural_retem INTO v_pf
              FROM public.parceiros p WHERE p.id = v_forn AND p.tenant_id = p_tenant_id;
            IF coalesce(v_pf.produtor_rural, false) AND coalesce(v_pf.tipo_pessoa, '') = 'PF'
               AND v_pf.funrural_retem IS DISTINCT FROM false THEN
                v_ret_aplica := true;
            END IF;
        END IF;
        IF v_ret_aplica AND coalesce((p_lote->>'funrural_zerar')::boolean, false) THEN
            v_ret_motivo := btrim(coalesce(p_lote->>'funrural_motivo', ''));
            IF length(v_ret_motivo) < 5 THEN
                RAISE EXCEPTION 'FUNRURAL_MOTIVO: informe o motivo (mínimo 5 letras) para não reter o Funrural nesta compra.' USING ERRCODE = 'P0001';
            END IF;
            v_ret_aplica := false;
        ELSE
            v_ret_motivo := NULL;
        END IF;
        IF v_ret_aplica THEN
            v_ret_base := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                                   - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0);
            v_ret_inss := round(v_ret_base * v_cfg.inss / 100, 2);
            v_ret_senar := round(v_ret_base * v_cfg.senar / 100, 2);
            v_ret_total := v_ret_inss + v_ret_senar;
            IF v_ret_total > 0 THEN
                SELECT coalesce(sum(c.valor_total), 0), max(t.o) INTO v_vend_total, v_vend_ult
                  FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o),
                       LATERAL jsonb_to_record(t.e) AS c(fornecedor_id uuid, valor_total numeric, parcela_num int)
                 WHERE c.fornecedor_id = v_forn AND c.parcela_num IS NOT NULL;
                IF v_vend_total <= v_ret_total THEN
                    RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção (R$ %) não cabe nas parcelas do vendedor (R$ %). Zere a retenção desta compra informando o motivo.',
                        v_ret_total, v_vend_total USING ERRCODE = 'P0001';
                END IF;
                FOR v_elem, v_ord IN SELECT t.e, t.o FROM jsonb_array_elements(p_contas) WITH ORDINALITY AS t(e, o) LOOP
                    IF nullif(v_elem->>'fornecedor_id', '')::uuid IS NOT DISTINCT FROM v_forn
                       AND nullif(v_elem->>'parcela_num', '') IS NOT NULL THEN
                        IF v_ord = v_vend_ult THEN
                            v_novo := (v_vend_total - v_ret_total) - v_acum;
                        ELSE
                            v_novo := round((v_elem->>'valor_total')::numeric * (v_vend_total - v_ret_total) / v_vend_total, 2);
                            v_acum := v_acum + v_novo;
                        END IF;
                        IF v_novo <= 0 THEN
                            RAISE EXCEPTION 'FUNRURAL_VALOR: a retenção deixaria uma parcela do vendedor sem valor. Zere a retenção desta compra informando o motivo.' USING ERRCODE = 'P0001';
                        END IF;
                        v_elem := jsonb_set(v_elem, '{valor_total}', to_jsonb(v_novo));
                    END IF;
                    v_novas := v_novas || jsonb_build_array(v_elem);
                END LOOP;
                p_contas := v_novas;
            END IF;
        END IF;
        UPDATE public.lotes_compra
           SET funrural_retido = v_ret_total, funrural_motivo_zerado = v_ret_motivo
         WHERE id = v_lote_id AND tenant_id = p_tenant_id;
    END IF;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    -- CPA-04: o servidor confere o que o navegador calculou (parcelas e custo por animal).
    IF jsonb_array_length(p_contas) > 0 AND lower(coalesce(p_lote->>'forma_pagamento', '')) <> 'troca' THEN
        v_devido := greatest(coalesce(nullif(p_lote->>'valor_total', '')::numeric, 0)
                             - coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0)
                    + CASE WHEN upper(coalesce(p_lote->>'frete_por_conta', '')) = 'FOB'
                           THEN coalesce(nullif(p_lote->>'valor_frete', '')::numeric, 0) ELSE 0 END
                    + coalesce(nullif(p_lote->>'comissao_corretor', '')::numeric, 0);
        SELECT coalesce(sum(c.valor_total), 0) + coalesce(v_ret_total, 0) INTO v_soma
          FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric);
        IF abs(v_soma - v_devido) > 0.05 THEN
            RAISE EXCEPTION 'As parcelas (R$ %) não fecham com o valor da compra (R$ %).', round(v_soma, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
        SELECT coalesce(sum(a.valor_compra), 0), count(*) FILTER (WHERE a.valor_compra IS NOT NULL) INTO v_soma_an, v_n_vc
          FROM jsonb_to_recordset(p_animais) AS a(valor_compra numeric);
        IF v_n_vc = v_qtd AND abs(v_soma_an - v_devido) > 0.05 * v_qtd THEN
            RAISE EXCEPTION 'O custo por animal (soma R$ %) não fecha com o custo da compra (R$ %).', round(v_soma_an, 2), round(v_devido, 2)
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        -- PCT-15 (INT-07/VIVO-03): o título nasce com o lote de destino, a data de emissão (= data da compra), o
        -- documento (NF), o centro de custo e, nas parcelas do vendedor, o número da parcela e o grupo (= a compra).
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
             categoria_id, lote_id, data_emissao, documento, centro_custo, parcela_num, parcela_total, grupo_parcelas)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id,
               -- parcelas do vendedor, frete e comissão são custo de aquisição do gado
               public.fn_categoria_financeira(p_tenant_id, 'Compra de Animais', '#0ea5e9'),
               v_lote_dest, v_data_compra, v_nf, 'bovinocultura',
               c.parcela_num, c.parcela_total,
               CASE WHEN c.parcela_total IS NOT NULL THEN v_lote_id END
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date,
                parcela_num int, parcela_total int);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;

        -- PCT-25c: títulos da retenção (obrigação do comprador com a Receita), no dia configurado do mês seguinte
        IF v_ret_total > 0 THEN
            v_fazenda_ret := nullif(p_lote->>'fazenda_id', '')::uuid;
            v_venc_ret := (date_trunc('month', v_data_compra) + interval '1 month'
                           + make_interval(days => least(greatest(coalesce(v_cfg.dia, 20), 1), 28) - 1))::date;
            INSERT INTO public.contas_pagar
                (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id,
                 categoria_id, lote_id, data_emissao, documento, centro_custo)
            SELECT p_tenant_id, v_fazenda_ret, NULL, t.descricao, t.valor, v_venc_ret, 'PENDENTE', v_lote_id,
                   public.fn_categoria_financeira(p_tenant_id, 'Funrural e SENAR'),
                   v_lote_dest, v_data_compra, v_nf, 'bovinocultura'
              FROM (VALUES
                      ('Funrural INSS/RAT retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher à Receita)', v_ret_inss),
                      ('SENAR retido - compra de gado' || coalesce(' NF ' || v_nf, '') || ' (recolher)', v_ret_senar)
                   ) AS t(descricao, valor)
             WHERE t.valor > 0;
        END IF;
    END IF;

    UPDATE public.lotes_compra SET nota_entrada_propria = v_nota_propria
     WHERE id = v_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'pesagens', v_n_pes,
        'contas', v_n_contas,
        'funrural_retido', v_ret_total,
        'lote_destino_atualizado', v_lote_dest IS NOT NULL
    );
END;
$function$;

-- o aviso vale para búfala
CREATE OR REPLACE FUNCTION public.trg_sanidade_bloqueia_lactante()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_brinco text;
  v_produto text;
BEGIN
  SELECT p.nome INTO v_produto FROM public.produtos p
   WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id AND p.proibido_lactacao;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;
  SELECT m.brinco INTO v_brinco
    FROM public.animais m
   WHERE m.id = NEW.animal_id AND m.tenant_id = NEW.tenant_id
     AND EXISTS (SELECT 1 FROM public.animais c
                  WHERE c.tenant_id = m.tenant_id AND c.mae_id = m.id AND c.deleted_at IS NULL
                    AND upper(c.status) IN ('ATIVO', 'QUARENTENA') AND c.data_desmama IS NULL
                    AND c.data_nascimento > coalesce(NEW.data_aplicacao::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date) - 300);
  IF FOUND THEN
    RAISE EXCEPTION 'O produto "%" não pode ser usado em fêmea em lactação: o animal % está com cria ao pé.', v_produto, coalesce(v_brinco, '—')
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$function$;

-- importar rebanho grava a criação aberta (sem a coluna, bovinos)
CREATE OR REPLACE FUNCTION public.rpc_importar_animais(p_tenant_id uuid, p_fazenda_id uuid, p_linhas jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_n       int;
    v_erros   jsonb;
    v_vagas   jsonb;
    v_imp     int := 0;
    v_id      uuid;
    v_faz     uuid;
    v_cat     text;
    v_recalc  int := 0;
    v_created timestamptz;
    v_pasto   uuid;
    v_ent     date;
    v_mov     date;
    v_sem_pasto int := 0;
    r         record;
    v_esp     text := coalesce(nullif(p_linhas->0->>'especie_id', ''), 'bovino');
    v_apt     text;
    v_matriz  int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para importar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_fazenda_id IS NULL THEN
        RAISE EXCEPTION 'Selecione uma fazenda para importar os animais.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = p_fazenda_id AND f.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para este usuário.' USING ERRCODE = 'P0001';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'Nenhuma linha para importar.' USING ERRCODE = 'P0001';
    END IF;
    v_n := jsonb_array_length(p_linhas);
    IF v_n > 500 THEN
        RAISE EXCEPTION 'Envie no máximo 500 linhas por chamada (recebidas: %).', v_n USING ERRCODE = 'P0001';
    END IF;

    -- uma criação por envio
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_linhas) x WHERE coalesce(nullif(x->>'especie_id', ''), 'bovino') <> v_esp) THEN
        RAISE EXCEPTION 'Importe uma criação de cada vez.' USING ERRCODE = 'P0001';
    END IF;
    v_apt := coalesce(nullif(p_linhas->0->>'aptidao_id', ''), 'corte');
    SELECT CASE WHEN v_esp = 'bovino' THEN public.fn_pecuaria_parametro(p_tenant_id, 'idadeVaca', 6, 120, 36, p_fazenda_id)::int
                ELSE e.matriz_idade_meses END INTO v_matriz
      FROM public.especies e WHERE e.id = v_esp;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Criação desconhecida: %.', v_esp USING ERRCODE = 'P0001';
    END IF;

    -- ── Passo 1: valida tudo sem gravar ────────────────────────────────────────
    WITH l AS (
        SELECT x.*, count(*) OVER (PARTITION BY upper(btrim(x.brinco))) AS repetido
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text)
    ), e AS (
        SELECT l.linha, l.brinco, 'Brinco obrigatório.' AS erro
          FROM l WHERE nullif(btrim(l.brinco), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco muito longo (máximo 40 caracteres).'
          FROM l WHERE length(btrim(l.brinco)) > 40
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL AND l.repetido > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal vivo com este brinco nesta fazenda.'
          FROM l WHERE nullif(btrim(l.brinco), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          /*pct13-brinco*/ AND a.fazenda_id IS NOT DISTINCT FROM p_fazenda_id
                          AND a.status IN ('ATIVO', 'QUARENTENA', 'EM_EMBARQUE', 'EM_TRANSITO', 'A_CHEGAR')
                          AND upper(btrim(a.brinco)) = upper(btrim(l.brinco)))
        UNION ALL
        SELECT l.linha, l.brinco, 'Sexo inválido (use M ou F).'
          FROM l WHERE l.sexo IS NULL OR upper(btrim(l.sexo)) NOT IN ('M', 'F')
        UNION ALL
        SELECT l.linha, l.brinco, 'Raça obrigatória.'
          FROM l WHERE nullif(btrim(l.raca), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de nascimento no futuro.'
          FROM l WHERE l.data_nascimento > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Peso fora da faixa aceita (5 a 1500 kg).'
          FROM l WHERE l.peso_atual IS NOT NULL AND (l.peso_atual < 5 OR l.peso_atual > 1500)
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem no futuro.'
          FROM l WHERE l.data_pesagem > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada no futuro.'
          FROM l WHERE l.data_entrada > v_hoje
        UNION ALL
        SELECT l.linha, l.brinco, 'Data de entrada anterior ao nascimento.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_entrada < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior à data de entrada.'
          FROM l WHERE l.data_entrada IS NOT NULL AND l.data_pesagem IS NOT NULL
           AND l.data_pesagem < l.data_entrada
        UNION ALL
        SELECT l.linha, l.brinco, 'Fêmea não pode ser marcada como castrada.'
          FROM l WHERE upper(btrim(coalesce(l.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE')
           AND upper(btrim(coalesce(l.sexo, ''))) = 'F'
        UNION ALL
        SELECT l.linha, l.brinco, 'Data da pesagem anterior ao nascimento.'
          FROM l WHERE l.data_pesagem IS NOT NULL AND l.data_nascimento IS NOT NULL
           AND l.data_pesagem < l.data_nascimento
        UNION ALL
        SELECT l.linha, l.brinco, 'Valor de compra negativo.'
          FROM l WHERE l.valor_compra < 0
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) deve ter 15 dígitos.'
          FROM l WHERE nullif(btrim(l.brinco_eletronico), '') IS NOT NULL
           AND length(regexp_replace(l.brinco_eletronico, '\D', '', 'g')) <> 15
        UNION ALL
        SELECT l.linha, l.brinco, 'Brinco eletrônico (RFID) repetido neste lote de linhas.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND (SELECT count(*) FROM l l2
                 WHERE regexp_replace(coalesce(l2.brinco_eletronico, ''), '\D', '', 'g')
                     = regexp_replace(l.brinco_eletronico, '\D', '', 'g')) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este brinco eletrônico (RFID) no rebanho.'
          FROM l WHERE length(regexp_replace(coalesce(l.brinco_eletronico, ''), '\D', '', 'g')) = 15
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL
                          AND regexp_replace(coalesce(a.brinco_eletronico, ''), '\D', '', 'g')
                            = regexp_replace(l.brinco_eletronico, '\D', '', 'g'))
        UNION ALL
        SELECT l.linha, l.brinco, 'Lote não encontrado, encerrado ou de outra fazenda.'
          FROM l WHERE l.lote_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.lotes lt
                            WHERE lt.id = l.lote_id AND lt.tenant_id = p_tenant_id AND lt.deleted_at IS NULL
                              AND upper(coalesce(lt.status, 'ATIVO')) IN ('ATIVO', 'PENDENTE')
                              AND (lt.fazenda_id IS NULL OR lt.fazenda_id = p_fazenda_id))
        UNION ALL
        SELECT l.linha, l.brinco, 'Status inválido (use ATIVO ou QUARENTENA).'
          FROM l WHERE nullif(btrim(l.status), '') IS NOT NULL AND upper(btrim(l.status)) NOT IN ('ATIVO', 'QUARENTENA')
        UNION ALL
        SELECT l.linha, l.brinco, 'Número oficial repetido neste lote de linhas.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND (SELECT count(*) FROM l l2 WHERE btrim(l2.id_oficial) = btrim(l.id_oficial)) > 1
        UNION ALL
        SELECT l.linha, l.brinco, 'Já existe um animal com este número oficial no rebanho.'
          FROM l WHERE nullif(btrim(l.id_oficial), '') IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.animais a
                        WHERE a.tenant_id = p_tenant_id AND a.deleted_at IS NULL AND btrim(a.id_oficial) = btrim(l.id_oficial))
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote aceita apenas ' || CASE WHEN upper(lt.sexo_permitido) = 'MACHO' THEN 'machos' ELSE 'fêmeas' END || '.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE upper(coalesce(lt.sexo_permitido, 'MISTO')) IN ('MACHO', 'FEMEA')
           AND upper(left(lt.sexo_permitido, 1)) <> upper(left(btrim(coalesce(l.sexo, '')), 1))
           AND NOT (nullif(btrim(l.mae_brinco), '') IS NOT NULL AND l.data_nascimento IS NOT NULL /*lote2-ao-pe*/
                    AND l.data_nascimento > (now() AT TIME ZONE 'America/Sao_Paulo')::date - interval '8 months')
        UNION ALL
        SELECT l.linha, l.brinco, 'Capacidade do lote excedida (' || lt.capacidade || ' cabeças).'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.capacidade, 0) > 0
           AND (SELECT count(*) FROM public.animais a
                 WHERE a.tenant_id = p_tenant_id AND a.lote_id = lt.id AND a.deleted_at IS NULL
                   AND a.status NOT IN ('ABATIDO', 'MORTO', 'VENDIDO'))
             + (SELECT count(*) FROM l l2 WHERE l2.lote_id = lt.id) > lt.capacidade
        UNION ALL
        SELECT l.linha, l.brinco, 'O lote exige número oficial ou brinco eletrônico.'
          FROM l JOIN public.lotes lt ON lt.id = l.lote_id AND lt.tenant_id = p_tenant_id
         WHERE coalesce(lt.exige_rastreabilidade, false)
           AND nullif(btrim(l.brinco_eletronico), '') IS NULL AND nullif(btrim(l.id_oficial), '') IS NULL
        UNION ALL
        SELECT l.linha, l.brinco, 'Pasto não encontrado ou de outra fazenda.'
          FROM l WHERE l.pasto_id IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM public.pastos ps
                            WHERE ps.id = l.pasto_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                              AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id))
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('linha', e.linha, 'brinco', e.brinco, 'erro', e.erro)
                              ORDER BY e.linha), '[]'::jsonb)
      INTO v_erros
      FROM e;

    IF jsonb_array_length(v_erros) > 0 THEN
        RETURN jsonb_build_object('ok', false, 'importados', 0, 'erros', v_erros);
    END IF;

    -- ── Limite do plano ────────────────────────────────────────────────────────
    v_vagas := public.fn_animais_vagas(p_tenant_id, v_esp);
    IF v_vagas->>'incluida' = 'false' THEN
        RAISE EXCEPTION 'O seu plano não inclui a criação "%". Fale com o suporte.', v_vagas->>'nome' USING ERRCODE = 'P0001';
    END IF;
    IF v_vagas ? 'vagas' AND (v_vagas->>'vagas')::int < v_n THEN
        RETURN jsonb_build_object(
            'ok', false,
            'importados', 0,
            'codigo', 'LIMITE_PLANO',
            'limite', (v_vagas->>'limite')::int,
            'usados', (v_vagas->>'usados')::int,
            'vagas', (v_vagas->>'vagas')::int,
            'erros', '[]'::jsonb
        );
    END IF;

    -- ── Passo 2: grava ─────────────────────────────────────────────────────────
    FOR r IN
        SELECT x.*
          FROM jsonb_to_recordset(p_linhas) AS x(
                linha int, brinco text, brinco_eletronico text, sexo text, raca text,
                data_nascimento date, peso_atual numeric, data_pesagem date, categoria text,
                lote_id uuid, pasto_id uuid, mae_brinco text, pai_brinco text, origem text,
                valor_compra numeric, observacao text, data_entrada date, castrado text,
                nome text, finalidade text, pelagem text, id_oficial text, status text, categoria_fixa boolean, implantacao boolean)
         ORDER BY x.linha
    LOOP
        BEGIN
            v_created := now(); /*pct20-entrada: created_at não é mais falsificado*/
            -- sem pasto na planilha o animal vai para o pasto do lote, se ele puder receber animais
            v_pasto := r.pasto_id;
            IF v_pasto IS NULL AND r.lote_id IS NOT NULL THEN
                SELECT ps.id INTO v_pasto
                  FROM public.lotes lt JOIN public.pastos ps ON ps.id = lt.pasto_id
                 WHERE lt.id = r.lote_id AND lt.tenant_id = p_tenant_id AND ps.tenant_id = p_tenant_id AND ps.deleted_at IS NULL
                   AND (ps.fazenda_id IS NULL OR ps.fazenda_id = p_fazenda_id)
                   AND ps.status IS DISTINCT FROM 'em_reforma'
                   AND coalesce(public.pasto_carencia_fim(ps.data_ultima_fertilizacao, ps.carencia_ate,
                            coalesce(ps.adubacao_carencia_dias, public.fn_carencia_adubacao_dias(ps.tenant_id))), v_hoje) <= v_hoje;
                IF v_pasto IS NULL AND EXISTS (SELECT 1 FROM public.lotes lt WHERE lt.id = r.lote_id AND lt.pasto_id IS NOT NULL) THEN
                    v_sem_pasto := v_sem_pasto + 1;
                END IF;
            END IF;

            INSERT INTO public.animais
                (tenant_id, fazenda_id, lote_id, pasto_id, brinco, brinco_eletronico, sexo, raca,
                 data_nascimento, peso_inicial, peso_atual, categoria, categoria_manual,
                 mae_brinco, pai_brinco, origem, valor_compra, observacao, status,
                 especie_id, aptidao_id, created_at, data_entrada, castrado,
                 nome, finalidade, pelagem, id_oficial, implantacao, implantacao_em)
            VALUES
                (p_tenant_id, p_fazenda_id, r.lote_id, v_pasto, btrim(r.brinco),
                 nullif(btrim(r.brinco_eletronico), ''), upper(btrim(r.sexo)), btrim(r.raca),
                 r.data_nascimento, r.peso_atual, r.peso_atual,
                 nullif(btrim(r.categoria), ''),
                 nullif(btrim(r.categoria), '') IS NOT NULL
                 AND (coalesce(r.categoria_fixa, false)
                      OR NOT public.fn_categoria_calculavel(v_esp, r.categoria)
                      OR (btrim(r.categoria) IN (SELECT ec.nome FROM public.especies_categorias ec WHERE ec.especie_id = v_esp AND ec.papel IN ('reprodutor', 'matriz'))
                          AND (r.data_nascimento IS NULL OR r.data_nascimento < (v_hoje - interval '12 months')::date))
                      OR (btrim(r.categoria) IN (SELECT ec.nome FROM public.especies_categorias ec WHERE ec.especie_id = v_esp AND ec.papel = 'jovem_femea')
                          AND r.data_nascimento < (v_hoje - make_interval(months => v_matriz))::date)),
                 nullif(btrim(r.mae_brinco), ''), nullif(btrim(r.pai_brinco), ''),
                 CASE
                   WHEN upper(coalesce(r.origem, '')) ~ '^(COMPRA|COMPRADO)' THEN 'Comprado'
                   WHEN upper(coalesce(r.origem, '')) ~ '^(NASC|CRIA)' THEN 'Nascido'
                   WHEN upper(coalesce(r.origem, '')) ~ '^DOA' THEN 'Doação'
                   ELSE 'Outro'
                 END, r.valor_compra,
                 nullif(btrim(r.observacao), ''), coalesce(nullif(upper(btrim(r.status)), ''), 'ATIVO'), v_esp, v_apt, v_created,
                 coalesce(r.data_entrada,
                          CASE WHEN upper(coalesce(r.origem, '')) LIKE 'NASC%' THEN r.data_nascimento END,
                          r.data_pesagem, v_hoje),
                 upper(btrim(coalesce(r.castrado, ''))) IN ('S', 'SIM', '1', 'TRUE'),
                 nullif(btrim(r.nome), ''), nullif(btrim(r.finalidade), ''), nullif(btrim(r.pelagem), ''),
                 nullif(btrim(r.id_oficial), ''), coalesce(r.implantacao, false), CASE WHEN r.implantacao THEN v_hoje END)
            RETURNING id, fazenda_id, categoria, data_entrada INTO v_id, v_faz, v_cat, v_ent;
            IF nullif(btrim(r.categoria), '') IS NOT NULL AND v_cat IS DISTINCT FROM btrim(r.categoria) THEN
                v_recalc := v_recalc + 1;
            END IF;

            -- Histórico de movimentação e ocupação do pasto (antes a importação não deixava rastro)
            IF r.lote_id IS NOT NULL THEN
                -- no lote desde a entrada na fazenda (ou desde a abertura do lote, se ele é mais novo que o animal)
                SELECT least(v_hoje, greatest(v_ent, lt.data_inicio)) INTO v_mov FROM public.lotes lt WHERE lt.id = r.lote_id;
                INSERT INTO public.historico_movimentacao_animal
                    (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao,
                     motivo, requer_gta, gta_confirmada, user_id, fazenda_origem_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, r.lote_id,
                        CASE WHEN coalesce(v_mov, v_hoje) >= v_hoje THEN now() ELSE (v_mov + time '12:00') AT TIME ZONE 'America/Sao_Paulo' END,
                        'Importação de rebanho',
                        false, false, auth.uid(), NULL);
            END IF;
            IF v_pasto IS NOT NULL THEN
                INSERT INTO public.pasto_movimentacoes
                    (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_entrada, motivo, user_id)
                VALUES (p_tenant_id, v_faz, v_id, NULL, v_pasto, v_hoje, 'Importação de rebanho', auth.uid());
            END IF;

            IF r.peso_atual IS NOT NULL THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, tipo, observacao)
                VALUES (p_tenant_id, v_faz, v_id, r.peso_atual, coalesce(r.data_pesagem, v_hoje), 'ENTRADA',
                        'Pesagem inicial — importação de rebanho');
            END IF;

            v_imp := v_imp + 1;
        EXCEPTION WHEN OTHERS THEN
            RAISE EXCEPTION 'Linha % (brinco %): %', r.linha, r.brinco, SQLERRM USING ERRCODE = 'P0001';
        END;
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'importados', v_imp, 'categorias_ajustadas', v_recalc, 'sem_pasto_do_lote', v_sem_pasto, 'erros', '[]'::jsonb);
END;
$function$;

notify pgrst, 'reload schema';
