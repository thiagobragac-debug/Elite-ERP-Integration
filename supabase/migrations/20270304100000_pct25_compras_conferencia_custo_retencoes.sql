-- PCT-25 (Compras): COM-03, COM-05, COM-06, COM-16, COM-17, COM-18.
-- Recria rpc_registrar_nota_entrada a partir da definição VIVA (com as guardas do PCT-05/06/16/24).
-- Funções novas: fn_conferir_nota_pedido, fn_divergencias_texto, rpc_conferir_nota_pedido, fn_solicitacao_atendida.
-- Para outros pacotes: quem recriar rpc_registrar_nota_entrada depois desta precisa partir desta definição.

-- COM-03: cotação de vários itens = um mapa por item, ligados por grupo_id
ALTER TABLE public.mapas_cotacao ADD COLUMN IF NOT EXISTS grupo_id uuid;
ALTER TABLE public.mapas_cotacao ADD COLUMN IF NOT EXISTS solicitacao_item_idx integer;
CREATE INDEX IF NOT EXISTS idx_mapas_cotacao_grupo ON public.mapas_cotacao (tenant_id, grupo_id) WHERE grupo_id IS NOT NULL;

-- COM-05: divergências aceitas ficam na nota
ALTER TABLE public.notas_entrada ADD COLUMN IF NOT EXISTS divergencias jsonb;
ALTER TABLE public.notas_entrada ADD COLUMN IF NOT EXISTS divergencia_aceita_por uuid;

-- COM-06: empresa que credita IPI/ICMS-ST não os soma ao custo
ALTER TABLE public.tenant_config_fiscal ADD COLUMN IF NOT EXISTS credita_ipi_st_compras boolean NOT NULL DEFAULT false;

-- COM-16: de-para guarda a unidade do fornecedor e a embalagem; chave de acesso única por empresa
ALTER TABLE public.produto_fornecedor_de_para ADD COLUMN IF NOT EXISTS unidade_fornecedor text;
ALTER TABLE public.produto_fornecedor_de_para ADD COLUMN IF NOT EXISTS embalagem_id uuid;
CREATE UNIQUE INDEX IF NOT EXISTS uq_notas_entrada_chave_xml
  ON public.notas_entrada (tenant_id, chave_xml) WHERE chave_xml IS NOT NULL AND btrim(chave_xml) <> '';

-- COM-05: texto legível das divergências
CREATE OR REPLACE FUNCTION public.fn_divergencias_texto(p_div jsonb) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path TO 'public' AS $f$
  SELECT string_agg(
    CASE d->>'tipo'
      WHEN 'PRODUTO_FORA_DO_PEDIDO' THEN coalesce(d->>'produto', 'item') || ': produto fora do pedido'
      WHEN 'QTD_ACIMA' THEN coalesce(d->>'produto', 'item') || ': quantidade ' || (d->>'nota') || ' > pedido ' || (d->>'pedido')
      WHEN 'PRECO_ACIMA' THEN coalesce(d->>'produto', 'item') || ': preço R$ ' || (d->>'nota') || ' > pedido R$ ' || (d->>'pedido')
      WHEN 'FRETE_ACIMA' THEN 'frete R$ ' || (d->>'nota') || ' > combinado R$ ' || (d->>'pedido')
      ELSE d->>'tipo' END, '; ')
  FROM jsonb_array_elements(coalesce(p_div, '[]'::jsonb)) d
$f$;

-- COM-05: confere itens e frete da nota contra o pedido (unidade-base; tolerâncias em tenants.settings)
CREATE OR REPLACE FUNCTION public.fn_conferir_nota_pedido(
  p_tenant uuid, p_pedido uuid, p_itens jsonb, p_frete numeric, p_ignorar_nota uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SET search_path TO 'public' AS $f$
DECLARE
  v_ped record;
  v_tol_q numeric; v_tol_p numeric;
  r record; v_pq numeric; v_pp numeric; v_ant numeric; v_nome text;
  v_out jsonb := '[]'::jsonb;
BEGIN
  SELECT itens, frete_valor INTO v_ped FROM pedidos_compra WHERE id = p_pedido AND tenant_id = p_tenant;
  IF NOT FOUND THEN RETURN v_out; END IF;
  SELECT coalesce(nullif(settings->>'compras_tolerancia_qtd_pct', '')::numeric, 5),
         coalesce(nullif(settings->>'compras_tolerancia_preco_pct', '')::numeric, 0)
    INTO v_tol_q, v_tol_p FROM tenants WHERE id = p_tenant;
  v_tol_q := coalesce(v_tol_q, 5); v_tol_p := coalesce(v_tol_p, 0);
  -- pedido antigo sem itens gravados: nada a conferir por item
  IF jsonb_typeof(v_ped.itens) = 'array' AND jsonb_array_length(v_ped.itens) > 0 THEN
    FOR r IN
      SELECT (e->>'produto_id')::uuid AS pid,
             sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0) * coalesce(nullif(e->>'embalagem_fator', '')::numeric, 1)) AS qtd,
             sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0) * coalesce(nullif(e->>'preco_unitario', '')::numeric, 0)) AS valor
        FROM jsonb_array_elements(p_itens) e WHERE nullif(e->>'produto_id', '') IS NOT NULL GROUP BY 1
    LOOP
      SELECT nome INTO v_nome FROM produtos WHERE id = r.pid AND tenant_id = p_tenant;
      SELECT sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0) * coalesce(nullif(e->>'embalagem_fator', '')::numeric, 1)),
             sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0) * coalesce(nullif(e->>'preco_unitario', '')::numeric, 0))
        INTO v_pq, v_pp
        FROM jsonb_array_elements(v_ped.itens) e WHERE nullif(e->>'produto_id', '')::uuid = r.pid;
      IF v_pq IS NULL THEN
        v_out := v_out || jsonb_build_object('tipo', 'PRODUTO_FORA_DO_PEDIDO', 'produto', v_nome);
        CONTINUE;
      END IF;
      SELECT coalesce(sum(coalesce(i.quantidade_estoque, i.quantidade * coalesce(i.embalagem_fator, 1))), 0) INTO v_ant
        FROM notas_entrada_itens i JOIN notas_entrada n ON n.id = i.nota_id
       WHERE n.pedido_id = p_pedido AND n.tenant_id = p_tenant AND i.produto_id = r.pid
         AND (p_ignorar_nota IS NULL OR n.id <> p_ignorar_nota);
      IF v_ant + r.qtd > v_pq * (1 + v_tol_q / 100) + 0.0001 THEN
        v_out := v_out || jsonb_build_object('tipo', 'QTD_ACIMA', 'produto', v_nome, 'pedido', round(v_pq, 4), 'nota', round(v_ant + r.qtd, 4));
      END IF;
      IF r.qtd > 0 AND v_pq > 0 AND round(r.valor / r.qtd, 6) > round(v_pp / v_pq, 6) * (1 + v_tol_p / 100) + 0.000001 THEN
        v_out := v_out || jsonb_build_object('tipo', 'PRECO_ACIMA', 'produto', v_nome,
          'pedido', round(v_pp / v_pq, 4), 'nota', round(r.valor / r.qtd, 4));
      END IF;
    END LOOP;
  END IF;
  IF coalesce(p_frete, 0) > coalesce(v_ped.frete_valor, 0) + 0.01 THEN
    v_out := v_out || jsonb_build_object('tipo', 'FRETE_ACIMA', 'pedido', coalesce(v_ped.frete_valor, 0), 'nota', p_frete);
  END IF;
  RETURN v_out;
END $f$;

-- COM-05: leitura para o formulário (vincular pedido / mudar item)
CREATE OR REPLACE FUNCTION public.rpc_conferir_nota_pedido(p_tenant_id uuid, p_pedido_id uuid, p_itens jsonb, p_frete numeric DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO 'public' AS $f$
BEGIN
  IF NOT (auth_helpers.suporte_sessao_vigente(p_tenant_id)
          OR (p_tenant_id = auth_helpers.get_auth_tenant() AND fn_pode_modulo('compras', 'read'))) THEN
    RAISE EXCEPTION 'Acesso negado: seu perfil não pode consultar compras.';
  END IF;
  RETURN public.fn_conferir_nota_pedido(p_tenant_id, p_pedido_id, p_itens, p_frete, NULL);
END $f$;
GRANT EXECUTE ON FUNCTION public.rpc_conferir_nota_pedido(uuid, uuid, jsonb, numeric) TO authenticated;

-- COM-03: solicitação passa a "ordered" (Atendida) quando todos os produtos têm pedido
CREATE OR REPLACE FUNCTION public.fn_solicitacao_atendida() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_sol record; v_falta boolean;
BEGIN
  IF NEW.solicitacao_id IS NULL THEN RETURN NEW; END IF;
  SELECT id, status, itens INTO v_sol FROM solicitacoes_compra WHERE id = NEW.solicitacao_id AND tenant_id = NEW.tenant_id;
  IF NOT FOUND OR v_sol.status <> 'approved' OR jsonb_typeof(v_sol.itens) <> 'array' OR jsonb_array_length(v_sol.itens) = 0 THEN
    RETURN NEW;
  END IF;
  SELECT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_sol.itens) si
     WHERE nullif(si->>'produto_id', '') IS NULL OR NOT EXISTS (
       SELECT 1 FROM pedidos_compra p, jsonb_array_elements(coalesce(p.itens, '[]'::jsonb)) pi
        WHERE p.solicitacao_id = NEW.solicitacao_id AND p.tenant_id = NEW.tenant_id
          AND p.status NOT IN ('cancelled', 'rejected') AND pi->>'produto_id' = si->>'produto_id')
  ) INTO v_falta;
  IF NOT v_falta THEN
    UPDATE solicitacoes_compra SET status = 'ordered' WHERE id = v_sol.id AND tenant_id = NEW.tenant_id;
  END IF;
  RETURN NEW;
END $f$;
DROP TRIGGER IF EXISTS trg_solicitacao_atendida ON public.pedidos_compra;
CREATE TRIGGER trg_solicitacao_atendida AFTER INSERT ON public.pedidos_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_solicitacao_atendida();

CREATE OR REPLACE FUNCTION public.rpc_registrar_nota_entrada(p_tenant_id uuid, p_nota jsonb, p_itens jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_nota_id uuid := nullif(p_nota->>'id', '')::uuid;
  v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
  v_numero text := btrim(coalesce(p_nota->>'numero_nota', ''));
  v_serie text := coalesce(p_nota->>'serie', '');
  v_modelo text := coalesce(nullif(p_nota->>'modelo_fiscal', ''), '55');
  v_forn uuid := nullif(p_nota->>'fornecedor_id', '')::uuid;
  v_emissao date := nullif(p_nota->>'data_emissao', '')::date;
  v_entrada date;
  v_total numeric := coalesce(nullif(p_nota->>'valor_total', '')::numeric, 0);
  v_frete numeric := greatest(coalesce(nullif(p_nota->>'frete', '')::numeric, 0), 0);
  v_outras numeric := greatest(coalesce(nullif(p_nota->>'outras_despesas', '')::numeric, 0), 0);
  v_desc_nota numeric := greatest(coalesce(nullif(p_nota->>'desconto', '')::numeric, 0), 0);
  v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
  v_item jsonb;
  v_conta jsonb;
  v_prod record;
  v_q numeric;
  v_fator numeric;
  v_preco numeric;
  v_desp numeric;
  v_desc numeric;
  v_vt numeric;
  v_qe numeric;
  v_base numeric := 0;
  v_extras numeric;
  v_rateio numeric;
  v_custo numeric;
  v_lote text;
  v_validade date;
  v_dep uuid;
  v_n int := 0;
  v_origem text;
  v_pedido uuid := nullif(p_nota->>'pedido_id', '')::uuid;
  v_ped record;
  v_status_pedido text;
  v_aliq numeric := greatest(coalesce(nullif(p_nota->>'funrural_aliquota', '')::numeric, 0), 0);
  v_funrural numeric := 0;
  v_f_inss numeric := 0;
  v_f_rat numeric := 0;
  v_f_senar numeric := 0;
  v_soma_contas numeric := 0;
  v_pf record;
  v_limite numeric;
  v_dep_faz uuid;
  v_tipo_comprador text;
  v_div jsonb := '[]'::jsonb;
  v_aceita boolean := coalesce(p_nota->>'aceitar_divergencias', '') = 'true';
  v_chave text := nullif(btrim(coalesce(p_nota->>'chave_xml', '')), '');
  v_ret record;
  v_venc_ret date;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;

  if v_nota_id is null then
    v_nota_id := gen_random_uuid();
  end if;
  v_entrada := coalesce(nullif(p_nota->>'data_entrada', '')::date, v_emissao, v_hoje);

  if v_numero = '' then
    raise exception 'Informe o número da nota fiscal.';
  end if;
  if v_forn is null then
    raise exception 'Selecione o fornecedor emissor da nota.';
  end if;
  if v_emissao is null then
    raise exception 'Informe a data de emissão.';
  end if;
  if v_emissao > v_hoje then
    raise exception 'A data de emissão não pode ser futura.';
  end if;
  if not exists (select 1 from parceiros where id = v_forn and tenant_id = p_tenant_id) then
    raise exception 'Fornecedor não encontrado nesta empresa.';
  end if;
  if v_pedido is not null then
    select status, fornecedor_id, fazenda_id into v_ped
      from pedidos_compra where id = v_pedido and tenant_id = p_tenant_id for update;
    if not found then
      raise exception 'Pedido de compra não encontrado nesta empresa.';
    end if;
    if v_ped.status not in ('ordered', 'partial') then
      raise exception 'PEDIDO_INVALIDO: o pedido está "%" — só pedido liberado, com recebimento em aberto, pode ser vinculado à nota.', v_ped.status;
    end if;
    if v_ped.fornecedor_id is distinct from v_forn then
      raise exception 'O fornecedor da nota é diferente do fornecedor do pedido.';
    end if;
    -- PCT-05 (COM-11): nota lançada contra pedido pertence à fazenda do pedido
    if v_ped.fazenda_id is not null then
      v_fazenda := v_ped.fazenda_id;
    end if;
  end if;
  perform auth_helpers.exige_fazenda(v_fazenda);
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'Adicione pelo menos um item à nota.';
  end if;

  if exists (
    select 1 from notas_entrada
     where tenant_id = p_tenant_id and fornecedor_id = v_forn
       and numero_nota = v_numero and coalesce(serie, '') = v_serie
       and coalesce(modelo_fiscal, '') = v_modelo
  ) then
    raise exception 'NOTA_DUPLICADA: já existe a nota % (série %, modelo %) deste fornecedor.',
      v_numero, coalesce(nullif(v_serie, ''), 's/n'), v_modelo;
  end if;

  -- PCT-25 (COM-16): chave de acesso com 44 dígitos e sem repetição na empresa
  if v_chave is not null then
    if v_chave !~ '^[0-9]{44}$' then
      raise exception 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos.';
    end if;
    if exists (select 1 from notas_entrada where tenant_id = p_tenant_id and chave_xml = v_chave) then
      raise exception 'NOTA_DUPLICADA: a chave de acesso % já foi lançada.', v_chave;
    end if;
  end if;

  -- Passo 1: valida os itens e soma a base do rateio.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := coalesce(nullif(v_item->>'quantidade', '')::numeric, 0);
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    if nullif(v_item->>'produto_id', '') is null then
      raise exception 'Há item sem produto. Escolha o produto ou remova a linha.';
    end if;
    if v_q <= 0 then
      raise exception 'Quantidade deve ser maior que zero em todos os itens.';
    end if;
    if v_preco < 0 then
      raise exception 'Preço unitário não pode ser negativo.';
    end if;
    if v_fator <= 0 then
      raise exception 'Fator de embalagem inválido (deve ser maior que zero).';
    end if;
    v_base := v_base + greatest(
      v_q * v_preco
        + coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0)
        - coalesce(nullif(v_item->>'desconto', '')::numeric, 0), 0);
  end loop;
  -- frete e outras despesas somam ao custo; o desconto da nota o reduz (tudo rateado por item)
  v_extras := v_frete + v_outras - v_desc_nota;

  -- Nota sem pedido (PCT-06 / COM-01): acima do limite definido pela empresa na Central de Aprovações,
  -- só quem pode aprovar compras lança a nota avulsa. Sem limite definido, nada muda. O valor conferido é o
  -- maior entre o total informado e a soma dos itens + frete e despesas (o total vem do navegador).
  if v_pedido is null then
    v_limite := public.fn_compras_nota_sem_pedido_ate(p_tenant_id);
    if v_limite is not null and greatest(v_total, v_base + v_extras) > v_limite and not fn_pode_modulo('compras', 'approve') then
      raise exception 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.',
        replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',');
    end if;
  end if;

  -- PCT-25 (COM-05): com pedido vinculado, a nota é conferida contra ele (preço, quantidade, produto
  -- fora do pedido, frete). Divergência só passa com 'aceitar_divergencias' e a ação aprovar de compras.
  if v_pedido is not null then
    v_div := public.fn_conferir_nota_pedido(p_tenant_id, v_pedido, p_itens, v_frete, null);
    if jsonb_array_length(v_div) > 0 then
      if not (v_aceita and fn_pode_modulo('compras', 'approve')) then
        raise exception 'DIVERGENCIA_PEDIDO: %', public.fn_divergencias_texto(v_div);
      end if;
    end if;
  end if;

  -- PCT-25 (COM-17): pessoa física não retém tributo federal na contratação de serviço
  if coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0)
     + coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0)
     + coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0) > 0 then
    select tipo_pessoa into v_tipo_comprador from tenant_config_fiscal where tenant_id = p_tenant_id;
    if coalesce(v_tipo_comprador, '') = 'PF' then
      raise exception 'RETENCAO_PF: pessoa física não retém tributos federais na contratação de serviço.';
    end if;
  end if;

  -- Funrural/SENAR: o comprador (pessoa jurídica) retém do produtor rural PESSOA FÍSICA e recolhe
  -- à Receita. A retenção sai do valor pago ao fornecedor; o custo do estoque segue o valor bruto.
  if v_aliq > 0 then
    if v_aliq > 5 then
      raise exception 'FUNRURAL_ALIQUOTA: a alíquota de Funrural/SENAR deve estar entre 0 e 5%%.';
    end if;
    select produtor_rural, tipo_pessoa into v_pf
      from parceiros where id = v_forn and tenant_id = p_tenant_id;
    if not coalesce(v_pf.produtor_rural, false) or coalesce(v_pf.tipo_pessoa, '') <> 'PF' then
      raise exception 'FUNRURAL_FORNECEDOR: a retenção de Funrural só vale para fornecedor marcado como produtor rural pessoa física.';
    end if;
    -- PCT-25 (COM-18): sub-rogação é do adquirente pessoa jurídica; comprador PF ou sem configuração não retém
    select tipo_pessoa into v_tipo_comprador from tenant_config_fiscal where tenant_id = p_tenant_id;
    if coalesce(v_tipo_comprador, '') <> 'PJ' then
      raise exception 'FUNRURAL_COMPRADOR_PF: a retenção do Funrural é obrigação do adquirente pessoa jurídica. Confira o tipo de pessoa em Administração > Configuração fiscal.';
    end if;
    v_funrural := round(v_total * v_aliq / 100, 2);
    if jsonb_typeof(p_contas) = 'array' then
      select coalesce(sum((c->>'valor_total')::numeric), 0) into v_soma_contas from jsonb_array_elements(p_contas) c;
    end if;
    if v_soma_contas > v_total - v_funrural + 0.01 then
      raise exception 'FUNRURAL_PARCELAS: as parcelas do fornecedor (R$ %) passam do valor da nota menos o Funrural retido (R$ %).',
        v_soma_contas, v_total - v_funrural;
    end if;
  end if;

  -- PCT-16: a categoria financeira escolhida precisa ser desta empresa
  if nullif(p_nota->>'categoria_id', '') is not null and not exists (
    select 1 from categorias_sistema c where c.id = (p_nota->>'categoria_id')::uuid and c.tenant_id = p_tenant_id and c.modulo = 'financeiro'
  ) then
    raise exception 'Categoria financeira inválida para esta empresa.';
  end if;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas, desconto, pedido_id, centro_custo,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido,
    funrural_aliquota, funrural_retido, categoria_id, impostos_xml, divergencias, divergencia_aceita_por
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, v_chave, nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras, v_desc_nota, v_pedido, nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''),
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural,
    case when v_funrural > 0 then v_aliq else 0 end, v_funrural, nullif(p_nota->>'categoria_id', '')::uuid,
    -- Impostos destacados no XML (só valores numéricos conhecidos; ausente em nota lançada à mão).
    case when jsonb_typeof(p_nota->'impostos_xml') = 'object' then jsonb_strip_nulls(jsonb_build_object(
      'vICMS', nullif(p_nota->'impostos_xml'->>'vICMS', '')::numeric,
      'vST', nullif(p_nota->'impostos_xml'->>'vST', '')::numeric,
      'vIPI', nullif(p_nota->'impostos_xml'->>'vIPI', '')::numeric,
      'vPIS', nullif(p_nota->'impostos_xml'->>'vPIS', '')::numeric,
      'vCOFINS', nullif(p_nota->'impostos_xml'->>'vCOFINS', '')::numeric,
      'vCBS', nullif(p_nota->'impostos_xml'->>'vCBS', '')::numeric,
      'vIBS', nullif(p_nota->'impostos_xml'->>'vIBS', '')::numeric
    )) end,
    case when jsonb_array_length(v_div) > 0 then v_div end,
    case when jsonb_array_length(v_div) > 0 then auth.uid() end
  );

  v_origem := 'Nota Fiscal ' || v_numero || ' #' || left(v_nota_id::text, 8);

  -- Passo 2: itens, estoque e custo.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := (v_item->>'quantidade')::numeric;
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    v_desp := coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0);
    v_desc := coalesce(nullif(v_item->>'desconto', '')::numeric, 0);
    v_vt := greatest(v_q * v_preco + v_desp - v_desc, 0);
    v_qe := v_q * v_fator;
    v_dep := nullif(v_item->>'deposito_id', '')::uuid;
    v_lote := nullif(btrim(coalesce(v_item->>'lote', '')), '');
    v_validade := nullif(v_item->>'data_validade', '')::date;

    select p.id, p.nome, coalesce(p.is_storable, true) as is_storable,
           coalesce(p.controla_lote, false) as controla_lote
      into v_prod
      from produtos p
     where p.id = (v_item->>'produto_id')::uuid and p.tenant_id = p_tenant_id and p.deleted_at is null;
    if not found then
      raise exception 'Produto do item não encontrado nesta empresa.';
    end if;

    if v_prod.is_storable then
      if v_dep is null then
        raise exception 'DEPOSITO_OBRIGATORIO: informe o depósito de destino de "%".', v_prod.nome;
      end if;
      -- PCT-05 (COM-11): o depósito do item é da fazenda da nota e de uma fazenda permitida
      select d.fazenda_id into v_dep_faz from depositos d where d.id = v_dep and d.tenant_id = p_tenant_id;
      if not found then
        raise exception 'Depósito de "%" não encontrado nesta empresa.', v_prod.nome;
      end if;
      if v_fazenda is not null and v_dep_faz is distinct from v_fazenda then
        raise exception 'DEPOSITO_OUTRA_FAZENDA: o depósito de "%" é de outra fazenda.', v_prod.nome;
      end if;
      perform auth_helpers.exige_fazenda(v_dep_faz);
      if v_prod.controla_lote and v_lote is null then
        raise exception 'LOTE_OBRIGATORIO: informe o lote de "%" (produto com controle de lote).', v_prod.nome;
      end if;
      if v_validade is not null and v_validade < v_entrada then
        raise exception 'Validade de "%" é anterior à data de entrada: produto vencido não entra no estoque.', v_prod.nome;
      end if;
    end if;

    -- Frete e outras despesas da nota entram no custo na proporção do valor de cada item.
    v_rateio := case when v_base > 0 then v_extras * v_vt / v_base else 0 end;
    v_custo := round((v_vt + v_rateio) / v_qe, 6);

    insert into notas_entrada_itens (
      tenant_id, nota_id, produto_id, descricao, quantidade, unidade, embalagem_fator,
      quantidade_estoque, preco_unitario, despesa_adicional, desconto, valor_total,
      custo_unitario_estoque, deposito_id, lote, data_validade, is_storable, impostos_xml
    ) values (
      p_tenant_id, v_nota_id, v_prod.id, coalesce(v_item->>'descricao', v_prod.nome), v_q,
      nullif(v_item->>'unidade', ''), v_fator, v_qe, v_preco, v_desp, v_desc, v_vt, v_custo,
      v_dep, v_lote, v_validade, v_prod.is_storable,
      case when jsonb_typeof(v_item->'impostos_xml') = 'object' then v_item->'impostos_xml' end
    );

    if v_prod.is_storable then
      insert into movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
        responsavel, deposito_id, custo_unitario, origem, lote, data_validade
      ) values (
        p_tenant_id, v_fazenda, v_prod.id, 'ENTRADA', v_qe, v_entrada, v_origem,
        'Sistema', v_dep, v_custo, 'COMPRA', v_lote, v_validade
      );
    end if;

    if v_preco > 0 then
      update produtos
         set custo_ultima_compra = v_custo, custo_padrao = v_custo
       where id = v_prod.id and tenant_id = p_tenant_id;
    end if;
    v_n := v_n + 1;
  end loop;

  -- Passo 3: contas a pagar ligadas à nota.
  if jsonb_typeof(p_contas) = 'array' then
    for v_conta in select * from jsonb_array_elements(p_contas) loop
      if coalesce(nullif(v_conta->>'valor_total', '')::numeric, 0) <= 0 then
        raise exception 'Parcela com valor inválido: deve ser maior que zero.';
      end if;
      if nullif(v_conta->>'data_vencimento', '') is null then
        raise exception 'Parcela sem data de vencimento.';
      end if;
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        nullif(v_conta->>'metodo_pagamento', ''),
        nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), null
      );
    end loop;
  end if;

  -- Títulos da retenção (obrigação do comprador com a Receita; vence dia 20 do mês seguinte).
  -- O valor retido é repartido na proporção legal 1,2 (INSS) : 0,1 (RAT) : 0,2 (SENAR); o último
  -- título absorve o arredondamento, então a soma é sempre exatamente v_funrural.
  if v_funrural > 0 then
    -- PCT-25 (COM-18): o SENAR é 0,2% da nota (ou toda a alíquota quando ela é menor); o resto divide em 12 : 1
    v_f_senar := least(round(v_total * least(v_aliq, 0.2) / 100, 2), v_funrural);
    v_f_inss := round((v_funrural - v_f_senar) * 12 / 13, 2);
    v_f_rat := v_funrural - v_f_senar - v_f_inss;
    for v_conta in
      select to_jsonb(t) from (values
        ('FUNRURAL_INSS', 'Funrural INSS', v_f_inss),
        ('FUNRURAL_RAT', 'Funrural RAT', v_f_rat),
        ('FUNRURAL_SENAR', 'SENAR', v_f_senar)
      ) as t(tipo, rotulo, valor)
      where t.valor > 0
    loop
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, null,
        (v_conta->>'rotulo') || ' retido - NF ' || v_numero || ' (recolher à Receita)',
        (v_conta->>'valor')::numeric,
        (date_trunc('month', v_entrada) + interval '1 month' + interval '19 days')::date,
        'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_conta->>'tipo'
      );
    end loop;
  end if;

  -- PCT-25 (COM-17): cada retenção de serviço vira título a recolher (mesmo sem "gerar financeiro").
  -- IRRF, CSRF (PIS + COFINS + CSLL) e INSS vencem dia 20 do mês seguinte; o ISS, no dia configurado (padrão 10).
  for v_ret in
    select t.tipo, t.rotulo, t.valor, t.dia from (values
      ('ISS', 'ISS', coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
         coalesce((select (settings->>'iss_dia_vencimento')::int from tenants where id = p_tenant_id), 10)),
      ('IRRF', 'IRRF', coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0), 20),
      ('CSRF', 'CSRF (PIS/COFINS/CSLL)',
         coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0)
           + coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0), 20),
      ('INSS', 'INSS', coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0), 20)
    ) as t(tipo, rotulo, valor, dia) where t.valor > 0
  loop
    v_venc_ret := (date_trunc('month', v_entrada) + interval '1 month' + make_interval(days => least(greatest(v_ret.dia, 1), 28) - 1))::date;
    perform public.fn_nota_entrada_gerar_titulo(
      p_tenant_id, v_nota_id, v_fazenda, null,
      v_ret.rotulo || ' retido - NF ' || v_numero || ' (recolher)', v_ret.valor, v_venc_ret,
      'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_ret.tipo
    );
  end loop;

  -- Nota lançada contra o pedido: recebido (tudo chegou) ou recebido parcial (falta quantidade).
  if v_pedido is not null then
    v_status_pedido := public.fn_pedido_recalcula_status(p_tenant_id, v_pedido);
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'pedido_status', v_status_pedido,
    'funrural_retido', v_funrural,
    'divergencias', v_div,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2)
  );
end;
$function$
;
