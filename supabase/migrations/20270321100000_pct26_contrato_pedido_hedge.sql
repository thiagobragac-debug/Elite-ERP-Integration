-- PCT-26 · Contrato e pedido de gado (VEN-01, VEN-03, VEN-04, MER-04)
--
-- Partiu das definições VIVAS (pg_get_functiondef) em 15/12/2026 de registrar_nota_saida e trg_contratos_aprovacao;
-- as guardas (auth.uid, tenant da sessão/suporte, fn_pode_modulo, fazenda do tenant, search_path) ficam como estavam.
--
-- 1. VEN-04  contratos: termos comerciais (janela de entrega, tolerância, multa, base do preço, indexador...).
--            Mudar qualquer um deles reabre a aprovação (trg_contratos_aprovacao).
-- 2. VEN-01  a nota de venda de animais (romaneio) passa a gravar um item (@ de carcaça, kg vivo ou cab) e um
--            gatilho mantém contratos.volume_entregue. Histórico preenchido. Kg VIVO nunca vira @.
--            Cancelar a nota (ou estornar o romaneio, que exige a nota cancelada: PCT-17) devolve o saldo.
-- 3. VEN-03  pedido só vira "entregue" com nota (ou romaneio concluído/com nota); pedido com nota ativa não se exclui.
-- 4. MER-04  hedge na B3 como posição própria (hedge_posicoes + hedge_ajustes), separada do contrato de venda.
--            Funções: hedge_lancar_ajuste, hedge_desfazer_ultimo_ajuste, hedge_encerrar_posicao.
--
-- Funções recriadas (para a sessão principal avisar quem mais as mexe): registrar_nota_saida, trg_contratos_aprovacao.

-- ═══ 1. VEN-04 · termos comerciais do contrato ═══════════════════════════════════════════════════════════════
ALTER TABLE public.contratos
    ADD COLUMN IF NOT EXISTS entrega_inicio date,
    ADD COLUMN IF NOT EXISTS entrega_fim date,
    ADD COLUMN IF NOT EXISTS tolerancia_pct numeric(5,2),
    ADD COLUMN IF NOT EXISTS multa_pct numeric(5,2),
    ADD COLUMN IF NOT EXISTS base_preco text,
    ADD COLUMN IF NOT EXISTS rendimento_minimo_pct numeric(5,2),
    ADD COLUMN IF NOT EXISTS praca text,
    ADD COLUMN IF NOT EXISTS indexador text,
    ADD COLUMN IF NOT EXISTS indexador_vencimento text,
    ADD COLUMN IF NOT EXISTS diferencial_base numeric(10,2),
    ADD COLUMN IF NOT EXISTS prazo_pagamento_dias integer,
    ADD COLUMN IF NOT EXISTS categoria_animal text;

ALTER TABLE public.contratos DROP CONSTRAINT IF EXISTS contratos_termos_chk;
ALTER TABLE public.contratos ADD CONSTRAINT contratos_termos_chk CHECK (
    (entrega_fim IS NULL OR entrega_inicio IS NULL OR entrega_fim >= entrega_inicio)
    AND (tolerancia_pct IS NULL OR tolerancia_pct BETWEEN 0 AND 100)
    AND (multa_pct IS NULL OR multa_pct BETWEEN 0 AND 100)
    AND (rendimento_minimo_pct IS NULL OR rendimento_minimo_pct BETWEEN 0 AND 100)
    AND (base_preco IS NULL OR base_preco IN ('CARCACA', 'PESO_VIVO', 'CABECA'))
    AND (indexador IS NULL OR indexador IN ('CEPEA', 'B3', 'MANUAL'))
    AND (prazo_pagamento_dias IS NULL OR prazo_pagamento_dias BETWEEN 0 AND 365)
);

-- trg_contratos_aprovacao: os termos novos também reabrem a aprovação
CREATE OR REPLACE FUNCTION public.trg_contratos_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_corte numeric;
    v_exige boolean := false;
BEGIN
    -- A decisão (aprovar/rejeitar) passa pela RPC, que liga esta marca só na transação.
    IF TG_OP = 'UPDATE' AND current_setting('app.decisao_contrato', true) = 'on' THEN
        RETURN NEW;
    END IF;

    IF NEW.cliente_id IS NOT NULL THEN
        SELECT contrato_alcada_valor INTO v_corte FROM public.vendas_config WHERE tenant_id = NEW.tenant_id;
        v_exige := COALESCE(v_corte, 0) > 0 AND COALESCE(NEW.valor_total, 0) >= v_corte;
    END IF;

    IF TG_OP = 'INSERT' THEN
        NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        IF v_exige THEN
            NEW.aprovacao := 'PENDENTE';
            NEW.aprovacao_solicitada_por := auth.uid();
            NEW.aprovacao_solicitada_em := now();
        ELSE
            NEW.aprovacao := 'APROVADO';
            NEW.aprovacao_solicitada_por := NULL; NEW.aprovacao_solicitada_em := NULL;
        END IF;
        RETURN NEW;
    END IF;

    -- UPDATE comum: os campos de aprovação não mudam por aqui.
    NEW.aprovacao := OLD.aprovacao;
    NEW.aprovacao_solicitada_por := OLD.aprovacao_solicitada_por;
    NEW.aprovacao_solicitada_em  := OLD.aprovacao_solicitada_em;
    NEW.aprovado_por := OLD.aprovado_por;
    NEW.aprovado_em  := OLD.aprovado_em;
    NEW.aprovacao_motivo := OLD.aprovacao_motivo;

    -- Mudou o que se aprova (valor, volume, preço, cliente e, desde o PCT-26, os termos de entrega e de preço): recalcula a situação.
    IF NEW.valor_total IS DISTINCT FROM OLD.valor_total
       OR NEW.quantidade IS DISTINCT FROM OLD.quantidade
       OR NEW.preco_unitario IS DISTINCT FROM OLD.preco_unitario
       OR NEW.unidade IS DISTINCT FROM OLD.unidade
       OR NEW.produto_nome IS DISTINCT FROM OLD.produto_nome
       OR NEW.moeda IS DISTINCT FROM OLD.moeda
       OR NEW.cliente_id IS DISTINCT FROM OLD.cliente_id
       OR NEW.entrega_inicio IS DISTINCT FROM OLD.entrega_inicio
       OR NEW.entrega_fim IS DISTINCT FROM OLD.entrega_fim
       OR NEW.tolerancia_pct IS DISTINCT FROM OLD.tolerancia_pct
       OR NEW.multa_pct IS DISTINCT FROM OLD.multa_pct
       OR NEW.base_preco IS DISTINCT FROM OLD.base_preco
       OR NEW.rendimento_minimo_pct IS DISTINCT FROM OLD.rendimento_minimo_pct
       OR NEW.praca IS DISTINCT FROM OLD.praca
       OR NEW.indexador IS DISTINCT FROM OLD.indexador
       OR NEW.indexador_vencimento IS DISTINCT FROM OLD.indexador_vencimento
       OR NEW.diferencial_base IS DISTINCT FROM OLD.diferencial_base
       OR NEW.prazo_pagamento_dias IS DISTINCT FROM OLD.prazo_pagamento_dias
       OR NEW.categoria_animal IS DISTINCT FROM OLD.categoria_animal THEN
        IF v_exige THEN
            NEW.aprovacao := 'PENDENTE';
            NEW.aprovacao_solicitada_por := auth.uid();
            NEW.aprovacao_solicitada_em := now();
            NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        ELSE
            NEW.aprovacao := 'APROVADO';
            NEW.aprovacao_solicitada_por := NULL; NEW.aprovacao_solicitada_em := NULL;
            NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        END IF;
    END IF;
    RETURN NEW;
END
$function$
;

-- ═══ 2. VEN-01 · item da nota de romaneio e volume entregue ══════════════════════════════════════════════════
ALTER TABLE public.notas_saida_itens ADD COLUMN IF NOT EXISTS base_peso text;
ALTER TABLE public.notas_saida_itens DROP CONSTRAINT IF EXISTS notas_saida_itens_base_peso_chk;
ALTER TABLE public.notas_saida_itens ADD CONSTRAINT notas_saida_itens_base_peso_chk
    CHECK (base_peso IS NULL OR base_peso IN ('CARCACA', 'VIVO'));
COMMENT ON COLUMN public.notas_saida_itens.base_peso IS
    'Só nas notas de venda de animais: CARCACA (@ ou kg de carcaça) ou VIVO (kg vivos). Peso vivo nunca é convertido em @.';

-- Item da nota de romaneio, na unidade em que o acerto foi fechado (a mesma regra do item do pedido).
CREATE OR REPLACE FUNCTION public.fn_romaneio_item_nota(p_romaneio_id uuid, p_valor numeric)
 RETURNS TABLE(quantidade numeric, unidade text, base_peso text, preco_unitario numeric, descricao text)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
    SELECT x.q, x.u,
           CASE x.u WHEN 'kg' THEN 'VIVO' WHEN '@' THEN 'CARCACA' ELSE NULL END,
           CASE WHEN x.u IN ('@', 'kg') AND COALESCE(r.preco_acerto, 0) > 0 THEN r.preco_acerto
                ELSE round(p_valor / GREATEST(COALESCE(r.animais_qtd, 1), 1), 2) END,
           'Animais - romaneio ' || r.codigo || ': ' || COALESCE(r.animais_qtd, 0) || ' cab.'
           || CASE WHEN x.u = '@'
                   THEN ', ' || round(r.peso_carcaca_kg) || ' kg de carcaça'
                        || COALESCE(', rendimento ' || round(r.rendimento_real_pct, 1) || '%', '')
                   WHEN x.u = 'kg'
                   THEN ', ' || round(r.peso_vivo_acerto_kg) || ' kg vivos'
                   ELSE '' END
      FROM public.romaneios r
     CROSS JOIN LATERAL (
        SELECT CASE
                 WHEN r.acerto_base = 'CARCACA' AND COALESCE(r.peso_carcaca_kg, 0) > 0 THEN round(r.peso_carcaca_kg / 15, 3)
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN r.peso_vivo_acerto_kg
                 ELSE GREATEST(COALESCE(r.animais_qtd, 1), 1)::numeric END AS q,
               CASE
                 WHEN r.acerto_base = 'CARCACA' AND COALESCE(r.peso_carcaca_kg, 0) > 0 THEN '@'
                 WHEN r.acerto_base = 'PESO_VIVO' AND COALESCE(r.peso_vivo_acerto_kg, 0) > 0 THEN 'kg'
                 ELSE 'cab' END AS u
     ) x
     WHERE r.id = p_romaneio_id
$function$;
REVOKE ALL ON FUNCTION public.fn_romaneio_item_nota(uuid, numeric) FROM PUBLIC, anon, authenticated;

-- Conversão do item da nota para a unidade do contrato. NULL = não soma ("unidade diferente do contrato").
-- Unidade igual soma direto. kg, t e @ (15 kg de carcaça) convertem entre si, MENOS peso vivo (base_peso VIVO),
-- que só soma quando a unidade do contrato também é kg.
CREATE OR REPLACE FUNCTION public.fn_contrato_converte(p_qtd numeric, p_de text, p_base text, p_para text)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN p_qtd IS NULL OR p_de IS NULL OR p_para IS NULL THEN NULL
        WHEN a.u = b.u THEN p_qtd
        WHEN p_base = 'VIVO' THEN NULL
        WHEN a.f IS NOT NULL AND b.f IS NOT NULL THEN p_qtd * a.f / b.f
        ELSE NULL END
      FROM (SELECT CASE lower(btrim(p_de)) WHEN 'arroba' THEN '@' WHEN 'ton' THEN 't' WHEN 'tonelada' THEN 't' ELSE lower(btrim(p_de)) END AS u,
                   CASE lower(btrim(p_de)) WHEN 'kg' THEN 1 WHEN 't' THEN 1000 WHEN 'ton' THEN 1000 WHEN 'tonelada' THEN 1000
                                           WHEN '@' THEN 15 WHEN 'arroba' THEN 15 END::numeric AS f) a,
           (SELECT CASE lower(btrim(p_para)) WHEN 'arroba' THEN '@' WHEN 'ton' THEN 't' WHEN 'tonelada' THEN 't' ELSE lower(btrim(p_para)) END AS u,
                   CASE lower(btrim(p_para)) WHEN 'kg' THEN 1 WHEN 't' THEN 1000 WHEN 'ton' THEN 1000 WHEN 'tonelada' THEN 1000
                                             WHEN '@' THEN 15 WHEN 'arroba' THEN 15 END::numeric AS f) b
$function$;
REVOKE ALL ON FUNCTION public.fn_contrato_converte(numeric, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_contrato_converte(numeric, text, text, text) TO authenticated;

-- contratos.volume_entregue = itens das notas NÃO canceladas ligadas ao contrato, na unidade dele.
CREATE OR REPLACE FUNCTION public.fn_contrato_recalcular_entrega(p_contrato_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v numeric;
BEGIN
    IF p_contrato_id IS NULL THEN
        RETURN;
    END IF;
    SELECT COALESCE(round(SUM(public.fn_contrato_converte(i.quantidade, i.unidade, i.base_peso, k.unidade)), 3), 0)
      INTO v
      FROM public.contratos k
      LEFT JOIN public.notas_saida n ON n.contrato_id = k.id AND n.status IS DISTINCT FROM 'canceled'
      LEFT JOIN public.notas_saida_itens i ON i.nota_id = n.id
     WHERE k.id = p_contrato_id;
    UPDATE public.contratos SET volume_entregue = COALESCE(v, 0)
     WHERE id = p_contrato_id AND volume_entregue IS DISTINCT FROM COALESCE(v, 0);
END
$function$;
REVOKE ALL ON FUNCTION public.fn_contrato_recalcular_entrega(uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_contrato_entrega_recalcula()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_novo uuid; v_velho uuid;
BEGIN
    IF TG_TABLE_NAME = 'notas_saida_itens' THEN
        IF TG_OP IN ('INSERT', 'UPDATE') THEN
            SELECT contrato_id INTO v_novo FROM public.notas_saida WHERE id = NEW.nota_id;
        END IF;
        IF TG_OP IN ('DELETE', 'UPDATE') THEN
            SELECT contrato_id INTO v_velho FROM public.notas_saida WHERE id = OLD.nota_id;
        END IF;
    ELSE
        IF TG_OP IN ('INSERT', 'UPDATE') THEN v_novo := NEW.contrato_id; END IF;
        IF TG_OP IN ('DELETE', 'UPDATE') THEN v_velho := OLD.contrato_id; END IF;
    END IF;
    PERFORM public.fn_contrato_recalcular_entrega(v_novo);
    IF v_velho IS DISTINCT FROM v_novo THEN
        PERFORM public.fn_contrato_recalcular_entrega(v_velho);
    END IF;
    RETURN NULL;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_contrato_entrega_recalcula() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_nota_contrato_entrega ON public.notas_saida;
CREATE TRIGGER trg_nota_contrato_entrega AFTER INSERT OR DELETE OR UPDATE OF status, contrato_id ON public.notas_saida
    FOR EACH ROW EXECUTE FUNCTION public.trg_contrato_entrega_recalcula();
DROP TRIGGER IF EXISTS trg_nota_item_contrato_entrega ON public.notas_saida_itens;
CREATE TRIGGER trg_nota_item_contrato_entrega AFTER INSERT OR DELETE OR UPDATE ON public.notas_saida_itens
    FOR EACH ROW EXECUTE FUNCTION public.trg_contrato_entrega_recalcula();

-- registrar_nota_saida: a nota do romaneio grava o item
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
                        COALESCE(v_rom.data, CURRENT_DATE), 'delivered', v_rom.placa, v_rom.gta_numero,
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
               COALESCE((p_nota->>'data_emissao')::date, CURRENT_DATE), v_origem, 'Sistema',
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
               v_cat, COALESCE(nullif(p_nota->>'data_emissao', '')::date, CURRENT_DATE),
               v_num || COALESCE('/' || nullif(btrim(p_nota->>'serie'), ''), ''), x.ord::int,
               jsonb_array_length(p_titulos), v_grupo
          FROM jsonb_array_elements(p_titulos) WITH ORDINALITY AS x(t, ord);
        GET DIAGNOSTICS v_n = ROW_COUNT;
        IF v_n <> jsonb_array_length(COALESCE(p_titulos, '[]'::jsonb)) THEN
            RAISE EXCEPTION 'Os títulos a receber da nota não foram todos gravados (%/%).', v_n, jsonb_array_length(p_titulos);
        END IF;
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

-- Histórico: notas de romaneio sem item ganham o item (canceladas também; o saldo ignora as canceladas).
INSERT INTO public.notas_saida_itens (tenant_id, nota_id, produto_id, deposito_id, descricao, quantidade,
                                      unidade, base_peso, preco_unitario, desconto, despesa_adicional, total)
SELECT n.tenant_id, n.id, NULL, NULL, h.descricao, h.quantidade, h.unidade, h.base_peso, h.preco_unitario, 0, 0, n.valor_total
  FROM public.notas_saida n
 CROSS JOIN LATERAL public.fn_romaneio_item_nota(n.romaneio_id, n.valor_total) h
 WHERE n.romaneio_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM public.notas_saida_itens i WHERE i.nota_id = n.id);

-- Saldo de todos os contratos com nota (vale também para os que já tinham itens de produto).
SELECT public.fn_contrato_recalcular_entrega(c.id)
  FROM (SELECT DISTINCT contrato_id AS id FROM public.notas_saida WHERE contrato_id IS NOT NULL) c;

-- ═══ 3. VEN-03 · pedido "entregue" só com nota ═══════════════════════════════════════════════════════════════
CREATE OR REPLACE FUNCTION public.trg_pedido_entregue_exige_nota()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.status IS DISTINCT FROM 'delivered' THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND OLD.status IS NOT DISTINCT FROM 'delivered' THEN
        RETURN NEW;
    END IF;
    -- nota ativa do pedido
    IF TG_OP = 'UPDATE' AND EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.pedido_id = NEW.id AND n.status IS DISTINCT FROM 'canceled') THEN
        RETURN NEW;
    END IF;
    -- pedido de venda de animais: nasce do romaneio (concluído ou já com nota ativa)
    IF NEW.romaneio_id IS NOT NULL AND (
         EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = NEW.romaneio_id AND r.status = 'Concluído')
         OR EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.romaneio_id = NEW.romaneio_id AND n.status IS DISTINCT FROM 'canceled')) THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'Registre a nota do pedido para marcá-lo como entregue.' USING ERRCODE = 'P0001';
END
$function$;
REVOKE ALL ON FUNCTION public.trg_pedido_entregue_exige_nota() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedido_entregue_exige_nota ON public.pedidos_venda;
CREATE TRIGGER trg_pedido_entregue_exige_nota BEFORE INSERT OR UPDATE OF status ON public.pedidos_venda
    FOR EACH ROW EXECUTE FUNCTION public.trg_pedido_entregue_exige_nota();

CREATE OR REPLACE FUNCTION public.trg_pedido_exclusao_protegida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.pedido_id = OLD.id AND n.status IS DISTINCT FROM 'canceled') THEN
        RAISE EXCEPTION 'O pedido tem nota de saída ativa: cancele a nota antes de excluir o pedido.' USING ERRCODE = 'P0001';
    END IF;
    RETURN OLD;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_pedido_exclusao_protegida() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedido_exclusao_protegida ON public.pedidos_venda;
CREATE TRIGGER trg_pedido_exclusao_protegida BEFORE DELETE ON public.pedidos_venda
    FOR EACH ROW EXECUTE FUNCTION public.trg_pedido_exclusao_protegida();

-- ═══ 4. MER-04 · posição de hedge na B3 ══════════════════════════════════════════════════════════════════════
CREATE TABLE IF NOT EXISTS public.hedge_posicoes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id uuid REFERENCES public.fazendas(id) ON DELETE SET NULL,
    ativo text NOT NULL DEFAULT 'BGI' CHECK (ativo IN ('BGI', 'CCM')),
    ticker text NOT NULL CHECK (length(btrim(ticker)) BETWEEN 3 AND 12),
    vencimento date NOT NULL,
    lado text NOT NULL DEFAULT 'VENDIDO' CHECK (lado IN ('VENDIDO', 'COMPRADO')),
    contratos integer NOT NULL CHECK (contratos > 0),
    arrobas_por_contrato integer NOT NULL DEFAULT 330 CHECK (arrobas_por_contrato > 0),
    preco_entrada numeric(12,2) NOT NULL CHECK (preco_entrada > 0),
    data_entrada date NOT NULL,
    corretora text,
    margem_depositada numeric(14,2) NOT NULL DEFAULT 0 CHECK (margem_depositada >= 0),
    custo_operacao numeric(14,2) NOT NULL DEFAULT 0 CHECK (custo_operacao >= 0),
    lote_id uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    observacao text,
    status text NOT NULL DEFAULT 'ABERTA' CHECK (status IN ('ABERTA', 'ENCERRADA')),
    preco_saida numeric(12,2),
    data_saida date,
    created_by uuid DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT hedge_posicoes_saida_chk CHECK (
        (status = 'ABERTA' AND preco_saida IS NULL AND data_saida IS NULL)
        OR (status = 'ENCERRADA' AND preco_saida > 0 AND data_saida IS NOT NULL AND data_saida >= data_entrada)),
    CONSTRAINT hedge_posicoes_vencimento_chk CHECK (vencimento >= data_entrada)
);
CREATE INDEX IF NOT EXISTS hedge_posicoes_tenant_idx ON public.hedge_posicoes (tenant_id, status, vencimento);

CREATE TABLE IF NOT EXISTS public.hedge_ajustes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    posicao_id uuid NOT NULL REFERENCES public.hedge_posicoes(id) ON DELETE RESTRICT,
    data date NOT NULL,
    preco_ajuste numeric(12,2) NOT NULL CHECK (preco_ajuste > 0),
    valor numeric(14,2) NOT NULL,
    created_by uuid DEFAULT auth.uid(),
    created_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (posicao_id, data)
);
CREATE INDEX IF NOT EXISTS hedge_ajustes_tenant_idx ON public.hedge_ajustes (tenant_id, posicao_id, data);

COMMENT ON TABLE public.hedge_posicoes IS 'PCT-26/MER-04: posição de derivativo na B3 (não é contrato de venda física).';
COMMENT ON TABLE public.hedge_ajustes IS 'PCT-26/MER-04: ajuste diário da posição; valor > 0 entra no caixa, < 0 sai. Só pelas funções hedge_*.';

-- Validação na entrada: fazenda e lote são do tenant; posição com ajustes não muda o que define o ajuste; fechar só pela função.
CREATE OR REPLACE FUNCTION public.trg_hedge_posicao_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.fazenda_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.fazendas f WHERE f.id = NEW.fazenda_id AND f.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Fazenda inválida para esta empresa.' USING ERRCODE = '42501';
    END IF;
    IF NEW.lote_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = NEW.lote_id AND l.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Lote inválido para esta empresa.' USING ERRCODE = '42501';
    END IF;
    NEW.ticker := upper(btrim(NEW.ticker));
    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'ABERTA' THEN
            RAISE EXCEPTION 'A posição nasce aberta.' USING ERRCODE = 'P0001';
        END IF;
        RETURN NEW;
    END IF;
    NEW.updated_at := now();
    IF COALESCE(current_setting('app.hedge_funcao', true), '') <> 'on' THEN
        IF NEW.status IS DISTINCT FROM OLD.status OR NEW.preco_saida IS DISTINCT FROM OLD.preco_saida
           OR NEW.data_saida IS DISTINCT FROM OLD.data_saida THEN
            RAISE EXCEPTION 'Encerre a posição pela ação "Encerrar posição".' USING ERRCODE = 'P0001';
        END IF;
        IF OLD.status = 'ENCERRADA' THEN
            RAISE EXCEPTION 'Posição encerrada não se altera.' USING ERRCODE = 'P0001';
        END IF;
    END IF;
    IF EXISTS (SELECT 1 FROM public.hedge_ajustes a WHERE a.posicao_id = OLD.id)
       AND (NEW.ativo IS DISTINCT FROM OLD.ativo OR NEW.lado IS DISTINCT FROM OLD.lado OR NEW.contratos IS DISTINCT FROM OLD.contratos
            OR NEW.arrobas_por_contrato IS DISTINCT FROM OLD.arrobas_por_contrato OR NEW.preco_entrada IS DISTINCT FROM OLD.preco_entrada
            OR NEW.data_entrada IS DISTINCT FROM OLD.data_entrada) THEN
        RAISE EXCEPTION 'A posição já tem ajustes lançados: lado, contratos e preço de entrada não mudam mais.' USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_hedge_posicao_valida() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_hedge_posicao_valida ON public.hedge_posicoes;
CREATE TRIGGER trg_hedge_posicao_valida BEFORE INSERT OR UPDATE ON public.hedge_posicoes
    FOR EACH ROW EXECUTE FUNCTION public.trg_hedge_posicao_valida();

DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.hedge_posicoes;
CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR UPDATE OR DELETE ON public.hedge_posicoes
    FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.hedge_posicoes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.hedge_posicoes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.hedge_ajustes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.hedge_ajustes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

ALTER TABLE public.hedge_posicoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hedge_ajustes ENABLE ROW LEVEL SECURITY;

-- Leitura: Mercado ou Vendas. Escrita direta só na posição (Mercado ou Vendas); ajuste só pelas funções.
DROP POLICY IF EXISTS hedge_posicoes_select ON public.hedge_posicoes;
CREATE POLICY hedge_posicoes_select ON public.hedge_posicoes FOR SELECT USING (
    auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND (( SELECT fn_pode_modulo('mercado', 'read')) OR ( SELECT fn_pode_modulo('comercial_pedidos', 'read')))));
DROP POLICY IF EXISTS hedge_posicoes_insert ON public.hedge_posicoes;
CREATE POLICY hedge_posicoes_insert ON public.hedge_posicoes FOR INSERT WITH CHECK (
    auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND (fn_pode_modulo('mercado', 'write') OR fn_pode_modulo('comercial_pedidos', 'write'))));
DROP POLICY IF EXISTS hedge_posicoes_update ON public.hedge_posicoes;
CREATE POLICY hedge_posicoes_update ON public.hedge_posicoes FOR UPDATE USING (
    auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND (fn_pode_modulo('mercado', 'write') OR fn_pode_modulo('comercial_pedidos', 'write'))))
  WITH CHECK (
    auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND (fn_pode_modulo('mercado', 'write') OR fn_pode_modulo('comercial_pedidos', 'write'))));
DROP POLICY IF EXISTS hedge_posicoes_delete ON public.hedge_posicoes;
CREATE POLICY hedge_posicoes_delete ON public.hedge_posicoes FOR DELETE USING (
    auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND (fn_pode_modulo('mercado', 'delete') OR fn_pode_modulo('comercial_pedidos', 'delete'))));
DROP POLICY IF EXISTS restricao_fazenda ON public.hedge_posicoes;
CREATE POLICY restricao_fazenda ON public.hedge_posicoes AS RESTRICTIVE FOR ALL USING (
    fazenda_id IS NULL OR ( SELECT auth_helpers.fazendas_do_usuario()) IS NULL
    OR fazenda_id = ANY (( SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
  WITH CHECK (
    fazenda_id IS NULL OR ( SELECT auth_helpers.fazendas_do_usuario()) IS NULL
    OR fazenda_id = ANY (( SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.hedge_posicoes;
CREATE POLICY suporte_restringe_super_admin ON public.hedge_posicoes AS RESTRICTIVE FOR ALL USING (
    NOT ( SELECT auth_helpers.is_saas_admin()) OR tenant_id IS NULL OR tenant_id = ( SELECT auth_helpers.get_auth_tenant())
    OR tenant_id = ANY (( SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
  WITH CHECK (
    NOT ( SELECT auth_helpers.is_saas_admin()) OR tenant_id IS NULL OR tenant_id = ( SELECT auth_helpers.get_auth_tenant())
    OR tenant_id = ANY (( SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));

DROP POLICY IF EXISTS hedge_ajustes_select ON public.hedge_ajustes;
CREATE POLICY hedge_ajustes_select ON public.hedge_ajustes FOR SELECT USING (
    auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant()
        AND (( SELECT fn_pode_modulo('mercado', 'read')) OR ( SELECT fn_pode_modulo('comercial_pedidos', 'read')))));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.hedge_ajustes;
CREATE POLICY suporte_restringe_super_admin ON public.hedge_ajustes AS RESTRICTIVE FOR ALL USING (
    NOT ( SELECT auth_helpers.is_saas_admin()) OR tenant_id IS NULL OR tenant_id = ( SELECT auth_helpers.get_auth_tenant())
    OR tenant_id = ANY (( SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]))
  WITH CHECK (
    NOT ( SELECT auth_helpers.is_saas_admin()) OR tenant_id IS NULL OR tenant_id = ( SELECT auth_helpers.get_auth_tenant())
    OR tenant_id = ANY (( SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));

REVOKE ALL ON public.hedge_posicoes, public.hedge_ajustes FROM anon, PUBLIC;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.hedge_posicoes TO authenticated;
GRANT SELECT ON public.hedge_ajustes TO authenticated;

-- Valor do ajuste: vendido ganha quando o preço cai; comprado, quando sobe. Por @ × contratos × @ por contrato.
CREATE OR REPLACE FUNCTION public.fn_hedge_valor_ajuste(p_lado text, p_preco_anterior numeric, p_preco_novo numeric, p_contratos integer, p_arrobas integer)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT round(CASE WHEN p_lado = 'VENDIDO' THEN p_preco_anterior - p_preco_novo ELSE p_preco_novo - p_preco_anterior END
                 * p_contratos * p_arrobas, 2)
$function$;
REVOKE ALL ON FUNCTION public.fn_hedge_valor_ajuste(text, numeric, numeric, integer, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_hedge_valor_ajuste(text, numeric, numeric, integer, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.hedge_lancar_ajuste(p_posicao_id uuid, p_data date, p_preco_ajuste numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    p       public.hedge_posicoes%ROWTYPE;
    v_ref   numeric;
    v_ult   date;
    v_valor numeric;
    v_id    uuid;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO p FROM public.hedge_posicoes WHERE id = p_posicao_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(p.tenant_id) THEN
        RAISE EXCEPTION 'Posição não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF p.fazenda_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_fazenda(p.fazenda_id); /*pct05-fazenda*/
    END IF;
    IF NOT (public.fn_pode_modulo('mercado', 'write') OR public.fn_pode_modulo('comercial_pedidos', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar ajuste de hedge.' USING ERRCODE = '42501';
    END IF;
    IF p.status <> 'ABERTA' THEN
        RAISE EXCEPTION 'A posição está encerrada.' USING ERRCODE = 'P0001';
    END IF;
    IF p_preco_ajuste IS NULL OR p_preco_ajuste <= 0 THEN
        RAISE EXCEPTION 'Informe o preço de ajuste (R$/@) maior que zero.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL OR p_data < p.data_entrada OR p_data > public.fn_hoje_tenant() THEN
        RAISE EXCEPTION 'A data do ajuste fica entre a entrada da posição e hoje.' USING ERRCODE = 'P0001';
    END IF;
    SELECT a.data, a.preco_ajuste INTO v_ult, v_ref FROM public.hedge_ajustes a
     WHERE a.posicao_id = p.id ORDER BY a.data DESC LIMIT 1;
    IF v_ult IS NOT NULL AND p_data <= v_ult THEN
        RAISE EXCEPTION 'Já existe ajuste em %: lance uma data posterior ou desfaça o último ajuste.', to_char(v_ult, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    v_ref := COALESCE(v_ref, p.preco_entrada);
    v_valor := public.fn_hedge_valor_ajuste(p.lado, v_ref, p_preco_ajuste, p.contratos, p.arrobas_por_contrato);
    INSERT INTO public.hedge_ajustes (tenant_id, posicao_id, data, preco_ajuste, valor)
    VALUES (p.tenant_id, p.id, p_data, p_preco_ajuste, v_valor) RETURNING id INTO v_id;
    RETURN jsonb_build_object('id', v_id, 'valor', v_valor, 'preco_anterior', v_ref);
END
$function$;
REVOKE ALL ON FUNCTION public.hedge_lancar_ajuste(uuid, date, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hedge_lancar_ajuste(uuid, date, numeric) TO authenticated;

CREATE OR REPLACE FUNCTION public.hedge_desfazer_ultimo_ajuste(p_posicao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    p public.hedge_posicoes%ROWTYPE;
    v_id uuid; v_data date;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO p FROM public.hedge_posicoes WHERE id = p_posicao_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(p.tenant_id) THEN
        RAISE EXCEPTION 'Posição não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF p.fazenda_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_fazenda(p.fazenda_id); /*pct05-fazenda*/
    END IF;
    IF NOT (public.fn_pode_modulo('mercado', 'write') OR public.fn_pode_modulo('comercial_pedidos', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode desfazer ajuste de hedge.' USING ERRCODE = '42501';
    END IF;
    IF p.status <> 'ABERTA' THEN
        RAISE EXCEPTION 'A posição está encerrada.' USING ERRCODE = 'P0001';
    END IF;
    SELECT a.id, a.data INTO v_id, v_data FROM public.hedge_ajustes a WHERE a.posicao_id = p.id ORDER BY a.data DESC LIMIT 1;
    IF v_id IS NULL THEN
        RAISE EXCEPTION 'A posição não tem ajuste lançado.' USING ERRCODE = 'P0001';
    END IF;
    DELETE FROM public.hedge_ajustes WHERE id = v_id;
    RETURN jsonb_build_object('desfeito', v_id, 'data', v_data);
END
$function$;
REVOKE ALL ON FUNCTION public.hedge_desfazer_ultimo_ajuste(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hedge_desfazer_ultimo_ajuste(uuid) TO authenticated;

-- Encerrar: o último ajuste vai até o preço de saída (se a data de saída já tem ajuste, ele é refeito) e a posição fecha.
CREATE OR REPLACE FUNCTION public.hedge_encerrar_posicao(p_posicao_id uuid, p_data date, p_preco_saida numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    p       public.hedge_posicoes%ROWTYPE;
    v_ref   numeric;
    v_valor numeric;
    v_total numeric;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO p FROM public.hedge_posicoes WHERE id = p_posicao_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(p.tenant_id) THEN
        RAISE EXCEPTION 'Posição não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF p.fazenda_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_fazenda(p.fazenda_id); /*pct05-fazenda*/
    END IF;
    IF NOT (public.fn_pode_modulo('mercado', 'write') OR public.fn_pode_modulo('comercial_pedidos', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode encerrar posição de hedge.' USING ERRCODE = '42501';
    END IF;
    IF p.status <> 'ABERTA' THEN
        RAISE EXCEPTION 'A posição já está encerrada.' USING ERRCODE = 'P0001';
    END IF;
    IF p_preco_saida IS NULL OR p_preco_saida <= 0 THEN
        RAISE EXCEPTION 'Informe o preço de saída (R$/@) maior que zero.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL OR p_data < p.data_entrada OR p_data > public.fn_hoje_tenant() THEN
        RAISE EXCEPTION 'A data de saída fica entre a entrada da posição e hoje.' USING ERRCODE = 'P0001';
    END IF;
    IF EXISTS (SELECT 1 FROM public.hedge_ajustes WHERE posicao_id = p.id AND data > p_data) THEN
        RAISE EXCEPTION 'Há ajuste lançado depois da data de saída.' USING ERRCODE = 'P0001';
    END IF;
    DELETE FROM public.hedge_ajustes WHERE posicao_id = p.id AND data = p_data;
    SELECT a.preco_ajuste INTO v_ref FROM public.hedge_ajustes a WHERE a.posicao_id = p.id ORDER BY a.data DESC LIMIT 1;
    v_ref := COALESCE(v_ref, p.preco_entrada);
    v_valor := public.fn_hedge_valor_ajuste(p.lado, v_ref, p_preco_saida, p.contratos, p.arrobas_por_contrato);
    INSERT INTO public.hedge_ajustes (tenant_id, posicao_id, data, preco_ajuste, valor)
    VALUES (p.tenant_id, p.id, p_data, p_preco_saida, v_valor);
    PERFORM set_config('app.hedge_funcao', 'on', true);
    UPDATE public.hedge_posicoes SET status = 'ENCERRADA', preco_saida = p_preco_saida, data_saida = p_data WHERE id = p.id;
    PERFORM set_config('app.hedge_funcao', '', true);
    SELECT COALESCE(SUM(valor), 0) INTO v_total FROM public.hedge_ajustes WHERE posicao_id = p.id;
    RETURN jsonb_build_object('ajustes', v_total, 'custo_operacao', p.custo_operacao, 'resultado_liquido', v_total - p.custo_operacao);
END
$function$;
REVOKE ALL ON FUNCTION public.hedge_encerrar_posicao(uuid, date, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hedge_encerrar_posicao(uuid, date, numeric) TO authenticated;

CREATE OR REPLACE VIEW public.vw_hedge_posicoes WITH (security_invoker = true) AS
SELECT p.*,
       p.contratos * p.arrobas_por_contrato AS arrobas_total,
       COALESCE(a.total, 0) AS ajuste_total,
       COALESCE(a.qtd, 0) AS ajustes_qtd,
       a.ultima_data AS ajuste_ultima_data,
       a.ultimo_preco AS ajuste_ultimo_preco,
       COALESCE(a.total, 0) - p.custo_operacao AS resultado_liquido
  FROM public.hedge_posicoes p
  LEFT JOIN LATERAL (
       SELECT SUM(x.valor) AS total, COUNT(*) AS qtd, MAX(x.data) AS ultima_data,
              (SELECT y.preco_ajuste FROM public.hedge_ajustes y WHERE y.posicao_id = p.id ORDER BY y.data DESC LIMIT 1) AS ultimo_preco
         FROM public.hedge_ajustes x WHERE x.posicao_id = p.id) a ON true;
REVOKE ALL ON public.vw_hedge_posicoes FROM anon, PUBLIC;
GRANT SELECT ON public.vw_hedge_posicoes TO authenticated;
