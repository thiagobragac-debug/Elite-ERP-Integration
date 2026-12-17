-- PCT-35b / VEN-09 + VEN-12 (decisão do dono: caminho A).
-- VEN-09: comissão do pedido e frete por conta do emitente viram contas a pagar ligadas à nota (contas_pagar.nota_saida_id);
--         cancelar a nota cancela esses títulos (recusa se já pagos). O Funrural na venda de produção continua SUGESTÃO editável no formulário
--         (percentual lido de tenant_config_fiscal; regra de enquadramento a confirmar com o contador).
-- VEN-12: anotar o documento fiscal emitido fora do sistema: chave de 44 dígitos (dígito verificador conferido, repetida recusada no tenant),
--         CFOP de 4 dígitos, série, número e data de autorização; completar depois por anotar_documento_fiscal. NÃO emite nada na SEFAZ.
-- Reescreve registrar_nota_saida e cancelar_nota_saida a partir das definições VIVAS (md5 abaixo, lidas em 2026-12-17).
-- Cenário: supabase/tests/cenario_pct35b_nota_comissao_documento.sql

DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('public.registrar_nota_saida(jsonb,jsonb,jsonb)'::regprocedure)) <> 'c3e3aa6548ca3128fd8f8741db61f4f7' THEN
        RAISE EXCEPTION 'registrar_nota_saida mudou no banco desde a leitura (md5 esperado c3e3aa65...): refazer a partir da definição viva.';
    END IF;
    IF md5(pg_get_functiondef('public.cancelar_nota_saida(uuid,text)'::regprocedure)) <> '267551d5b12739bd695b17978fc2c0fa' THEN
        RAISE EXCEPTION 'cancelar_nota_saida mudou no banco desde a leitura (md5 esperado 267551d5...): refazer a partir da definição viva.';
    END IF;
END
$guarda$;

ALTER TABLE public.pedidos_venda ADD COLUMN IF NOT EXISTS comissionado_id uuid REFERENCES public.parceiros(id);
ALTER TABLE public.notas_saida
    ADD COLUMN IF NOT EXISTS valor_frete numeric CHECK (valor_frete IS NULL OR valor_frete >= 0),
    ADD COLUMN IF NOT EXISTS transportadora_id uuid REFERENCES public.parceiros(id),
    ADD COLUMN IF NOT EXISTS frete_por_conta text CHECK (frete_por_conta IS NULL OR frete_por_conta IN ('EMITENTE', 'DESTINATARIO'));
ALTER TABLE public.contas_pagar ADD COLUMN IF NOT EXISTS nota_saida_id uuid REFERENCES public.notas_saida(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_nota_saida ON public.contas_pagar (nota_saida_id) WHERE nota_saida_id IS NOT NULL;
-- (o índice único uq_notas_saida_chave_acesso (tenant_id, chave_acesso) já existe: chave de nota cancelada continua ocupada)

-- Dígito verificador da chave de acesso da NF-e/NFC-e (módulo 11, pesos 2 a 9 da direita para a esquerda).
CREATE OR REPLACE FUNCTION public.fn_chave_acesso_valida(p_chave text)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path = public AS $f$
DECLARE c text := regexp_replace(COALESCE(p_chave, ''), '\D', '', 'g'); s int := 0; p int := 2; r int; i int;
BEGIN
    IF length(c) <> 44 THEN RETURN false; END IF;
    FOR i IN REVERSE 43..1 LOOP
        s := s + substr(c, i, 1)::int * p;
        p := CASE WHEN p = 9 THEN 2 ELSE p + 1 END;
    END LOOP;
    r := s % 11;
    RETURN substr(c, 44, 1)::int = CASE WHEN r IN (0, 1) THEN 0 ELSE 11 - r END;
END
$f$;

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

    -- Limite de crédito: só vale para o que vai a prazo (título com vencimento futuro).
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > public.fn_hoje()), 0)
      INTO v_total_titulos FROM jsonb_array_elements(p_titulos) t;
    IF v_total_titulos > 0 AND v_romaneio IS NULL THEN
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
        SELECT p.comissionado_id, p.comissao_percentual INTO v_comis, v_pct FROM public.pedidos_venda p WHERE p.id = v_pedido AND p.tenant_id = v_tenant;
        IF v_comis IS NOT NULL AND COALESCE(v_pct, 0) > 0 THEN
            v_vcom := round((p_nota->>'valor_total')::numeric * v_pct / 100, 2);
            SELECT min(c.data_vencimento) INTO v_venc FROM public.contas_receber c WHERE c.nota_saida_id = v_id;
            IF v_vcom > 0 THEN
                INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                                                 categoria_id, data_emissao, documento, nota_saida_id)
                VALUES (v_tenant, v_fazenda, v_comis, 'Comissão ' || v_pct || '% - NF Saída ' || v_num, v_vcom, COALESCE(v_venc, public.fn_hoje()),
                        'PENDENTE', public.fn_categoria_financeira(v_tenant, 'Comissões sobre Vendas', '#f59e0b'),
                        COALESCE(nullif(p_nota->>'data_emissao', '')::date, public.fn_hoje()), v_num, v_id);
            END IF;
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
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok);
END
$function$;

CREATE OR REPLACE FUNCTION public.cancelar_nota_saida(p_nota_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    n         public.notas_saida%ROWTYPE;
    v_origem  text;
    v_n       int;
    v_pend    int;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar notas de saída.' USING ERRCODE = '42501';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).';
    END IF;

    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota_id FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN
        RAISE EXCEPTION 'A nota já está cancelada.';
    END IF;
    IF n.estado_fiscal NOT IN ('INTERNA', 'RASCUNHO', 'REJEITADA') THEN
        RAISE EXCEPTION 'Nota com documento fiscal (%): o cancelamento é feito por evento na SEFAZ.', n.estado_fiscal;
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A nota tem título já recebido: estorne o recebimento no Financeiro antes de cancelar.';
    END IF;

    -- PCT-35b (VEN-09): comissão e frete gerados pela nota saem junto; se já foram pagos, o Financeiro estorna antes.
    IF EXISTS (SELECT 1 FROM public.contas_pagar WHERE nota_saida_id = n.id AND status NOT IN ('PENDENTE', 'CANCELADO')) THEN
        RAISE EXCEPTION 'A nota tem comissão ou frete já pago: estorne o pagamento no Financeiro antes de cancelar.';
    END IF;
    UPDATE public.contas_pagar SET status = 'CANCELADO' WHERE nota_saida_id = n.id AND status = 'PENDENTE';

    IF n.romaneio_id IS NOT NULL THEN
        -- O título pertence ao romaneio: apenas solta o vínculo.
        UPDATE public.contas_receber SET nota_saida_id = NULL WHERE nota_saida_id = n.id;
    ELSE
        SELECT count(*) INTO v_pend FROM public.contas_receber WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        UPDATE public.contas_receber SET status = 'CANCELADO'
         WHERE nota_saida_id = n.id AND status = 'PENDENTE';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> v_pend THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não puderam ser cancelados (%/%). Nada foi alterado.', v_n, v_pend;
        END IF;
        v_origem := 'Nota Fiscal Saída ' || n.numero_nota || ' #' || left(n.id::text, 8);
        IF EXISTS (SELECT 1 FROM public.movimentacoes_estoque
                    WHERE tenant_id = n.tenant_id AND origem_destino = v_origem AND tipo = 'SAIDA') THEN
            -- O estorno é parte do cancelamento (permissão já checada acima: comercial_pedidos:write).
            PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
            PERFORM public.estornar_movimentacoes_por_origem(n.tenant_id, v_origem, 'SAIDA');
            PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        END IF;
    END IF;

    UPDATE public.notas_saida
       SET status = 'canceled', estado_fiscal = 'CANCELADA', cancelada_em = now(), cancelamento_motivo = trim(p_motivo)
     WHERE id = n.id;

    INSERT INTO public.notas_saida_eventos (tenant_id, nota_id, tipo, justificativa, criado_por)
    VALUES (n.tenant_id, n.id, 'CANCELAMENTO', trim(p_motivo), auth.uid());

    IF n.pedido_id IS NOT NULL THEN
        UPDATE public.pedidos_venda
           SET status = CASE WHEN romaneio_id IS NOT NULL THEN 'canceled' ELSE 'pending' END
         WHERE id = n.pedido_id AND tenant_id = n.tenant_id AND status = 'delivered'
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida o
                            WHERE o.pedido_id = n.pedido_id AND o.id <> n.id AND o.status <> 'canceled');
        GET DIAGNOSTICS v_n = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object('id', n.id, 'cancelada', true);
END
$function$;

-- Completar depois: anotar a chave, o CFOP, a série e a data de autorização de uma nota já registrada.
CREATE OR REPLACE FUNCTION public.anotar_documento_fiscal(p_nota uuid, p_chave text, p_cfop text DEFAULT NULL,
                                                           p_serie text DEFAULT NULL, p_data_autorizacao date DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    n public.notas_saida%ROWTYPE;
    v_chave text := nullif(regexp_replace(coalesce(p_chave, ''), '\D', '', 'g'), '');
    v_cfop text := nullif(btrim(coalesce(p_cfop, '')), '');
    v_serie text := nullif(btrim(coalesce(p_serie, '')), '');
    v_num_chave text; v_serie_chave text;
BEGIN
    IF auth.uid() IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode anotar documento fiscal.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO n FROM public.notas_saida WHERE id = p_nota FOR UPDATE;
    IF NOT FOUND OR (n.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(n.tenant_id)) THEN
        RAISE EXCEPTION 'Nota não encontrada.';
    END IF;
    IF n.status = 'canceled' THEN RAISE EXCEPTION 'A nota está cancelada.'; END IF;
    IF v_chave IS NULL THEN RAISE EXCEPTION 'Informe a chave de acesso (44 dígitos).' USING ERRCODE = '22023'; END IF;
    IF NOT public.fn_chave_acesso_valida(v_chave) THEN
        RAISE EXCEPTION 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos com dígito verificador correto.' USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.notas_saida x WHERE x.tenant_id = n.tenant_id AND x.chave_acesso = v_chave AND x.id <> n.id) THEN
        RAISE EXCEPTION 'CHAVE_REPETIDA: já existe uma nota com esta chave de acesso.' USING ERRCODE = '23505';
    END IF;
    IF v_cfop IS NOT NULL AND v_cfop !~ '^[0-9]{4}$' THEN RAISE EXCEPTION 'O CFOP deve ter 4 dígitos.' USING ERRCODE = '22023'; END IF;
    -- a chave carrega a série (posições 23-25) e o número (26-34): se a nota foi digitada diferente, o documento prevalece
    v_serie_chave := ltrim(substr(v_chave, 23, 3), '0');
    v_num_chave := ltrim(substr(v_chave, 26, 9), '0');
    IF v_serie IS NOT NULL AND v_serie IS DISTINCT FROM v_serie_chave AND ltrim(v_serie, '0') IS DISTINCT FROM v_serie_chave THEN
        RAISE EXCEPTION 'A série informada (%) não confere com a da chave (%).', v_serie, COALESCE(NULLIF(v_serie_chave, ''), '0');
    END IF;
    UPDATE public.notas_saida
       SET chave_acesso = v_chave, cfop = COALESCE(v_cfop, cfop), serie = COALESCE(v_serie, NULLIF(v_serie_chave, ''), serie),
           data_autorizacao = COALESCE(p_data_autorizacao::timestamptz, data_autorizacao)
     WHERE id = n.id;
    -- o título passa a levar número/série do documento emitido
    UPDATE public.contas_receber
       SET documento = COALESCE(NULLIF(v_num_chave, ''), n.numero_nota) || COALESCE('/' || NULLIF(COALESCE(v_serie, NULLIF(v_serie_chave, '')), ''), '')
     WHERE nota_saida_id = n.id AND status <> 'CANCELADO';
    RETURN jsonb_build_object('id', n.id, 'chave_acesso', v_chave);
END
$function$;

REVOKE ALL ON FUNCTION public.registrar_nota_saida(jsonb, jsonb, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancelar_nota_saida(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.anotar_documento_fiscal(uuid, text, text, text, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.fn_chave_acesso_valida(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_nota_saida(jsonb, jsonb, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.cancelar_nota_saida(uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.anotar_documento_fiscal(uuid, text, text, text, date) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.fn_chave_acesso_valida(text) TO authenticated, service_role;
