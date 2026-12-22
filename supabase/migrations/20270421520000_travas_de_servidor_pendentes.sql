-- Pendências de segurança e dinheiro da análise: EST-01, EST-02, BOV-A-04, FIN-06 e ADM-05.

ALTER TABLE public.solicitacoes_compra ADD COLUMN IF NOT EXISTS criado_por uuid;

CREATE OR REPLACE FUNCTION public.fn_solicitacao_compra_exige_approve()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_decide boolean;
begin
  if auth.uid() is null then
    return new;
  end if;
  -- Quem abriu o pedido é gravado pelo banco e não muda.
  if tg_op = 'INSERT' then
    new.criado_por := auth.uid();
  else
    new.criado_por := old.criado_por;
    -- EST-01: mudou o que foi aprovado (ou recusado), volta para aprovação.
    if old.status in ('approved', 'rejected') and new.status = old.status
       and (new.titulo, new.valor_estimado, new.itens, new.departamento, new.descricao, new.fazenda_id)
           is distinct from (old.titulo, old.valor_estimado, old.itens, old.departamento, old.descricao, old.fazenda_id) then
      new.status := 'pending';
      new.decidido_por := null;
      new.decidido_em := null;
      new.motivo_decisao := null;
      return new;
    end if;
  end if;
  v_decide := new.status in ('approved', 'rejected')
              and new.status is distinct from (case when tg_op = 'UPDATE' then old.status else 'pending' end);
  if not v_decide then
    -- Sem decisão: quem decidiu e quando não se grava pela API.
    if tg_op = 'UPDATE' then
      new.decidido_por := old.decidido_por;
      new.decidido_em := old.decidido_em;
    else
      new.decidido_por := null;
      new.decidido_em := null;
    end if;
    return new;
  end if;
  if not (auth_helpers.is_saas_admin() or fn_pode_modulo('compras', 'approve')) then
    raise exception 'Acesso negado: seu perfil não tem permissão para aprovar ou recusar solicitações de compra.';
  end if;
  -- EST-02: quem abriu o pedido não o aprova (administrador pode, para quem trabalha sozinho).
  if new.status = 'approved' and tg_op = 'UPDATE' and old.criado_por = auth.uid()
     and not exists (select 1 from public.profiles p
                      where p.id = auth.uid() and upper(p.role::text) in ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN')) then
    raise exception 'SEGREGACAO: quem abriu a solicitação não pode aprová-la. Peça a outro aprovador.' using errcode = '42501';
  end if;
  -- A autoria da decisão é de quem decidiu, não do que o navegador mandou.
  new.decidido_por := auth.uid();
  new.decidido_em := now();
  return new;
end;
$function$;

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

-- BOV-A-04: excluir ou encerrar lote com animais só era barrado na tela. Vale para a API; as funções do
-- sistema (encerramento, compra) seguem com as próprias regras.
CREATE OR REPLACE FUNCTION public.trg_lote_com_animais_protege()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
DECLARE v_n int;
BEGIN
    IF current_user IN ('authenticated', 'anon')
       AND (TG_OP = 'DELETE'
            OR (OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL)
            OR (upper(COALESCE(NEW.status, '')) = 'FINALIZADO' AND upper(COALESCE(OLD.status, '')) <> 'FINALIZADO')) THEN
        SELECT count(*) INTO v_n FROM public.animais a
         WHERE a.lote_id = OLD.id AND a.deleted_at IS NULL AND upper(a.status) IN ('ATIVO', 'QUARENTENA');
        IF v_n > 0 THEN
            RAISE EXCEPTION 'LOTE_COM_ANIMAIS: o lote tem % animal(is). Mova-os ou use o encerramento do lote.', v_n
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
DROP TRIGGER IF EXISTS a10_lote_com_animais_protege ON public.lotes;
CREATE TRIGGER a10_lote_com_animais_protege BEFORE UPDATE OR DELETE ON public.lotes
    FOR EACH ROW EXECUTE FUNCTION public.trg_lote_com_animais_protege();

-- ADM-05: quem administra usuários sem ser administrador só concede o que ele próprio tem.
CREATE OR REPLACE FUNCTION public.fn_permissoes_dentro_das_minhas(p_novas jsonb, p_antigas jsonb DEFAULT NULL)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_minhas jsonb; v_role text; r record;
BEGIN
    SELECT upper(p.role::text), u.permissoes INTO v_role, v_minhas
      FROM public.profiles p LEFT JOIN public.perfis_usuario u ON u.id = p.perfil_id
     WHERE p.id = auth.uid();
    IF v_role IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN') OR auth_helpers.is_saas_admin() THEN RETURN true; END IF;
    IF p_novas IS NULL OR p_novas IN ('{}'::jsonb, '[]'::jsonb) THEN RETURN true; END IF;
    IF jsonb_typeof(p_novas) <> 'object' OR jsonb_typeof(v_minhas) <> 'object' THEN
        RETURN p_novas <@ COALESCE(v_minhas, '[]'::jsonb) OR p_novas IS NOT DISTINCT FROM p_antigas;
    END IF;
    FOR r IN SELECT m.key AS modulo, a.acao FROM jsonb_each(p_novas) m,
                    LATERAL jsonb_array_elements_text(CASE WHEN jsonb_typeof(m.value) = 'array' THEN m.value ELSE '[]'::jsonb END) a(acao)
    LOOP
        IF COALESCE(p_antigas -> r.modulo, '[]'::jsonb) ? r.acao THEN CONTINUE; END IF;
        IF NOT (COALESCE(v_minhas -> r.modulo, v_minhas -> split_part(r.modulo, '_', 1), '[]'::jsonb) ? r.acao) THEN
            RETURN false;
        END IF;
    END LOOP;
    RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.fn_permissoes_dentro_das_minhas(jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_permissoes_dentro_das_minhas(jsonb, jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.trg_perfil_nao_concede_alem()
RETURNS trigger LANGUAGE plpgsql SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
    IF current_user IN ('authenticated', 'anon') THEN
        IF TG_TABLE_NAME = 'perfis_usuario' THEN
            IF NOT public.fn_permissoes_dentro_das_minhas(NEW.permissoes, CASE WHEN TG_OP = 'UPDATE' THEN OLD.permissoes END) THEN
                RAISE EXCEPTION 'Você não pode conceder uma permissão que você mesmo não tem.' USING ERRCODE = '42501';
            END IF;
        ELSIF NEW.perfil_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.perfil_id IS DISTINCT FROM OLD.perfil_id) THEN
            IF NOT public.fn_permissoes_dentro_das_minhas((SELECT u.permissoes FROM public.perfis_usuario u WHERE u.id = NEW.perfil_id)) THEN
                RAISE EXCEPTION 'Você não pode atribuir um perfil com permissões que você mesmo não tem.' USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS a20_nao_concede_alem ON public.perfis_usuario;
CREATE TRIGGER a20_nao_concede_alem BEFORE INSERT OR UPDATE ON public.perfis_usuario
    FOR EACH ROW EXECUTE FUNCTION public.trg_perfil_nao_concede_alem();
DROP TRIGGER IF EXISTS a20_nao_concede_alem ON public.profiles;
CREATE TRIGGER a20_nao_concede_alem BEFORE INSERT OR UPDATE ON public.profiles
    FOR EACH ROW EXECUTE FUNCTION public.trg_perfil_nao_concede_alem();
