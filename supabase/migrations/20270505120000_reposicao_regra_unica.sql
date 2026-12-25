-- Lote 15 (G11): a reposição usa a mesma regra do painel do estoque.
-- 1. Mínimo definido só na fazenda entra na solicitação automática (antes só o mínimo do cadastro do produto).
-- 2. Saldo sem depósito de terceiros nem depósito excluído.
-- 3. Pedido cancelado é 'cancelled' nos dados: a solicitação volta a contar quando o pedido é cancelado ou recusado,
--    e só deixa de contar para o produto que está mesmo no pedido.
-- 4. O que está a caminho é somado na unidade do estoque (quantidade x fator da embalagem) e inclui pedido em aprovação.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_reposicao_item(uuid,uuid,uuid)', '36f58f73ff04f4474c343da0cb122113'),
    ('public.gerar_solicitacao_reposicao(uuid,uuid)', 'e83bc3016aba4782949a3937db968bfa')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)
 RETURNS TABLE(saldo numeric, gatilho numeric, alvo numeric, em_aberto numeric, falta numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_min numeric; v_max numeric; v_pp numeric; v_lote numeric;
    v_saldo numeric; v_aberto numeric; v_falta numeric;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    SELECT COALESCE(pf.estoque_minimo, p.estoque_minimo, 0),
           COALESCE(pf.estoque_maximo, p.estoque_maximo),
           COALESCE(pf.ponto_pedido, p.ponto_pedido), p.lote_compra
      INTO v_min, v_max, v_pp, v_lote
      FROM produtos p
      LEFT JOIN produto_parametros_fazenda pf
             ON pf.produto_id = p.id AND pf.fazenda_id = p_fazenda_id AND pf.tenant_id = p.tenant_id
     WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id;
    IF NOT FOUND THEN RETURN; END IF;

    SELECT COALESCE(sum(s.quantidade), 0) INTO v_saldo
      FROM saldos_estoque s JOIN depositos d ON d.id = s.deposito_id
     WHERE s.tenant_id = p_tenant_id AND s.produto_id = p_produto_id AND d.fazenda_id = p_fazenda_id
       AND d.deleted_at IS NULL AND NOT d.de_terceiros;   -- mesma conta do painel do estoque

    -- Tudo na unidade do estoque: item comprado por embalagem vale quantidade x fator.
    SELECT COALESCE(sum(q), 0) INTO v_aberto FROM (
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0)
               * COALESCE(NULLIF(NULLIF(e->>'embalagem_fator', '')::numeric, 0), 1) AS q
          FROM solicitacoes_compra sc, jsonb_array_elements(COALESCE(sc.itens, '[]'::jsonb)) e
         WHERE sc.tenant_id = p_tenant_id AND sc.fazenda_id = p_fazenda_id
           AND sc.status IN ('pending', 'approved')
           AND e->>'produto_id' = p_produto_id::text
           AND NOT EXISTS (SELECT 1 FROM pedidos_compra pc
                            WHERE pc.solicitacao_id = sc.id AND COALESCE(pc.status, '') NOT IN ('cancelled', 'canceled', 'rejected')
                              AND COALESCE(pc.itens, '[]'::jsonb) @> jsonb_build_array(jsonb_build_object('produto_id', p_produto_id::text)))
        UNION ALL
        -- Pedido em aprovação, liberado ou parcial: conta só o que AINDA falta chegar (pedido menos o já recebido em notas
        -- vinculadas, em unidade-base, como a tela de nota de entrada calcula).
        SELECT GREATEST(
                 COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0)
                   * COALESCE(NULLIF(NULLIF(e->>'embalagem_fator', '')::numeric, 0), 1)
                 - COALESCE((SELECT sum(COALESCE(ni.quantidade_estoque, ni.quantidade * COALESCE(ni.embalagem_fator, 1)))
                               FROM notas_entrada_itens ni JOIN notas_entrada n ON n.id = ni.nota_id
                              WHERE n.pedido_id = pc.id AND ni.produto_id = p_produto_id
                                AND ni.tenant_id = p_tenant_id), 0),
                 0)
          FROM pedidos_compra pc, jsonb_array_elements(COALESCE(pc.itens, '[]'::jsonb)) e
         WHERE pc.tenant_id = p_tenant_id AND pc.fazenda_id = p_fazenda_id
           AND pc.status IN ('ordered', 'partial', 'pending_approval')
           AND e->>'produto_id' = p_produto_id::text
    ) x;

    -- O mínimo vale como piso: item que o painel mostra abaixo do mínimo sempre pode ser reposto.
    gatilho := GREATEST(COALESCE(v_pp, 0), v_min);
    alvo := GREATEST(COALESCE(v_max, 2 * v_min), gatilho);
    v_falta := alvo - v_saldo - v_aberto;
    IF v_lote IS NOT NULL AND v_lote > 0 AND v_falta > 0 THEN
        v_falta := ceil(v_falta / v_lote) * v_lote;
    END IF;

    saldo := v_saldo;
    em_aberto := v_aberto;
    falta := GREATEST(v_falta, 0);
    RETURN NEXT;
END;
$function$;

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
       -- só quem tem mínimo ou ponto de pedido, no produto ou nesta fazenda
       and (coalesce(p.estoque_minimo, 0) > 0 or coalesce(p.ponto_pedido, 0) > 0
            or exists (select 1 from produto_parametros_fazenda pf
                        where pf.tenant_id = p.tenant_id and pf.produto_id = p.id and pf.fazenda_id = p_fazenda_id
                          and (coalesce(pf.estoque_minimo, 0) > 0 or coalesce(pf.ponto_pedido, 0) > 0)))
     order by p.nome
  loop
    select * into v_r from public.fn_reposicao_item(p_tenant_id, p_fazenda_id, v_p.id);
    -- gatilho > 0: tem mínimo ou ponto de pedido, do produto ou só desta fazenda
    if v_r.gatilho > 0 and v_r.saldo <= v_r.gatilho and v_r.falta > 0 then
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
