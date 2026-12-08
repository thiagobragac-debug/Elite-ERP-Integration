-- =============================================================================
-- Vendas: cronograma de recebimento do contrato, item do pedido de animais na unidade do
-- acerto e margem do gado - 2026-12-12
--
--  1. contratos_cronograma: parcelas PREVISTAS do contrato (data + valor). Não é título a
--     receber (não entra no crédito nem no Financeiro): é a projeção do que vem pela frente.
--  2. registrar_nota_saida: o pedido gerado do romaneio traz o item em @ de carcaça, kg vivo
--     ou cabeça (como o acerto foi fechado), com o rendimento na descrição.
--  3. margem_romaneio: receita do acerto x custo de aquisição dos animais embarcados.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.contratos_cronograma (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     uuid NOT NULL,
    contrato_id   uuid NOT NULL REFERENCES public.contratos(id) ON DELETE CASCADE,
    data_prevista date NOT NULL,
    valor         numeric NOT NULL CHECK (valor > 0),
    observacao    text,
    status        text NOT NULL DEFAULT 'PREVISTA' CHECK (status IN ('PREVISTA', 'FATURADA')),
    created_by    uuid DEFAULT auth.uid(),
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_contratos_cronograma_contrato ON public.contratos_cronograma (contrato_id);
CREATE INDEX IF NOT EXISTS idx_contratos_cronograma_tenant_data ON public.contratos_cronograma (tenant_id, data_prevista);

ALTER TABLE public.contratos_cronograma ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='contratos_cronograma' LOOP
        EXECUTE format('DROP POLICY %I ON public.contratos_cronograma', pol.policyname);
    END LOOP;
    CREATE POLICY contratos_cronograma_select ON public.contratos_cronograma FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
    CREATE POLICY contratos_cronograma_insert ON public.contratos_cronograma FOR INSERT TO authenticated
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_cronograma_update ON public.contratos_cronograma FOR UPDATE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')))
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','write')));
    CREATE POLICY contratos_cronograma_delete ON public.contratos_cronograma FOR DELETE TO authenticated
        USING (auth_helpers.is_saas_admin()
               OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial_pedidos','delete')));
END
$mig$;

-- A soma do cronograma não passa do valor do contrato.
CREATE OR REPLACE FUNCTION public.trg_contratos_cronograma_limite()
RETURNS trigger
LANGUAGE plpgsql
AS $f$
DECLARE v_total numeric; v_ja numeric;
BEGIN
    SELECT valor_total INTO v_total FROM public.contratos WHERE id = NEW.contrato_id;
    SELECT COALESCE(SUM(valor), 0) INTO v_ja FROM public.contratos_cronograma
     WHERE contrato_id = NEW.contrato_id AND id IS DISTINCT FROM NEW.id;
    IF v_total IS NOT NULL AND v_total > 0 AND v_ja + NEW.valor > v_total + 0.01 THEN
        RAISE EXCEPTION 'O cronograma passa do valor do contrato: contrato R$ %, já programado R$ %, nova parcela R$ %.',
            public.fmt_brl(v_total), public.fmt_brl(v_ja), public.fmt_brl(NEW.valor);
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_contratos_cronograma_limite ON public.contratos_cronograma;
CREATE TRIGGER trg_contratos_cronograma_limite BEFORE INSERT OR UPDATE OF valor ON public.contratos_cronograma
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_cronograma_limite();

-- Contrato sem aprovação também não recebe cronograma.
CREATE OR REPLACE FUNCTION public.trg_exige_contrato_aprovado()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public
AS $f$
DECLARE v_aprov text;
BEGIN
    IF NEW.contrato_id IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT aprovacao INTO v_aprov FROM public.contratos WHERE id = NEW.contrato_id;
    IF v_aprov IS NOT NULL AND v_aprov <> 'APROVADO' THEN
        RAISE EXCEPTION 'O contrato está % e ainda não pode receber %.',
            CASE v_aprov WHEN 'PENDENTE' THEN 'pendente de aprovação' ELSE 'rejeitado' END,
            CASE TG_TABLE_NAME WHEN 'contratos_fixacoes' THEN 'fixações de preço'
                               WHEN 'contratos_cronograma' THEN 'cronograma de recebimento'
                               ELSE 'notas' END;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_exige_contrato_aprovado ON public.contratos_cronograma;
CREATE TRIGGER trg_exige_contrato_aprovado BEFORE INSERT ON public.contratos_cronograma
    FOR EACH ROW EXECUTE FUNCTION public.trg_exige_contrato_aprovado();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.contratos_cronograma;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.contratos_cronograma
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- Margem do gado vendido por romaneio --------------------------------------------------------
-- Custo = custo de aquisição dos animais embarcados (compra/nascimento). NÃO inclui nutrição,
-- sanidade nem custo diário: é margem sobre o custo de aquisição, não o resultado do lote.
CREATE OR REPLACE FUNCTION public.margem_romaneio(p_romaneio uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public
AS $f$
DECLARE
    r        public.romaneios%ROWTYPE;
    v_custo  numeric := 0;
    v_total  int := 0;
    v_sem    int := 0;
    v_receita numeric;
BEGIN
    SELECT * INTO r FROM public.romaneios WHERE id = p_romaneio;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Romaneio não encontrado.';
    END IF;
    v_receita := COALESCE(r.valor_liquido, r.valor_bruto, 0);

    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE COALESCE(a.custo_total_aquisicao, a.custo_por_cabeca, 0) <= 0),
           COALESCE(SUM(COALESCE(NULLIF(a.custo_total_aquisicao, 0), a.custo_por_cabeca, 0)), 0)
      INTO v_total, v_sem, v_custo
      FROM public.romaneios_animais ra
      JOIN public.animais a ON a.id = ra.animal_id
     WHERE ra.romaneio_id = p_romaneio;

    RETURN jsonb_build_object(
        'receita', v_receita,
        'custo_aquisicao', v_custo,
        'margem', v_receita - v_custo,
        'margem_pct', CASE WHEN v_receita > 0 THEN round((v_receita - v_custo) / v_receita * 100, 1) END,
        'animais', v_total,
        'animais_sem_custo', v_sem
    );
END
$f$;
GRANT EXECUTE ON FUNCTION public.margem_romaneio(uuid) TO authenticated;

-- registrar_nota_saida: item do pedido de animais na unidade do acerto ------------------------
CREATE OR REPLACE FUNCTION public.registrar_nota_saida(p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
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
BEGIN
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
    SELECT COALESCE(SUM((t->>'valor_total')::numeric) FILTER (WHERE (t->>'data_vencimento')::date > CURRENT_DATE), 0)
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
        valor_liquido, modelo_fiscal, pedido_id, romaneio_id, funrural_retido, contrato_id, tenant_id, fazenda_id)
    SELECT v_num, r.serie, r.cliente_id, r.natureza_operacao, COALESCE(r.data_emissao, CURRENT_DATE),
           r.valor_total, r.transportadora, r.observacoes, COALESCE(r.status, 'authorized'),
           COALESCE(r.iss_retido, 0), COALESCE(r.irrf_retido, 0), COALESCE(r.csll_retido, 0),
           COALESCE(r.pis_retido, 0), COALESCE(r.cofins_retido, 0), COALESCE(r.inss_retido, 0),
           COALESCE(r.valor_liquido, 0), COALESCE(r.modelo_fiscal, '55'), r.pedido_id, r.romaneio_id,
           COALESCE(r.funrural_retido, 0), r.contrato_id, r.tenant_id, r.fazenda_id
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

        -- A venda de animais também ganha o pedido (entregue), para a cadeia
        -- Pedido -> Nota -> Título aparecer completa em Vendas. Se o perfil não puder criar
        -- pedidos, a nota segue sem ele.
        IF v_pedido IS NULL THEN
            BEGIN
                SELECT * INTO v_rom FROM public.romaneios WHERE id = v_romaneio;
                v_pnum := public.proximo_numero_documento(v_tenant, 'pedido_venda');
                INSERT INTO public.pedidos_venda (numero_pedido, cliente_id, quantidade, unidade, valor_total,
                        data_pedido, status, placa_veiculo, numero_gta, observacoes, romaneio_id, tenant_id, fazenda_id)
                VALUES (v_pnum, (p_nota->>'cliente_id')::uuid, v_rom.animais_qtd, 'cab', (p_nota->>'valor_total')::numeric,
                        COALESCE(v_rom.data, CURRENT_DATE), 'delivered', v_rom.placa, v_rom.gta_numero,
                        'Gerado do romaneio ' || v_rom.codigo, v_romaneio, v_tenant, v_fazenda)
                RETURNING id INTO v_pedido;
                -- Item do pedido na unidade em que o acerto foi fechado (@ de carcaça, kg vivo ou cabeça),
                -- com o rendimento no texto: o pedido conta a venda como ela aconteceu.
                INSERT INTO public.pedidos_venda_itens (tenant_id, pedido_id, descricao, quantidade, unidade,
                                                        preco_unitario, desconto, total)
                SELECT v_tenant, v_pedido,
                       'Animais - romaneio ' || v_rom.codigo || ': ' || COALESCE(v_rom.animais_qtd, 0) || ' cab.'
                       || CASE WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0
                               THEN ', ' || round(v_rom.peso_carcaca_kg) || ' kg de carcaça'
                                    || COALESCE(', rendimento ' || round(v_rom.rendimento_real_pct, 1) || '%', '')
                               WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0
                               THEN ', ' || round(v_rom.peso_vivo_acerto_kg) || ' kg vivos'
                               ELSE '' END,
                       x.q, x.u, x.pr, 0, (p_nota->>'valor_total')::numeric
                  FROM LATERAL (
                       SELECT CASE
                                WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0
                                    THEN round(v_rom.peso_carcaca_kg / 15, 3)
                                WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0
                                    THEN v_rom.peso_vivo_acerto_kg
                                ELSE GREATEST(COALESCE(v_rom.animais_qtd, 1), 1)::numeric END AS q,
                              CASE
                                WHEN v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0 THEN '@'
                                WHEN v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                                ELSE 'cab' END AS u,
                              CASE
                                WHEN v_rom.acerto_base IN ('CARCACA', 'PESO_VIVO') AND COALESCE(v_rom.preco_acerto, 0) > 0
                                     AND ((v_rom.acerto_base = 'CARCACA' AND COALESCE(v_rom.peso_carcaca_kg, 0) > 0)
                                          OR (v_rom.acerto_base = 'PESO_VIVO' AND COALESCE(v_rom.peso_vivo_acerto_kg, 0) > 0))
                                    THEN v_rom.preco_acerto
                                ELSE round((p_nota->>'valor_total')::numeric / GREATEST(COALESCE(v_rom.animais_qtd, 1), 1), 2) END AS pr
                  ) x;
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
               COALESCE((p_nota->>'data_emissao')::date, CURRENT_DATE), v_origem, 'Sistema',
               nullif(i->>'deposito_id', '')::uuid,
               COALESCE((i->>'preco_unitario')::numeric, 0) / COALESCE(NULLIF((i->>'embalagem_fator')::numeric, 0), 1),
               'VENDA'
          FROM jsonb_array_elements(p_itens) i
         WHERE nullif(i->>'produto_id', '') IS NOT NULL AND (i->>'quantidade')::numeric > 0
           AND COALESCE((i->>'is_storable')::boolean, false);

        INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, nota_saida_id,
                valor_total, data_vencimento, status, metodo_recebimento)
        SELECT v_tenant, v_fazenda, (p_nota->>'cliente_id')::uuid, 'NF Saída ' || v_num || ' - ' || COALESCE(t->>'descricao', 'Parcela'), v_id,
               (t->>'valor_total')::numeric, (t->>'data_vencimento')::date, 'PENDENTE',
               COALESCE(t->>'metodo_recebimento', 'Boleto')
          FROM jsonb_array_elements(p_titulos) t;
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
$function$
;
