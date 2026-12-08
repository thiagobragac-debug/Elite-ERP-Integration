-- Recebimento parcial: compara pedido x notas em UNIDADE-BASE (kg, un...), não na unidade digitada.
--
-- Antes fn_pedido_recalcula_status somava `quantidade` bruta. Pedido de "10 sacos de 25 kg" e nota
-- recebida em "250 kg" (ou em 10 sacos + 100 kg) davam resultado errado: 250 >= 10 marcava o
-- pedido como recebido mesmo faltando mercadoria. Agora o pedido vale quantidade x fator da
-- embalagem e a nota vale quantidade_estoque (já multiplicada pelo fator).

create or replace function public.fn_pedido_recalcula_status(p_tenant uuid, p_pedido uuid)
returns text
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_ped record;
  v_novo text;
  r record;
  v_rec numeric;
begin
  select status, itens into v_ped
    from pedidos_compra where id = p_pedido and tenant_id = p_tenant for update;
  if not found or v_ped.status not in ('ordered', 'partial', 'received') then
    return null;
  end if;

  if not exists (select 1 from notas_entrada where pedido_id = p_pedido and tenant_id = p_tenant) then
    v_novo := 'ordered';
  else
    v_novo := 'received';
    -- Pedido sem itens gravados (antigo): qualquer nota o dá por recebido.
    if jsonb_typeof(v_ped.itens) = 'array' and jsonb_array_length(v_ped.itens) > 0 then
      for r in
        select (e->>'produto_id')::uuid as pid,
               sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0)
                   * greatest(coalesce(nullif(e->>'embalagem_fator', '')::numeric, 1), 0.000001)) as qtd_base
          from jsonb_array_elements(v_ped.itens) e
         where nullif(e->>'produto_id', '') is not null
         group by 1
      loop
        select coalesce(sum(coalesce(i.quantidade_estoque, i.quantidade * coalesce(i.embalagem_fator, 1))), 0)
          into v_rec
          from notas_entrada_itens i
          join notas_entrada n on n.id = i.nota_id
         where n.pedido_id = p_pedido and n.tenant_id = p_tenant and i.produto_id = r.pid;
        if v_rec + 0.0001 < r.qtd_base then
          v_novo := 'partial';
        end if;
      end loop;
    end if;
  end if;

  update pedidos_compra set status = v_novo
   where id = p_pedido and tenant_id = p_tenant and status is distinct from v_novo;
  return v_novo;
end;
$$;
