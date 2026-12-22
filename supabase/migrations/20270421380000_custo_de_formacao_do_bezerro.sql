-- Bezerro nascido na fazenda passa a carregar um custo de formação configurável por fazenda.
-- Parâmetro vazio = comportamento atual (zero). Parte da definição viva de 2026-12-21.
-- Também reconhece a origem "Nascimento na fazenda", gravada pela tela de cadastro.
CREATE OR REPLACE FUNCTION public.custo_animais_resumo(p_tenant_id uuid, p_animal_ids uuid[] DEFAULT NULL::uuid[], p_lote_id uuid DEFAULT NULL::uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(animal_id uuid, aquisicao numeric, nutricao numeric, sanidade numeric, reproducao numeric, estoque numeric, maquinario numeric, frete numeric, despesas numeric, total numeric, status text, lote_id uuid, e_perda boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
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
                     AND (COALESCE(a.data_desmama, a.data_nascimento + v_desmama) <= current_date
                          OR upper(coalesce(a.status, '')) IN ('VENDIDO', 'ABATIDO'))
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
               sum(l.valor) FILTER (WHERE l.componente = 'ESTOQUE') AS es,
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
