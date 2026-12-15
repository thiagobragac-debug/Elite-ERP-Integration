-- PCT-24 (EST-08, EST-11): reposição até o estoque máximo (saldo da FAZENDA, descontando o que já foi pedido)
-- e listagem de insumos com filtros no servidor.
-- Parte das definições VIVAS de generate_auto_purchase_request e gerar_solicitacao_compra_lote.

-- Situação de reposição de um produto numa fazenda.
CREATE OR REPLACE FUNCTION public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)
 RETURNS TABLE (saldo numeric, gatilho numeric, alvo numeric, em_aberto numeric, falta numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_min numeric; v_max numeric; v_pp numeric; v_lote numeric;
    v_saldo numeric; v_aberto numeric; v_falta numeric;
BEGIN
    SELECT COALESCE(p.estoque_minimo, 0), p.estoque_maximo, p.ponto_pedido, p.lote_compra
      INTO v_min, v_max, v_pp, v_lote
      FROM produtos p WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id;
    IF NOT FOUND THEN RETURN; END IF;

    SELECT COALESCE(sum(s.quantidade), 0) INTO v_saldo
      FROM saldos_estoque s JOIN depositos d ON d.id = s.deposito_id
     WHERE s.tenant_id = p_tenant_id AND s.produto_id = p_produto_id AND d.fazenda_id = p_fazenda_id;

    -- Já pedido e ainda não recebido: solicitações abertas (sem pedido gerado) + pedidos em andamento.
    SELECT COALESCE(sum(q), 0) INTO v_aberto FROM (
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0) AS q
          FROM solicitacoes_compra sc, jsonb_array_elements(COALESCE(sc.itens, '[]'::jsonb)) e
         WHERE sc.tenant_id = p_tenant_id AND sc.fazenda_id = p_fazenda_id
           AND sc.status IN ('pending', 'approved')
           AND e->>'produto_id' = p_produto_id::text
           AND NOT EXISTS (SELECT 1 FROM pedidos_compra pc
                            WHERE pc.solicitacao_id = sc.id AND pc.status <> 'canceled')
        UNION ALL
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0)
          FROM pedidos_compra pc, jsonb_array_elements(COALESCE(pc.itens, '[]'::jsonb)) e
         WHERE pc.tenant_id = p_tenant_id AND pc.fazenda_id = p_fazenda_id
           AND pc.status = 'ordered'
           AND e->>'produto_id' = p_produto_id::text
    ) x;

    v_falta := COALESCE(v_max, 2 * v_min) - v_saldo - v_aberto;
    IF v_lote IS NOT NULL AND v_lote > 0 AND v_falta > 0 THEN
        v_falta := ceil(v_falta / v_lote) * v_lote;
    END IF;

    saldo := v_saldo;
    gatilho := COALESCE(NULLIF(v_pp, 0), v_min);
    alvo := COALESCE(v_max, 2 * v_min);
    em_aberto := v_aberto;
    falta := GREATEST(v_falta, 0);
    RETURN NEXT;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_reposicao_item(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_reposicao_item(uuid, uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.generate_auto_purchase_request(p_produto_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_produto record;
  v_r record;
  v_total numeric;
  v_id uuid;
begin /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

  -- Função DEFINER: o tenant vem do chamador, então a permissão é conferida aqui.
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (
      p_tenant_id = auth_helpers.get_auth_tenant()
      and (fn_pode_modulo('logistica', 'write') or fn_pode_modulo('compras_pedidos', 'write'))
    )
  ) then
    raise exception 'Acesso negado: sem permissão para solicitar compra nesta empresa.'
      using errcode = '42501';
  end if;

  if not exists (select 1 from public.fazendas where id = p_fazenda_id and tenant_id = p_tenant_id) then
    raise exception 'Fazenda não encontrada para esta empresa.';
  end if;

  select p.id, p.nome,
         coalesce(nullif(p.unidade, ''), nullif(p.unidade_medida, ''), 'UN') as unidade,
         coalesce(p.estoque_minimo, 0) as estoque_minimo,
         coalesce(nullif(p.custo_medio, 0), nullif(p.custo_ultima_compra, 0), nullif(p.custo_padrao, 0), 0) as custo,
         p.tipo, p.is_storable
    into v_produto
    from public.produtos p
   where p.id = p_produto_id and p.tenant_id = p_tenant_id and p.deleted_at is null;
  if not found then
    raise exception 'Produto não encontrado nesta empresa.';
  end if;

  select * into v_r from public.fn_reposicao_item(p_tenant_id, p_fazenda_id, p_produto_id);
  if coalesce(v_r.gatilho, 0) <= 0 then
    raise exception 'Defina o estoque mínimo de "%" antes de pedir a reposição.', v_produto.nome;
  end if;
  if v_r.saldo > v_r.gatilho then
    raise exception 'O estoque desta fazenda (% %) está acima do ponto de reposição (% %). Não é necessário repor.',
      v_r.saldo, v_produto.unidade, v_r.gatilho, v_produto.unidade;
  end if;
  if v_r.falta <= 0 then
    raise exception 'Já há reposição de "%" a caminho (% % em solicitações ou pedidos abertos).',
      v_produto.nome, v_r.em_aberto, v_produto.unidade;
  end if;

  v_total := round(v_r.falta * v_produto.custo, 2);

  insert into public.solicitacoes_compra (
    titulo, departamento, prioridade, valor_estimado, descricao, status, solicitante,
    fazenda_id, tenant_id, itens
  ) values (
    'Reposição de Insumo: ' || v_produto.nome, 'Estoque', 'high', v_total,
    'Reposição pedida pelo Estoque até o estoque máximo. Saldo da fazenda: ' || v_r.saldo || ' ' || v_produto.unidade
      || ' | Ponto de reposição: ' || v_r.gatilho || ' | Alvo: ' || v_r.alvo
      || case when v_r.em_aberto > 0 then ' | Já pedido: ' || v_r.em_aberto else '' end || '.'
      || case when v_produto.custo = 0 then ' Produto ainda sem custo registrado: valor estimado a definir na cotação.' else '' end,
    'pending', 'Estoque (reposição automática)', p_fazenda_id, p_tenant_id,
    jsonb_build_array(jsonb_build_object(
      'produto_id', p_produto_id::text, 'nome', v_produto.nome, 'quantidade', v_r.falta,
      'unidade', v_produto.unidade, 'preco_unitario', v_produto.custo, 'total', v_total,
      'tipo', v_produto.tipo, 'is_storable', v_produto.is_storable
    ))
  )
  returning id into v_id;

  return v_id;
end;
$function$;

-- Uma única solicitação com todos os itens abaixo do ponto de reposição da fazenda (botão do Painel).
CREATE OR REPLACE FUNCTION public.gerar_solicitacao_reposicao(p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_p record;
  v_r record;
  v_itens jsonb := '[]'::jsonb;
  v_total numeric := 0;
  v_custo numeric;
  v_unid text;
  v_id uuid;
begin
  PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant()
        and (fn_pode_modulo('logistica', 'write') or fn_pode_modulo('compras_pedidos', 'write')))
  ) then
    raise exception 'Acesso negado: sem permissão para solicitar compra nesta empresa.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.fazendas where id = p_fazenda_id and tenant_id = p_tenant_id) then
    raise exception 'Fazenda não encontrada para esta empresa.';
  end if;

  for v_p in
    select p.id, p.nome, p.tipo, p.is_storable,
           coalesce(nullif(p.unidade, ''), nullif(p.unidade_medida, ''), 'UN') as unidade,
           coalesce(nullif(p.custo_medio, 0), nullif(p.custo_ultima_compra, 0), nullif(p.custo_padrao, 0), 0) as custo
      from public.produtos p
     where p.tenant_id = p_tenant_id and p.deleted_at is null
       and coalesce(p.is_active, true) and p.tipo = 'produto' and coalesce(p.is_storable, true)
       and coalesce(p.estoque_minimo, 0) > 0
     order by p.nome
  loop
    select * into v_r from public.fn_reposicao_item(p_tenant_id, p_fazenda_id, v_p.id);
    if v_r.saldo <= v_r.gatilho and v_r.falta > 0 then
      v_itens := v_itens || jsonb_build_array(jsonb_build_object(
        'produto_id', v_p.id::text, 'nome', v_p.nome, 'quantidade', v_r.falta, 'unidade', v_p.unidade,
        'preco_unitario', v_p.custo, 'total', round(v_r.falta * v_p.custo, 2),
        'tipo', v_p.tipo, 'is_storable', v_p.is_storable));
      v_total := v_total + round(v_r.falta * v_p.custo, 2);
    end if;
  end loop;

  if jsonb_array_length(v_itens) = 0 then
    raise exception 'Nenhum item desta fazenda precisa de reposição agora (ou já há compra a caminho).';
  end if;

  insert into public.solicitacoes_compra (
    titulo, departamento, prioridade, valor_estimado, descricao, status, solicitante, fazenda_id, tenant_id, itens
  ) values (
    'Reposição de estoque (' || jsonb_array_length(v_itens) || ' itens)', 'Estoque', 'high', v_total,
    'Reposição pedida pelo Estoque: itens abaixo do ponto de reposição, até o estoque máximo de cada um.',
    'pending', 'Estoque (reposição automática)', p_fazenda_id, p_tenant_id, v_itens
  ) returning id into v_id;
  return v_id;
end;
$function$;
REVOKE ALL ON FUNCTION public.gerar_solicitacao_reposicao(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gerar_solicitacao_reposicao(uuid, uuid) TO authenticated;

-- Situação de reposição para a lista (botão "solicitar compra" vem do banco, não do navegador).
CREATE OR REPLACE FUNCTION public.reposicao_status(p_tenant_id uuid, p_fazenda_id uuid, p_produto_ids uuid[])
 RETURNS TABLE (produto_id uuid, saldo numeric, gatilho numeric, em_aberto numeric, falta numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_id uuid; v_r record;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF p_fazenda_id IS NULL THEN RETURN; END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    FOREACH v_id IN ARRAY COALESCE(p_produto_ids, ARRAY[]::uuid[]) LOOP
        SELECT * INTO v_r FROM public.fn_reposicao_item(p_tenant_id, p_fazenda_id, v_id);
        IF FOUND THEN
            produto_id := v_id; saldo := v_r.saldo; gatilho := v_r.gatilho;
            em_aberto := v_r.em_aberto; falta := v_r.falta;
            RETURN NEXT;
        END IF;
    END LOOP;
END;
$function$;
REVOKE ALL ON FUNCTION public.reposicao_status(uuid, uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reposicao_status(uuid, uuid, uuid[]) TO authenticated;

-- Função que só devolvia "sucesso" sem inserir nada.
DROP FUNCTION IF EXISTS public.gerar_solicitacao_compra_lote(uuid, uuid[], uuid);

-- EST-08: listagem com todos os filtros no servidor (saldo da fazenda calculado em saldos_estoque × depósitos).
CREATE OR REPLACE FUNCTION public.listar_insumos(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL, p_busca text DEFAULT NULL, p_tipo text DEFAULT 'all',
    p_categorias text[] DEFAULT NULL, p_status text DEFAULT 'all',
    p_saldo_min numeric DEFAULT NULL, p_saldo_max numeric DEFAULT NULL,
    p_custo_min numeric DEFAULT NULL, p_custo_max numeric DEFAULT NULL,
    p_limite integer DEFAULT 12, p_deslocamento integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_busca text := NULLIF(btrim(COALESCE(p_busca, '')), '');
    v_res jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    WITH base AS (
        SELECT p.*, c.nome AS categoria_nome,
               CASE WHEN p_fazenda_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT sum(s.quantidade) FROM saldos_estoque s
                                     JOIN depositos d ON d.id = s.deposito_id
                                    WHERE s.tenant_id = p.tenant_id AND s.produto_id = p.id
                                      AND d.fazenda_id = p_fazenda_id), 0) END AS saldo
          FROM produtos p
          LEFT JOIN categorias_sistema c ON c.id = p.categoria_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_tipo IS NULL OR p_tipo = 'all' OR p.tipo = p_tipo)
           AND (v_busca IS NULL OR p.nome ILIKE '%' || v_busca || '%' OR p.ean ILIKE '%' || v_busca || '%'
                OR p.marca ILIKE '%' || v_busca || '%')
           AND (p_categorias IS NULL OR cardinality(p_categorias) = 0 OR c.nome = ANY (p_categorias))
           AND (p_custo_min IS NULL OR COALESCE(p.custo_medio, 0) >= p_custo_min)
           AND (p_custo_max IS NULL OR COALESCE(p.custo_medio, 0) <= p_custo_max)
    ), filtrada AS (
        SELECT * FROM base b
         WHERE (p_saldo_min IS NULL OR b.saldo >= p_saldo_min)
           AND (p_saldo_max IS NULL OR b.saldo <= p_saldo_max)
           AND (p_status IS NULL OR p_status = 'all'
                OR (p_status = 'critico' AND b.tipo <> 'servico' AND b.saldo <= COALESCE(b.estoque_minimo, 0))
                OR (p_status = 'normal'  AND b.tipo <> 'servico' AND b.saldo >  COALESCE(b.estoque_minimo, 0)))
    )
    SELECT jsonb_build_object(
        'total', (SELECT count(*) FROM filtrada),
        'rows', COALESCE((SELECT jsonb_agg(to_jsonb(x)) FROM (
                    SELECT f.id, f.nome, f.categoria_id, f.categoria_nome AS categoria, f.unidade,
                           f.saldo AS estoque_atual, f.estoque_atual AS estoque_total_empresa,
                           f.estoque_minimo, f.estoque_maximo, f.ponto_pedido, f.lote_compra, f.prazo_reposicao_dias,
                           f.custo_medio, f.is_purchasable, f.is_sellable, f.is_storable, f.is_active, f.descricao, f.ean, f.ncm,
                           f.marca, f.localizacao, f.tipo, f.controla_lote, f.codigo_servico_lc116,
                           f.codigo_tributacao_nacional, f.cnae_associado
                      FROM filtrada f ORDER BY f.nome
                     LIMIT GREATEST(COALESCE(p_limite, 12), 1) OFFSET GREATEST(COALESCE(p_deslocamento, 0), 0)) x), '[]'::jsonb))
      INTO v_res;
    RETURN v_res;
END;
$function$;
REVOKE ALL ON FUNCTION public.listar_insumos(uuid, uuid, text, text, text[], text, numeric, numeric, numeric, numeric, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.listar_insumos(uuid, uuid, text, text, text[], text, numeric, numeric, numeric, numeric, integer, integer) TO authenticated;
