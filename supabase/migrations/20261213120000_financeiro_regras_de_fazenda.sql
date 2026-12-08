-- Financeiro: regras de fazenda — parcelamento/recorrência, custo por lote, crédito rural e
-- projeção de venda de lotes. Depende de 20261213100000.

-- ------------------------------------------------------------------ vínculo com lote e agrupamento de parcelas
ALTER TABLE public.contas_pagar
    ADD COLUMN IF NOT EXISTS lote_id uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS grupo_parcelas uuid,
    ADD COLUMN IF NOT EXISTS parcela_num int,
    ADD COLUMN IF NOT EXISTS parcela_total int;
ALTER TABLE public.contas_receber
    ADD COLUMN IF NOT EXISTS lote_id uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS grupo_parcelas uuid,
    ADD COLUMN IF NOT EXISTS parcela_num int,
    ADD COLUMN IF NOT EXISTS parcela_total int;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_lote   ON public.contas_pagar(lote_id)   WHERE lote_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_contas_receber_lote ON public.contas_receber(lote_id) WHERE lote_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_grupo   ON public.contas_pagar(grupo_parcelas)   WHERE grupo_parcelas IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_contas_receber_grupo ON public.contas_receber(grupo_parcelas) WHERE grupo_parcelas IS NOT NULL;

-- ------------------------------------------------------------------ parcelado / recorrente
-- p_modo: DIVIDIR (o valor total é dividido em N parcelas) | REPETIR (o mesmo valor todo mês, N meses)
CREATE OR REPLACE FUNCTION public.financeiro_criar_parcelado(p_tipo text, p_dados jsonb, p_parcelas int, p_modo text DEFAULT 'DIVIDIR')
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_modo   text := upper(COALESCE(p_modo, 'DIVIDIR'));
    v_total  numeric := round(COALESCE((p_dados->>'valor_total')::numeric, 0), 2);
    v_venc   date := (p_dados->>'data_vencimento')::date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_lote   uuid := NULLIF(p_dados->>'lote_id', '')::uuid;
    v_parc   uuid := NULLIF(p_dados->>'parceiro_id', '')::uuid;
    v_cat    uuid := NULLIF(p_dados->>'categoria_id', '')::uuid;
    v_grupo  uuid := gen_random_uuid();
    v_valor  numeric;
    v_resto  numeric;
    v_ids    uuid[] := '{}';
    v_id     uuid;
    i        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') OR v_modo NOT IN ('DIVIDIR', 'REPETIR') THEN
        RAISE EXCEPTION 'Tipo ou modo inválido.' USING ERRCODE = '22023';
    END IF;
    IF p_parcelas IS NULL OR p_parcelas < 2 OR p_parcelas > 120 THEN
        RAISE EXCEPTION 'Informe de 2 a 120 parcelas.' USING ERRCODE = '22023';
    END IF;
    IF v_desc = '' OR v_total <= 0 OR v_venc IS NULL THEN
        RAISE EXCEPTION 'Informe descrição, valor e primeiro vencimento.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione uma fazenda.' USING ERRCODE = '22023'; END IF;
    IF v_lote IS NOT NULL THEN
        PERFORM 1 FROM public.lotes WHERE id = v_lote AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Lote inválido.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_parc IS NOT NULL THEN
        PERFORM 1 FROM public.parceiros WHERE id = v_parc AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Fornecedor/cliente inválido.' USING ERRCODE = '22023'; END IF;
    END IF;
    IF v_cat IS NOT NULL THEN
        PERFORM 1 FROM public.categorias_sistema WHERE id = v_cat AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    IF v_modo = 'DIVIDIR' THEN
        v_valor := trunc(v_total / p_parcelas, 2);
        v_resto := round(v_total - v_valor * p_parcelas, 2);   -- centavos que sobram vão na última parcela
        IF v_valor <= 0 THEN RAISE EXCEPTION 'Valor pequeno demais para % parcelas.', p_parcelas USING ERRCODE = '22023'; END IF;
    ELSE
        v_valor := v_total;
        v_resto := 0;
    END IF;

    FOR i IN 1..p_parcelas LOOP
        IF v_tipo = 'PAGAR' THEN
            INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
                   categoria_id, metodo_pagamento, centro_custo, documento, data_emissao, lote_id, grupo_parcelas, parcela_num, parcela_total)
            VALUES (v_tenant, v_faz, v_parc, left(v_desc, 190) || ' (' || i || '/' || p_parcelas || ')',
                    v_valor + CASE WHEN i = p_parcelas THEN v_resto ELSE 0 END,
                    (v_venc + make_interval(months => i - 1))::date, 'PENDENTE', v_cat,
                    NULLIF(p_dados->>'metodo', ''), NULLIF(p_dados->>'centro_custo', ''), NULLIF(p_dados->>'documento', ''),
                    NULLIF(p_dados->>'data_emissao', '')::date, v_lote, v_grupo, i, p_parcelas)
            RETURNING id INTO v_id;
        ELSE
            INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status,
                   categoria_id, metodo_recebimento, centro_custo, documento, data_emissao, lote_id, grupo_parcelas, parcela_num, parcela_total)
            VALUES (v_tenant, v_faz, v_parc, left(v_desc, 190) || ' (' || i || '/' || p_parcelas || ')',
                    v_valor + CASE WHEN i = p_parcelas THEN v_resto ELSE 0 END,
                    (v_venc + make_interval(months => i - 1))::date, 'PENDENTE', v_cat,
                    NULLIF(p_dados->>'metodo', ''), NULLIF(p_dados->>'centro_custo', ''), NULLIF(p_dados->>'documento', ''),
                    NULLIF(p_dados->>'data_emissao', '')::date, v_lote, v_grupo, i, p_parcelas)
            RETURNING id INTO v_id;
        END IF;
        v_ids := v_ids || v_id;
    END LOOP;
    RETURN jsonb_build_object('grupo', v_grupo, 'parcelas', p_parcelas, 'ids', to_jsonb(v_ids),
                              'total', CASE WHEN v_modo = 'DIVIDIR' THEN v_total ELSE v_total * p_parcelas END);
END $$;

-- ------------------------------------------------------------------ custo e receita por lote
CREATE OR REPLACE FUNCTION public.financeiro_custo_por_lote(p_fazenda_id uuid DEFAULT NULL)
RETURNS TABLE (lote_id uuid, lote_nome text, status text, cabecas bigint, despesas numeric, receitas numeric,
               custo_por_cabeca numeric, resultado numeric, despesas_em_aberto numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT l.id, l.nome, l.status,
           (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'),
           COALESCE(d.pago, 0) + COALESCE(d.aberto, 0),
           COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0),
           CASE WHEN (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO') > 0
                THEN round((COALESCE(d.pago, 0) + COALESCE(d.aberto, 0))
                           / (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'), 2)
           END,
           COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0) - COALESCE(d.pago, 0) - COALESCE(d.aberto, 0),
           COALESCE(d.aberto, 0)
      FROM public.lotes l
      LEFT JOIN LATERAL (SELECT sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE c.status = 'PAGO') pago,
                                sum(valor_total) FILTER (WHERE c.status = 'PENDENTE') aberto
                           FROM public.contas_pagar c WHERE c.lote_id = l.id AND c.tenant_id = v_tenant) d ON true
      LEFT JOIN LATERAL (SELECT sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE c.status = 'RECEBIDO') recebido,
                                sum(valor_total) FILTER (WHERE c.status = 'PENDENTE') aberto
                           FROM public.contas_receber c WHERE c.lote_id = l.id AND c.tenant_id = v_tenant) r ON true
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
       AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND (d.pago IS NOT NULL OR d.aberto IS NOT NULL OR r.recebido IS NOT NULL OR r.aberto IS NOT NULL)
     ORDER BY 5 DESC;
END $$;

-- ------------------------------------------------------------------ crédito rural
CREATE TABLE IF NOT EXISTS public.financiamentos (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id        uuid NOT NULL REFERENCES public.fazendas(id),
    descricao         text NOT NULL,
    tipo              text NOT NULL CHECK (tipo IN ('CUSTEIO', 'INVESTIMENTO', 'CPR', 'OUTRO')),
    instituicao       text,
    valor             numeric(14,2) NOT NULL CHECK (valor > 0),
    taxa_juros_ano    numeric(8,4) NOT NULL CHECK (taxa_juros_ano >= 0),
    sistema           text NOT NULL CHECK (sistema IN ('SAC', 'PRICE', 'BULLET')),
    data_contratacao  date NOT NULL,
    primeiro_vencimento date NOT NULL,
    num_parcelas      int NOT NULL CHECK (num_parcelas BETWEEN 1 AND 240),
    total_a_pagar     numeric(14,2),
    conta_bancaria_id uuid REFERENCES public.contas_bancarias(id) ON DELETE RESTRICT,
    created_at        timestamptz NOT NULL DEFAULT now(),
    created_by        uuid DEFAULT auth.uid()
);
ALTER TABLE public.contas_pagar ADD COLUMN IF NOT EXISTS financiamento_id uuid REFERENCES public.financiamentos(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_contas_pagar_financiamento ON public.contas_pagar(financiamento_id) WHERE financiamento_id IS NOT NULL;

ALTER TABLE public.financiamentos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS financiamentos_select ON public.financiamentos;
CREATE POLICY financiamentos_select ON public.financiamentos FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
REVOKE ALL ON public.financiamentos FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.financiamentos FROM authenticated;

-- Contrata: grava o contrato e gera as parcelas a pagar (SAC, PRICE ou parcela única), já com juros.
-- Juros do período de carência (contratação → 1º vencimento) entram no saldo devedor (capitalizados).
CREATE OR REPLACE FUNCTION public.financeiro_contratar_financiamento(p_dados jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_tipo   text := upper(COALESCE(p_dados->>'tipo', ''));
    v_sis    text := upper(COALESCE(p_dados->>'sistema', ''));
    v_valor  numeric := round(COALESCE((p_dados->>'valor')::numeric, 0), 2);
    v_ano    numeric := COALESCE((p_dados->>'taxa_juros_ano')::numeric, -1);
    v_n      int := COALESCE((p_dados->>'num_parcelas')::int, 0);
    v_dc     date := (p_dados->>'data_contratacao')::date;
    v_pv     date := (p_dados->>'primeiro_vencimento')::date;
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_conta  uuid := NULLIF(p_dados->>'conta_bancaria_id', '')::uuid;
    v_i      numeric;           -- taxa mensal equivalente
    v_m0     int;               -- meses da contratação ao 1º vencimento
    v_saldo  numeric;
    v_amort  numeric;
    v_juros  numeric;
    v_pmt    numeric;
    v_parc   numeric;
    v_acum   numeric := 0;
    v_fin    uuid;
    v_cat    uuid;
    k        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode contratar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' OR v_tipo NOT IN ('CUSTEIO', 'INVESTIMENTO', 'CPR', 'OUTRO') OR v_sis NOT IN ('SAC', 'PRICE', 'BULLET') THEN
        RAISE EXCEPTION 'Informe descrição, tipo e sistema de amortização.' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 OR v_ano < 0 OR v_ano > 200 OR v_n < 1 OR v_n > 240 OR v_dc IS NULL OR v_pv IS NULL THEN
        RAISE EXCEPTION 'Valor, taxa, número de parcelas e datas são obrigatórios e devem ser válidos.' USING ERRCODE = '22023';
    END IF;
    IF v_pv <= v_dc THEN
        RAISE EXCEPTION 'O primeiro vencimento deve ser depois da contratação.' USING ERRCODE = '22023';
    END IF;
    IF v_sis = 'BULLET' THEN v_n := 1; END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a fazenda do contrato.' USING ERRCODE = '22023'; END IF;
    IF v_conta IS NOT NULL THEN
        PERFORM 1 FROM public.contas_bancarias WHERE id = v_conta AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Conta bancária inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    v_i  := power(1 + v_ano / 100, 1.0 / 12) - 1;
    v_m0 := greatest(1, (extract(year FROM age(v_pv, v_dc)) * 12 + extract(month FROM age(v_pv, v_dc)))::int);
    v_saldo := round(v_valor * power(1 + v_i, v_m0 - 1), 2);   -- capitaliza os juros da carência
    v_pmt := CASE WHEN v_sis = 'PRICE' AND v_i > 0 THEN round(v_saldo * v_i / (1 - power(1 + v_i, -v_n)), 2)
                  WHEN v_sis = 'PRICE' THEN round(v_saldo / v_n, 2) END;
    v_amort := round(v_saldo / v_n, 2);

    INSERT INTO public.financiamentos (tenant_id, fazenda_id, descricao, tipo, instituicao, valor, taxa_juros_ano, sistema,
                                       data_contratacao, primeiro_vencimento, num_parcelas, conta_bancaria_id)
    VALUES (v_tenant, v_faz, v_desc, v_tipo, NULLIF(btrim(COALESCE(p_dados->>'instituicao', '')), ''), v_valor, v_ano, v_sis,
            v_dc, v_pv, v_n, v_conta)
    RETURNING id INTO v_fin;
    v_cat := public.fn_categoria_financeira(v_tenant, 'Financiamentos', '#7c3aed');

    FOR k IN 1..v_n LOOP
        v_juros := round(v_saldo * v_i, 2);
        IF v_sis = 'BULLET' THEN
            v_parc := round(v_saldo * power(1 + v_i, 1) , 2);       -- principal capitalizado + juros do último mês
            v_amort := v_saldo;
        ELSIF v_sis = 'SAC' THEN
            IF k = v_n THEN v_amort := v_saldo; END IF;               -- última: zera o saldo
            v_parc := v_amort + v_juros;
        ELSE
            IF k = v_n THEN v_amort := v_saldo; v_parc := v_amort + v_juros; ELSE v_parc := v_pmt; v_amort := v_pmt - v_juros; END IF;
        END IF;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id,
                                         metodo_pagamento, centro_custo, financiamento_id, parcela_num, parcela_total)
        VALUES (v_tenant, v_faz, left(v_desc, 170) || ' — parcela ' || k || '/' || v_n, v_parc,
                (v_pv + make_interval(months => k - 1))::date, 'PENDENTE', v_cat, 'Débito em conta', 'administrativo', v_fin, k, v_n);
        v_acum := v_acum + v_parc;
        v_saldo := round(v_saldo - v_amort, 2);
    END LOOP;
    UPDATE public.financiamentos SET total_a_pagar = round(v_acum, 2) WHERE id = v_fin;

    IF v_conta IS NOT NULL THEN
        -- liberação do crédito entra no extrato da conta como ajuste identificado
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
        VALUES (v_tenant, v_conta, LEAST(v_dc, v_hoje), 'CREDITO', v_valor, left('Liberação de crédito: ' || v_desc, 300), 'AJUSTE');
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = v_conta;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    RETURN jsonb_build_object('financiamento_id', v_fin, 'parcelas', v_n, 'total_a_pagar', round(v_acum, 2),
                              'juros_totais', round(v_acum - v_valor, 2));
END $$;

-- ------------------------------------------------------------------ projeção de venda dos lotes de corte
-- Premissas explícitas (devolvidas junto): GMD do lote (ou 0,8 kg/dia), peso-alvo do lote ou da fazenda (ou 500 kg),
-- rendimento e preço da @ cadastrados na fazenda (rendimento padrão 52%; @ = 15 kg de carcaça).
CREATE OR REPLACE FUNCTION public.financeiro_projecao_vendas(p_fazenda_id uuid DEFAULT NULL)
RETURNS TABLE (lote_id uuid, lote_nome text, fazenda_id uuid, data_prevista date, cabecas bigint, peso_atual_medio numeric,
               peso_projetado numeric, arrobas numeric, preco_arroba numeric, valor_previsto numeric,
               gmd_usado numeric, gmd_do_lote boolean, data_do_lote boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH base AS (
        SELECT l.id, l.nome, l.fazenda_id AS faz, l.data_fim_prevista,
               count(a.id) cab, avg(a.peso_atual) pm,
               COALESCE(l.gmd_alvo, 0.8) gmd, (l.gmd_alvo IS NOT NULL) gmd_lote,
               COALESCE(l.peso_alvo, f.peso_meta_abate, 500) meta,
               COALESCE(f.rendimento_carcaca, 52) rend, f.valor_arroba_venda preco
          FROM public.lotes l
          JOIN public.fazendas f ON f.id = l.fazenda_id
          JOIN public.animais a ON a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO' AND COALESCE(a.peso_atual, 0) > 0
         WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND (COALESCE(l.finalidade, '') ILIKE '%corte%' OR COALESCE(l.finalidade, '') ILIKE '%engorda%')
         GROUP BY l.id, l.nome, l.fazenda_id, l.data_fim_prevista, l.gmd_alvo, l.peso_alvo, f.peso_meta_abate, f.rendimento_carcaca, f.valor_arroba_venda
    ), calc AS (
        SELECT b.*, COALESCE(b.data_fim_prevista,
                             v_hoje + least(540, greatest(0, ceil((b.meta - b.pm) / NULLIF(b.gmd, 0))))::int) AS dt
          FROM base b
    )
    SELECT c.id, c.nome, c.faz, greatest(c.dt, v_hoje), c.cab, round(c.pm, 1),
           round(least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))), 1),
           round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15, 1),
           c.preco,
           CASE WHEN c.preco IS NOT NULL THEN round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15 * c.preco, 2) END,
           c.gmd, c.gmd_lote, (c.data_fim_prevista IS NOT NULL)
      FROM calc c ORDER BY 4;
END $$;

-- ------------------------------------------------------------------ permissões de execução
REVOKE ALL ON FUNCTION public.financeiro_criar_parcelado(text, jsonb, int, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_custo_por_lote(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_contratar_financiamento(jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_projecao_vendas(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_criar_parcelado(text, jsonb, int, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_custo_por_lote(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_contratar_financiamento(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_projecao_vendas(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
