-- PCT-24 (pedido do PCT-15): os títulos gerados por nota de entrada passam a gravar data de emissão,
-- documento (número/série da nota), parcela (n de total) e grupo de parcelas, como compra de animais e romaneio.
--  * terceiro: já era o fornecedor_id do título (retenções do Funrural vão à Receita e ficam sem fornecedor).
--  * lote_id: insumo não pertence a lote de animais, então não é preenchido.
-- Mesma assinatura da função viva; é chamada por rpc_registrar_nota_entrada (parcelas do fornecedor e retenções).
CREATE OR REPLACE FUNCTION public.fn_nota_entrada_gerar_titulo(p_tenant_id uuid, p_nota_id uuid, p_fazenda_id uuid, p_fornecedor_id uuid, p_descricao text, p_valor numeric, p_vencimento date, p_metodo text, p_centro_custo text, p_tipo_retencao text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_nota record;
  v_doc text;
  v_num integer := 1;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;
  select numero_nota, serie, data_emissao, data_entrada into v_nota
    from notas_entrada where id = p_nota_id and tenant_id = p_tenant_id;
  if not found then
    raise exception 'Nota de entrada não encontrada nesta empresa.';
  end if;
  v_doc := nullif(btrim(coalesce(v_nota.numero_nota, '')), '');
  if v_doc is not null and nullif(btrim(coalesce(v_nota.serie, '')), '') is not null then
    v_doc := v_doc || '/' || btrim(v_nota.serie);
  end if;

  -- Parcelas do fornecedor numeram em sequência (1 de n); cada retenção é um título único (1 de 1).
  if p_tipo_retencao is null then
    select count(*) + 1 into v_num from contas_pagar
     where nota_entrada_id = p_nota_id and tenant_id = p_tenant_id and tipo_retencao is null;
  end if;

  insert into contas_pagar (
    tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento,
    status, metodo_pagamento, nota_entrada_id, centro_custo, tipo_retencao,
    data_emissao, documento, parcela_num, parcela_total, grupo_parcelas
  ) values (
    p_tenant_id, p_fazenda_id, p_fornecedor_id, p_descricao, p_valor, p_vencimento,
    'PENDENTE', p_metodo, p_nota_id, p_centro_custo, p_tipo_retencao,
    coalesce(v_nota.data_emissao, v_nota.data_entrada), v_doc, v_num,
    case when p_tipo_retencao is null then v_num else 1 end,
    case when p_tipo_retencao is null then p_nota_id end
  );

  -- O total de parcelas só se conhece ao lançar a última: atualiza as irmãs.
  if p_tipo_retencao is null then
    update contas_pagar set parcela_total = v_num
     where nota_entrada_id = p_nota_id and tenant_id = p_tenant_id and tipo_retencao is null;
  end if;
end;
$function$;
