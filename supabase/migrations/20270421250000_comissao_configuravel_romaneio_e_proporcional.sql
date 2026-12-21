-- FIN-03 e FIN-13: comissão de corretor configurável, também na venda de gado (romaneio).
-- Cada venda escolhe a base (BRUTO ou LIQUIDO: sem o Funrural retido) e o vencimento (NA_EMISSAO: uma conta, ou
-- PROPORCIONAL: uma conta por parcela a receber, vencendo junto). Padrão: LIQUIDO e PROPORCIONAL.
ALTER TABLE public.pedidos_venda
  ADD COLUMN IF NOT EXISTS comissao_base text NOT NULL DEFAULT 'LIQUIDO',
  ADD COLUMN IF NOT EXISTS comissao_modo text NOT NULL DEFAULT 'PROPORCIONAL';
ALTER TABLE public.pedidos_venda DROP CONSTRAINT IF EXISTS pedidos_venda_comissao_base_chk;
ALTER TABLE public.pedidos_venda ADD CONSTRAINT pedidos_venda_comissao_base_chk CHECK (comissao_base IN ('BRUTO','LIQUIDO'));
ALTER TABLE public.pedidos_venda DROP CONSTRAINT IF EXISTS pedidos_venda_comissao_modo_chk;
ALTER TABLE public.pedidos_venda ADD CONSTRAINT pedidos_venda_comissao_modo_chk CHECK (comissao_modo IN ('NA_EMISSAO','PROPORCIONAL'));

ALTER TABLE public.romaneios
  ADD COLUMN IF NOT EXISTS comissionado_id uuid REFERENCES public.parceiros(id),
  ADD COLUMN IF NOT EXISTS comissao_percentual numeric,
  ADD COLUMN IF NOT EXISTS comissao_base text NOT NULL DEFAULT 'LIQUIDO',
  ADD COLUMN IF NOT EXISTS comissao_modo text NOT NULL DEFAULT 'PROPORCIONAL';
ALTER TABLE public.romaneios DROP CONSTRAINT IF EXISTS romaneios_comissao_chk;
ALTER TABLE public.romaneios ADD CONSTRAINT romaneios_comissao_chk CHECK (
  (comissao_percentual IS NULL OR (comissao_percentual >= 0 AND comissao_percentual <= 100))
  AND comissao_base IN ('BRUTO','LIQUIDO') AND comissao_modo IN ('NA_EMISSAO','PROPORCIONAL'));

ALTER TABLE public.contas_pagar ADD COLUMN IF NOT EXISTS romaneio_id uuid REFERENCES public.romaneios(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_romaneio ON public.contas_pagar(romaneio_id) WHERE romaneio_id IS NOT NULL;

-- Gera as contas a pagar da comissão: uma só ou uma por parcela a receber (a última leva o centavo que sobrar).
CREATE OR REPLACE FUNCTION public.fn_gerar_comissao_pagar(
  p_tenant uuid, p_fazenda uuid, p_comissionado uuid, p_pct numeric, p_valor_base numeric, p_modo text,
  p_descricao text, p_documento text, p_emissao date, p_nota uuid, p_romaneio uuid, p_venc_unico date)
RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  v_total numeric := round(coalesce(p_valor_base, 0) * coalesce(p_pct, 0) / 100, 2);
  v_cat uuid := public.fn_categoria_financeira(p_tenant, 'Comissões sobre Vendas', '#f59e0b');
  t record; v_soma numeric; v_acum numeric := 0; v_n int := 0; v_tot int; v_i int := 0; v_parc numeric;
BEGIN
  IF v_total <= 0 THEN RETURN 0; END IF;
  IF p_modo = 'PROPORCIONAL' THEN
    SELECT coalesce(sum(c.valor_total), 0), count(*) INTO v_soma, v_tot
      FROM public.contas_receber c
     WHERE c.tenant_id = p_tenant AND upper(coalesce(c.status, '')) <> 'CANCELADO'
       AND ((p_nota IS NOT NULL AND c.nota_saida_id = p_nota) OR (p_romaneio IS NOT NULL AND c.romaneio_id = p_romaneio));
    IF v_tot > 0 AND v_soma > 0 THEN
      FOR t IN SELECT c.valor_total, c.data_vencimento FROM public.contas_receber c
                WHERE c.tenant_id = p_tenant AND upper(coalesce(c.status, '')) <> 'CANCELADO'
                  AND ((p_nota IS NOT NULL AND c.nota_saida_id = p_nota) OR (p_romaneio IS NOT NULL AND c.romaneio_id = p_romaneio))
                ORDER BY c.data_vencimento, c.id LOOP
        v_i := v_i + 1;
        v_parc := CASE WHEN v_i = v_tot THEN v_total - v_acum ELSE round(v_total * t.valor_total / v_soma, 2) END;
        v_acum := v_acum + v_parc;
        IF v_parc > 0 THEN
          INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                                           categoria_id, data_emissao, documento, nota_saida_id, romaneio_id)
          VALUES (p_tenant, p_fazenda, p_comissionado,
                  p_descricao || CASE WHEN v_tot > 1 THEN ' (' || v_i || '/' || v_tot || ')' ELSE '' END,
                  v_parc, t.data_vencimento, 'PENDENTE', v_cat, p_emissao, p_documento, p_nota, p_romaneio);
          v_n := v_n + 1;
        END IF;
      END LOOP;
      RETURN v_n;
    END IF;
  END IF;
  INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                                   categoria_id, data_emissao, documento, nota_saida_id, romaneio_id)
  VALUES (p_tenant, p_fazenda, p_comissionado, p_descricao, v_total, COALESCE(p_venc_unico, public.fn_hoje()), 'PENDENTE',
          v_cat, p_emissao, p_documento, p_nota, p_romaneio);
  RETURN 1;
END $function$;
REVOKE ALL ON FUNCTION public.fn_gerar_comissao_pagar(uuid,uuid,uuid,numeric,numeric,text,text,text,date,uuid,uuid,date) FROM PUBLIC, anon, authenticated;

-- Comissão da venda de gado: recalculada sempre que o acerto, os títulos ou a regra mudam.
CREATE OR REPLACE FUNCTION public.fn_romaneio_sync_comissao(p_romaneio uuid)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE r public.romaneios%ROWTYPE; v_base numeric;
BEGIN
  SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
  IF NOT FOUND THEN RETURN; END IF;
  -- Comissão já paga ou com baixa parcial: não mexe (ajuste manual).
  IF EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.romaneio_id = p_romaneio AND c.descricao LIKE 'Comissão%'
              AND (c.status = 'PAGO' OR coalesce(c.valor_baixado, 0) > 0)) THEN
    RETURN;
  END IF;
  DELETE FROM public.contas_pagar c WHERE c.romaneio_id = p_romaneio AND c.descricao LIKE 'Comissão%' AND c.status = 'PENDENTE';
  IF r.comissionado_id IS NULL OR coalesce(r.comissao_percentual, 0) <= 0 OR r.acerto_em IS NULL
     OR upper(coalesce(r.status, '')) LIKE 'CANCEL%' THEN
    RETURN;
  END IF;
  v_base := CASE r.comissao_base WHEN 'BRUTO' THEN coalesce(r.valor_bruto, 0) ELSE coalesce(r.valor_liquido, 0) END;
  PERFORM public.fn_gerar_comissao_pagar(r.tenant_id, r.fazenda_id, r.comissionado_id, r.comissao_percentual, v_base, r.comissao_modo,
          'Comissão ' || r.comissao_percentual || '% - Romaneio ' || coalesce(r.codigo, ''), r.codigo,
          coalesce(r.acerto_data, public.fn_hoje()), NULL, r.id, r.acerto_vencimento);
END $function$;
REVOKE ALL ON FUNCTION public.fn_romaneio_sync_comissao(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_trg_romaneio_comissao() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_TABLE_NAME = 'romaneios' THEN
    PERFORM public.fn_romaneio_sync_comissao(NEW.id);
    RETURN NEW;
  END IF;
  IF TG_OP = 'DELETE' THEN
    IF OLD.romaneio_id IS NOT NULL THEN PERFORM public.fn_romaneio_sync_comissao(OLD.romaneio_id); END IF;
    RETURN OLD;
  END IF;
  IF NEW.romaneio_id IS NOT NULL THEN PERFORM public.fn_romaneio_sync_comissao(NEW.romaneio_id); END IF;
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_romaneio_comissao ON public.romaneios;
CREATE TRIGGER trg_romaneio_comissao AFTER UPDATE OF acerto_em, valor_bruto, valor_liquido, acerto_vencimento, status,
  comissionado_id, comissao_percentual, comissao_base, comissao_modo ON public.romaneios
  FOR EACH ROW EXECUTE FUNCTION public.fn_trg_romaneio_comissao();
DROP TRIGGER IF EXISTS trg_romaneio_comissao_titulo ON public.contas_receber;
CREATE TRIGGER trg_romaneio_comissao_titulo AFTER INSERT OR DELETE OR UPDATE OF valor_total, data_vencimento, status, romaneio_id
  ON public.contas_receber FOR EACH ROW EXECUTE FUNCTION public.fn_trg_romaneio_comissao();

-- Define a regra de comissão do romaneio (antes ou depois do acerto; o recálculo é automático).
CREATE OR REPLACE FUNCTION public.definir_comissao_romaneio(
  p_tenant_id uuid, p_romaneio_id uuid, p_comissionado_id uuid, p_percentual numeric, p_base text DEFAULT 'LIQUIDO', p_modo text DEFAULT 'PROPORCIONAL')
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_romaneios', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para definir a comissão do romaneio.';
  END IF;
  IF p_tenant_id IS NULL OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
  END IF;
  IF p_comissionado_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros WHERE id = p_comissionado_id AND tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'Comissionado não encontrado.';
  END IF;
  IF p_percentual IS NOT NULL AND (p_percentual < 0 OR p_percentual > 100) THEN
    RAISE EXCEPTION 'A comissão deve ser uma porcentagem de 0 a 100.';
  END IF;
  IF coalesce(p_base, '') NOT IN ('BRUTO','LIQUIDO') OR coalesce(p_modo, '') NOT IN ('NA_EMISSAO','PROPORCIONAL') THEN
    RAISE EXCEPTION 'Base ou vencimento da comissão inválido.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.romaneio_id = p_romaneio_id AND c.descricao LIKE 'Comissão%'
              AND (c.status = 'PAGO' OR coalesce(c.valor_baixado, 0) > 0)) THEN
    RAISE EXCEPTION 'A comissão deste romaneio já tem pagamento: estorne o pagamento antes de mudar a regra.';
  END IF;
  UPDATE public.romaneios SET comissionado_id = p_comissionado_id, comissao_percentual = p_percentual,
         comissao_base = p_base, comissao_modo = p_modo
   WHERE id = p_romaneio_id AND tenant_id = p_tenant_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Romaneio não encontrado.'; END IF;
  PERFORM public.fn_romaneio_sync_comissao(p_romaneio_id);
  RETURN jsonb_build_object('ok', true);
END $function$;
REVOKE ALL ON FUNCTION public.definir_comissao_romaneio(uuid,uuid,uuid,numeric,text,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.definir_comissao_romaneio(uuid,uuid,uuid,numeric,text,text) TO authenticated;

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
        UPDATE public.pedidos_venda SET status = 'delivered'
         WHERE id = v_pedido AND tenant_id = v_tenant AND status = 'pending';
        GET DIAGNOSTICS v_n = ROW_COUNT;
        v_ped_ok := v_n > 0 OR NOT EXISTS (SELECT 1 FROM public.pedidos_venda WHERE id = v_pedido AND status = 'pending');
    ELSE
        v_ped_ok := true;
    END IF;

    RETURN jsonb_build_object('id', v_id, 'numero_nota', v_num, 'pedido_atualizado', v_ped_ok,
                              'pedido_romaneio_falhou', v_pedido_falhou);
END
$function$;
