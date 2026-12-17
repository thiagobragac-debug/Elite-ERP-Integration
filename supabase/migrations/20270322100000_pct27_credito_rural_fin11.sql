-- PCT-27 / FIN-11 — Crédito rural completo: periodicidade, carência, garantias, edição, cancelamento e liquidação antecipada.
--
--  * financiamentos: periodicidade (mensal/trimestral/semestral/anual/única), carência (meses) com juros capitalizados ou
--    pagos, nº da cédula, linha, finalidade, garantias e situação (ATIVO / LIQUIDADO / CANCELADO).
--  * contas_pagar: valor_juros e valor_amortizacao em cada parcela (juro é despesa; amortização não é).
--  * movimentos_bancarios: origem própria 'FINANCIAMENTO' para a liberação do crédito, ligada ao contrato (financiamento_id).
--  * financeiro_contratar_financiamento: regravada (mesmas guardas) com a nova malha de parcelas.
--  * financeiro_editar_financiamento / _cancelar_ / _liquidar_: novas (authenticated, sem anon/PUBLIC).
--  * financeiro_dre: o CTE `fin` passa a usar o valor_juros real da parcela; contrato sem o dado cai na estimativa.
--  * financeiro_fluxo_caixa: a liberação aparece como "Liberação de crédito".
--  * tenant_config_fiscal.financiamento_lcdpr: como o LCDPR trata parcela de financiamento (decisão do contador, padrão provisório).
--
-- As duas funções grandes (financeiro_dre e financeiro_fluxo_caixa) foram geradas da definição VIVA por troca de texto
-- localizada (a geração falha se o trecho não for encontrado uma única vez). Conferir a viva antes de aplicar.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)

-- ───────────────────────── 1. Estrutura ─────────────────────────
ALTER TABLE public.financiamentos
    ADD COLUMN IF NOT EXISTS periodicidade   text NOT NULL DEFAULT 'MENSAL',
    ADD COLUMN IF NOT EXISTS carencia_meses  integer NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS juros_carencia  text NOT NULL DEFAULT 'CAPITALIZA',
    ADD COLUMN IF NOT EXISTS numero_cedula   text,
    ADD COLUMN IF NOT EXISTS linha_credito   text,
    ADD COLUMN IF NOT EXISTS finalidade      text,
    ADD COLUMN IF NOT EXISTS garantias       text,
    ADD COLUMN IF NOT EXISTS status          text NOT NULL DEFAULT 'ATIVO',
    ADD COLUMN IF NOT EXISTS cancelado_em    timestamptz,
    ADD COLUMN IF NOT EXISTS cancelado_motivo text,
    ADD COLUMN IF NOT EXISTS liquidado_em    date,
    ADD COLUMN IF NOT EXISTS liquidado_valor numeric(14,2);

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'financiamentos_periodicidade_check') THEN
        ALTER TABLE public.financiamentos ADD CONSTRAINT financiamentos_periodicidade_check
            CHECK (periodicidade IN ('MENSAL', 'TRIMESTRAL', 'SEMESTRAL', 'ANUAL', 'UNICA'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'financiamentos_carencia_check') THEN
        ALTER TABLE public.financiamentos ADD CONSTRAINT financiamentos_carencia_check CHECK (carencia_meses BETWEEN 0 AND 120);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'financiamentos_juros_carencia_check') THEN
        ALTER TABLE public.financiamentos ADD CONSTRAINT financiamentos_juros_carencia_check CHECK (juros_carencia IN ('CAPITALIZA', 'PAGA'));
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'financiamentos_status_check') THEN
        ALTER TABLE public.financiamentos ADD CONSTRAINT financiamentos_status_check CHECK (status IN ('ATIVO', 'LIQUIDADO', 'CANCELADO'));
    END IF;
END $$;

ALTER TABLE public.contas_pagar
    ADD COLUMN IF NOT EXISTS valor_juros       numeric(14,2),
    ADD COLUMN IF NOT EXISTS valor_amortizacao numeric(14,2);

ALTER TABLE public.movimentos_bancarios ADD COLUMN IF NOT EXISTS financiamento_id uuid REFERENCES public.financiamentos(id);
ALTER TABLE public.movimentos_bancarios DROP CONSTRAINT IF EXISTS movimentos_bancarios_origem_check;
ALTER TABLE public.movimentos_bancarios ADD CONSTRAINT movimentos_bancarios_origem_check
    CHECK (origem = ANY (ARRAY['PAGAR', 'RECEBER', 'AJUSTE', 'SALDO_INICIAL', 'ESTORNO', 'TRANSFERENCIA', 'ADIANTAMENTO', 'FINANCIAMENTO']));
CREATE INDEX IF NOT EXISTS idx_movimentos_bancarios_financiamento ON public.movimentos_bancarios (financiamento_id) WHERE financiamento_id IS NOT NULL;

ALTER TABLE public.tenant_config_fiscal
    ADD COLUMN IF NOT EXISTS financiamento_lcdpr text NOT NULL DEFAULT 'SO_JUROS';
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_cfg_financiamento_lcdpr') THEN
        ALTER TABLE public.tenant_config_fiscal ADD CONSTRAINT chk_cfg_financiamento_lcdpr
            CHECK (financiamento_lcdpr IN ('SO_JUROS', 'PARCELA_INTEIRA', 'NAO_LANCAR'));
    END IF;
END $$;

-- trilha de auditoria do contrato (a tabela não tinha)
DROP TRIGGER IF EXISTS tr_audit_elite ON public.financiamentos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.financiamentos
    FOR EACH ROW EXECUTE FUNCTION process_audit_log();

-- ───────────────────────── 2. Contratar ─────────────────────────
CREATE OR REPLACE FUNCTION public.financeiro_contratar_financiamento(p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_tipo   text := upper(COALESCE(p_dados->>'tipo', ''));
    v_sis    text := upper(COALESCE(p_dados->>'sistema', ''));
    v_per    text := upper(COALESCE(NULLIF(p_dados->>'periodicidade', ''), 'MENSAL'));
    v_jcar   text := upper(COALESCE(NULLIF(p_dados->>'juros_carencia', ''), 'CAPITALIZA'));
    v_carm   int  := COALESCE(NULLIF(p_dados->>'carencia_meses', '')::int, 0);
    v_valor  numeric := round(COALESCE((p_dados->>'valor')::numeric, 0), 2);
    v_ano    numeric := COALESCE((p_dados->>'taxa_juros_ano')::numeric, -1);
    v_n      int := COALESCE((p_dados->>'num_parcelas')::int, 0);
    v_dc     date := (p_dados->>'data_contratacao')::date;
    v_pv     date := (p_dados->>'primeiro_vencimento')::date;
    v_faz    uuid := NULLIF(p_dados->>'fazenda_id', '')::uuid;
    v_conta  uuid := NULLIF(p_dados->>'conta_bancaria_id', '')::uuid;
    v_cedula text := NULLIF(btrim(COALESCE(p_dados->>'numero_cedula', '')), '');
    v_step   int;               -- meses entre vencimentos
    v_g      numeric;           -- fator de juros de um período entre vencimentos
    v_m0     int;               -- meses da contratação ao 1º vencimento
    v_e1     int;               -- meses capitalizados antes do 1º vencimento
    v_a1     int;               -- meses de juros que o 1º título cobre
    v_nj     int := 0;          -- títulos só de juros (carência paga)
    v_tot    int;
    v_saldo  numeric;
    v_saldo0 numeric;
    v_amort  numeric;
    v_am_or  numeric;
    v_juros  numeric;
    v_pmt    numeric;
    v_parc   numeric;
    v_acum   numeric := 0;
    v_acum_or numeric := 0;
    v_fin    uuid;
    v_cat    uuid;
    v_lib    uuid;
    v_j      int;
    v_solo   boolean;
    k        int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode contratar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' OR v_tipo NOT IN ('CUSTEIO', 'INVESTIMENTO', 'CPR', 'OUTRO') OR v_sis NOT IN ('SAC', 'PRICE', 'BULLET') THEN
        RAISE EXCEPTION 'Informe descrição, tipo e sistema de amortização.' USING ERRCODE = '22023';
    END IF;
    IF v_per NOT IN ('MENSAL', 'TRIMESTRAL', 'SEMESTRAL', 'ANUAL', 'UNICA') THEN
        RAISE EXCEPTION 'Periodicidade inválida.' USING ERRCODE = '22023';
    END IF;
    IF v_jcar NOT IN ('CAPITALIZA', 'PAGA') OR v_carm < 0 OR v_carm > 120 THEN
        RAISE EXCEPTION 'Carência inválida (0 a 120 meses; juros capitalizados ou pagos).' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 OR v_ano < 0 OR v_ano > 200 OR v_n < 1 OR v_n > 240 OR v_dc IS NULL OR v_pv IS NULL THEN
        RAISE EXCEPTION 'Valor, taxa, número de parcelas e datas são obrigatórios e devem ser válidos.' USING ERRCODE = '22023';
    END IF;
    IF v_pv <= v_dc THEN
        RAISE EXCEPTION 'O primeiro vencimento deve ser depois da contratação.' USING ERRCODE = '22023';
    END IF;
    IF v_sis = 'BULLET' THEN v_n := 1; v_per := 'UNICA'; v_jcar := 'CAPITALIZA'; END IF;
    IF v_per = 'UNICA' AND v_sis <> 'BULLET' THEN
        RAISE EXCEPTION 'Parcela única só vale para o sistema "parcela única no vencimento".' USING ERRCODE = '22023';
    END IF;
    IF v_carm = 0 THEN v_jcar := 'CAPITALIZA'; END IF;
    IF v_jcar = 'CAPITALIZA' AND v_carm > 0 AND (v_dc + make_interval(months => v_carm))::date > v_pv THEN
        RAISE EXCEPTION 'Com carência de % mês(es), o primeiro vencimento deve ser a partir de %.', v_carm,
            to_char((v_dc + make_interval(months => v_carm))::date, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = v_faz AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a fazenda do contrato.' USING ERRCODE = '22023'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_faz); /*pct05-fazenda*/
    IF v_conta IS NOT NULL THEN
        PERFORM 1 FROM public.contas_bancarias WHERE id = v_conta AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Conta bancária inválida.' USING ERRCODE = '22023'; END IF;
    END IF;

    v_step := CASE v_per WHEN 'TRIMESTRAL' THEN 3 WHEN 'SEMESTRAL' THEN 6 WHEN 'ANUAL' THEN 12 ELSE 1 END;
    v_g    := power(1 + v_ano / 100, v_step / 12.0);
    v_m0   := greatest(1, (extract(year FROM age(v_pv, v_dc)) * 12 + extract(month FROM age(v_pv, v_dc)))::int);
    IF v_jcar = 'PAGA' THEN
        v_e1 := 0;                                   -- não capitaliza: cada título paga os juros do seu período
        WHILE (v_pv + make_interval(months => v_nj * v_step))::date < (v_dc + make_interval(months => v_carm))::date AND v_nj < 240 LOOP
            v_nj := v_nj + 1;
        END LOOP;
    ELSE
        v_e1 := greatest(v_m0 - v_step, 0);          -- capitaliza até o último período antes do 1º vencimento
    END IF;
    v_a1  := v_m0 - v_e1;
    v_tot := v_nj + v_n;
    IF v_tot > 240 THEN RAISE EXCEPTION 'O contrato passa de 240 parcelas.' USING ERRCODE = '22023'; END IF;

    v_saldo  := v_valor * power(1 + v_ano / 100, v_e1 / 12.0);   -- saldo devedor com os juros capitalizados
    v_saldo0 := v_saldo;
    v_pmt := CASE WHEN v_sis = 'PRICE' AND v_g > 1 THEN round(v_saldo * (v_g - 1) / (1 - power(v_g, -v_n)), 2)
                  WHEN v_sis = 'PRICE' THEN round(v_saldo / v_n, 2) END;

    INSERT INTO public.financiamentos (tenant_id, fazenda_id, descricao, tipo, instituicao, valor, taxa_juros_ano, sistema,
                                       data_contratacao, primeiro_vencimento, num_parcelas, conta_bancaria_id,
                                       periodicidade, carencia_meses, juros_carencia, numero_cedula, linha_credito, finalidade, garantias)
    VALUES (v_tenant, v_faz, v_desc, v_tipo, NULLIF(btrim(COALESCE(p_dados->>'instituicao', '')), ''), v_valor, v_ano, v_sis,
            v_dc, v_pv, v_n, v_conta,
            v_per, v_carm, v_jcar, v_cedula,
            NULLIF(btrim(COALESCE(p_dados->>'linha_credito', '')), ''),
            NULLIF(btrim(COALESCE(p_dados->>'finalidade', '')), ''),
            NULLIF(btrim(COALESCE(p_dados->>'garantias', '')), ''))
    RETURNING id INTO v_fin;
    v_cat := public.fn_categoria_financeira(v_tenant, 'Financiamentos', '#7c3aed');

    FOR k IN 1..v_tot LOOP
        v_solo  := k <= v_nj;
        v_j     := k - v_nj;                          -- nº da parcela de amortização
        v_juros := round(v_saldo * (power(1 + v_ano / 100, CASE WHEN k = 1 THEN v_a1 ELSE v_step END / 12.0) - 1), 2);
        IF v_solo THEN
            v_parc := v_juros; v_amort := 0; v_am_or := 0;
        ELSIF v_sis = 'BULLET' THEN
            v_parc := round(v_saldo * power(1 + v_ano / 100, v_a1 / 12.0), 2);
            v_amort := v_saldo; v_am_or := v_valor;
        ELSE
            IF v_sis = 'SAC' THEN
                v_amort := CASE WHEN v_j = v_n THEN v_saldo ELSE round(v_saldo0 / v_n, 2) END;
                v_parc  := v_amort + v_juros;
            ELSIF v_j = v_n THEN
                v_amort := v_saldo; v_parc := v_amort + v_juros;
            ELSE
                v_parc := v_pmt; v_amort := v_pmt - v_juros;
            END IF;
            v_am_or := CASE WHEN v_j = v_n THEN v_valor - v_acum_or ELSE round(v_valor * v_amort / v_saldo0, 2) END;
        END IF;
        v_acum_or := v_acum_or + v_am_or;
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id,
                                         metodo_pagamento, centro_custo, financiamento_id, parcela_num, parcela_total, data_emissao,
                                         grupo_parcelas, documento, valor_juros, valor_amortizacao)
        VALUES (v_tenant, v_faz,
                left(v_desc, 160) || CASE WHEN v_solo THEN ' — juros da carência ' ELSE ' — parcela ' END || k || '/' || v_tot,
                v_parc, (v_pv + make_interval(months => (k - 1) * v_step))::date, 'PENDENTE', v_cat,
                'Débito em conta', 'administrativo', v_fin, k, v_tot, v_dc, v_fin, v_cedula,
                round(v_parc - v_am_or, 2), round(v_am_or, 2));
        v_acum  := v_acum + v_parc;
        v_saldo := round(v_saldo - v_amort, 2);
    END LOOP;
    UPDATE public.financiamentos SET total_a_pagar = round(v_acum, 2) WHERE id = v_fin;

    IF v_conta IS NOT NULL THEN
        -- liberação do crédito: entra no extrato com origem própria, ligada ao contrato
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, financiamento_id)
        VALUES (v_tenant, v_conta, LEAST(v_dc, v_hoje), 'CREDITO', v_valor, left('Liberação de crédito: ' || v_desc, 300), 'FINANCIAMENTO', v_fin)
        RETURNING id INTO v_lib;
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = v_conta;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    RETURN jsonb_build_object('financiamento_id', v_fin, 'parcelas', v_tot, 'titulos_so_juros', v_nj,
                              'total_a_pagar', round(v_acum, 2), 'juros_totais', round(v_acum - v_valor, 2));
END $function$;

-- ───────────────────────── 3. Editar ─────────────────────────
-- Só os dados do contrato que não mexem no dinheiro (descrição, banco, cédula, linha, finalidade, garantias, tipo).
-- Valor, taxa, prazo e datas se corrigem cancelando (se nenhuma parcela foi paga) e contratando de novo.
CREATE OR REPLACE FUNCTION public.financeiro_editar_financiamento(p_id uuid, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    f        record;
    v_desc   text := btrim(COALESCE(p_dados->>'descricao', ''));
    v_tipo   text := upper(COALESCE(NULLIF(p_dados->>'tipo', ''), ''));
    v_cedula text := NULLIF(btrim(COALESCE(p_dados->>'numero_cedula', '')), '');
    v_n      int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode editar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(f.fazenda_id); /*pct05-fazenda*/
    IF f.status = 'CANCELADO' THEN RAISE EXCEPTION 'Contrato cancelado não pode ser editado.' USING ERRCODE = '22023'; END IF;
    IF v_desc = '' THEN RAISE EXCEPTION 'Informe a descrição do contrato.' USING ERRCODE = '22023'; END IF;
    IF v_tipo = '' THEN v_tipo := f.tipo; END IF;
    IF v_tipo NOT IN ('CUSTEIO', 'INVESTIMENTO', 'CPR', 'OUTRO') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;

    UPDATE public.financiamentos
       SET descricao = v_desc, tipo = v_tipo,
           instituicao   = NULLIF(btrim(COALESCE(p_dados->>'instituicao', '')), ''),
           numero_cedula = v_cedula,
           linha_credito = NULLIF(btrim(COALESCE(p_dados->>'linha_credito', '')), ''),
           finalidade    = NULLIF(btrim(COALESCE(p_dados->>'finalidade', '')), ''),
           garantias     = NULLIF(btrim(COALESCE(p_dados->>'garantias', '')), '')
     WHERE id = p_id;

    -- as parcelas em aberto acompanham o nome do contrato e a cédula; as pagas ficam como foram baixadas
    PERFORM set_config('app.origem_titulo', '1', true);
    UPDATE public.contas_pagar c
       SET descricao = left(v_desc, 160) || CASE WHEN c.descricao LIKE '% — juros da carência %' THEN ' — juros da carência ' ELSE ' — parcela ' END
                       || COALESCE(c.parcela_num::text, '?') || '/' || COALESCE(c.parcela_total::text, '?'),
           documento = v_cedula
     WHERE c.financiamento_id = p_id AND c.tenant_id = v_tenant AND upper(COALESCE(c.status, '')) = 'PENDENTE'
       AND c.parcela_num IS NOT NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    PERFORM set_config('app.origem_titulo', '', true);
    RETURN jsonb_build_object('financiamento_id', p_id, 'parcelas_atualizadas', v_n);
END $function$;

-- ───────────────────────── 4. Cancelar ─────────────────────────
CREATE OR REPLACE FUNCTION public.financeiro_cancelar_financiamento(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    f        record;
    m        record;
    v_n      int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(f.fazenda_id); /*pct05-fazenda*/
    IF f.status <> 'ATIVO' THEN
        RAISE EXCEPTION 'Só se cancela contrato ativo (situação atual: %).', lower(f.status) USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.contas_pagar c
                WHERE c.financiamento_id = p_id AND (upper(COALESCE(c.status, '')) = 'PAGO' OR COALESCE(c.valor_pago, 0) > 0))
       OR EXISTS (SELECT 1 FROM public.titulos_baixas b JOIN public.contas_pagar c ON c.id = b.titulo_id AND b.titulo_tipo = 'PAGAR'
                   WHERE c.financiamento_id = p_id AND NOT b.estornada) THEN
        RAISE EXCEPTION 'Há parcela paga neste contrato. Estorne as baixas em Contas a Pagar antes de cancelar, ou use a liquidação antecipada.' USING ERRCODE = '22023';
    END IF;

    SELECT mv.* INTO m FROM public.movimentos_bancarios mv
     WHERE mv.tenant_id = v_tenant AND mv.financiamento_id = p_id AND mv.origem = 'FINANCIAMENTO'
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
     ORDER BY mv.created_at DESC LIMIT 1;
    IF FOUND THEN
        PERFORM set_config('app.fin_saldo', '1', true);
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, estorno_de, financiamento_id)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, 'DEBITO', m.valor,
                left('Estorno da liberação de crédito: ' || f.descricao || ' — ' || v_motivo, 300), 'ESTORNO', m.id, p_id);
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual - m.valor, 2) WHERE id = m.conta_bancaria_id;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;

    PERFORM set_config('app.origem_titulo', '1', true);
    UPDATE public.contas_pagar SET status = 'CANCELADO'
     WHERE financiamento_id = p_id AND tenant_id = v_tenant AND upper(COALESCE(status, '')) = 'PENDENTE';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    PERFORM set_config('app.origem_titulo', '', true);

    UPDATE public.financiamentos SET status = 'CANCELADO', cancelado_em = now(), cancelado_motivo = v_motivo WHERE id = p_id;
    RETURN jsonb_build_object('financiamento_id', p_id, 'parcelas_canceladas', v_n, 'liberacao_estornada', m.id IS NOT NULL, 'valor', COALESCE(m.valor, 0));
END $function$;

-- ───────────────────────── 5. Liquidar antes do prazo ─────────────────────────
-- Cancela as parcelas em aberto e baixa, na conta e na data informadas, o valor negociado com o banco.
-- Do valor pago, o que cobre o principal em aberto é amortização; o que passa disso é juro (despesa).
CREATE OR REPLACE FUNCTION public.financeiro_liquidar_financiamento(p_id uuid, p_data date, p_valor numeric, p_conta uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    f        record;
    v_princ  numeric;
    v_am     numeric;
    v_ju     numeric;
    v_abertas int;
    v_cat    uuid;
    v_tit    uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode liquidar crédito no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 OR p_data IS NULL OR p_conta IS NULL THEN
        RAISE EXCEPTION 'Informe a data, o valor negociado e a conta de onde sai o pagamento.' USING ERRCODE = '22023';
    END IF;
    IF p_data > v_hoje THEN RAISE EXCEPTION 'A data do pagamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta bancária inválida.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO f FROM public.financiamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM auth_helpers.exige_fazenda(f.fazenda_id); /*pct05-fazenda*/
    IF f.status <> 'ATIVO' THEN
        RAISE EXCEPTION 'Só se liquida contrato ativo (situação atual: %).', lower(f.status) USING ERRCODE = '22023';
    END IF;

    SELECT count(*), COALESCE(sum(COALESCE(c.valor_amortizacao, c.valor_total)), 0)
      INTO v_abertas, v_princ
      FROM public.contas_pagar c
     WHERE c.financiamento_id = p_id AND c.tenant_id = v_tenant AND upper(COALESCE(c.status, '')) = 'PENDENTE';
    IF v_abertas = 0 THEN RAISE EXCEPTION 'Este contrato não tem parcela em aberto.' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM public.contas_pagar c
                WHERE c.financiamento_id = p_id AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND COALESCE(c.valor_pago, 0) > 0) THEN
        RAISE EXCEPTION 'Há parcela com baixa parcial. Estorne ou conclua essa baixa em Contas a Pagar antes de liquidar.' USING ERRCODE = '22023';
    END IF;

    v_am := least(v_valor, v_princ);
    v_ju := round(v_valor - v_am, 2);
    v_cat := public.fn_categoria_financeira(v_tenant, 'Financiamentos', '#7c3aed');

    PERFORM set_config('app.origem_titulo', '1', true);
    UPDATE public.contas_pagar SET status = 'CANCELADO'
     WHERE financiamento_id = p_id AND tenant_id = v_tenant AND upper(COALESCE(status, '')) = 'PENDENTE';
    PERFORM set_config('app.origem_titulo', '', true);

    INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id,
                                     metodo_pagamento, centro_custo, financiamento_id, data_emissao, documento, valor_juros, valor_amortizacao)
    VALUES (v_tenant, f.fazenda_id, left('Liquidação antecipada — ' || f.descricao, 190), v_valor, p_data, 'PENDENTE', v_cat,
            'Débito em conta', 'administrativo', p_id, p_data, f.numero_cedula, v_ju, round(v_am, 2))
    RETURNING id INTO v_tit;
    PERFORM public.financeiro_baixar_titulos('PAGAR', ARRAY[v_tit], p_conta, p_data, 0, 0);

    UPDATE public.financiamentos SET status = 'LIQUIDADO', liquidado_em = p_data, liquidado_valor = v_valor WHERE id = p_id;
    RETURN jsonb_build_object('financiamento_id', p_id, 'parcelas_canceladas', v_abertas, 'titulo_id', v_tit,
                              'valor', v_valor, 'amortizacao', round(v_am, 2), 'juros', v_ju);
END $function$;

-- ───────────────────────── 6. Permissões das funções ─────────────────────────
REVOKE ALL ON FUNCTION public.financeiro_contratar_financiamento(jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_editar_financiamento(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_cancelar_financiamento(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_liquidar_financiamento(uuid, date, numeric, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_contratar_financiamento(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_editar_financiamento(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_cancelar_financiamento(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_liquidar_financiamento(uuid, date, numeric, uuid) TO authenticated;

-- ───────────────────────── 7. DRE: juros reais da parcela ─────────────────────────
CREATE OR REPLACE FUNCTION public.financeiro_dre(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid, p_regime text DEFAULT 'COMPETENCIA'::text, p_centro_custo text DEFAULT NULL::text)
 RETURNS TABLE(grupo text, linha text, mes date, valor numeric, qtd bigint, sem_categoria boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t  uuid := auth_helpers.get_tenant_efetivo();
    v_r  text := upper(COALESCE(p_regime, 'COMPETENCIA'));
    v_cc text := NULLIF(lower(btrim(COALESCE(p_centro_custo, ''))), '');
    -- venda, morte e compra de gado pertencem ao centro de custo da bovinocultura (o mesmo do título do acerto)
    v_bov boolean;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    IF v_r NOT IN ('COMPETENCIA', 'CAIXA') THEN
        RAISE EXCEPTION 'Regime inválido: use competência ou caixa.' USING ERRCODE = '22023';
    END IF;
    v_bov := v_cc IS NULL OR v_cc = 'bovinocultura';

    IF v_r = 'CAIXA' THEN
        RETURN QUERY
        WITH m AS (
            SELECT mb.data, mb.origem, mb.titulo_tipo, t.cat, t.fin, t.centro,
                   CASE WHEN mb.tipo = 'CREDITO' THEN mb.valor ELSE -mb.valor END AS v,
                   COALESCE(t.faz, b.fazenda_id) AS faz
              FROM public.movimentos_bancarios mb
              JOIN public.contas_bancarias b ON b.id = mb.conta_bancaria_id
              LEFT JOIN LATERAL (
                  SELECT k.nome AS cat, cp.financiamento_id IS NOT NULL AS fin, cp.centro_custo AS centro, cp.fazenda_id AS faz
                    FROM public.contas_pagar cp LEFT JOIN public.categorias_sistema k ON k.id = cp.categoria_id
                   WHERE mb.titulo_tipo = 'PAGAR' AND cp.id = mb.titulo_id
                  UNION ALL
                  SELECT k.nome, false, cr.centro_custo, cr.fazenda_id
                    FROM public.contas_receber cr LEFT JOIN public.categorias_sistema k ON k.id = cr.categoria_id
                   WHERE mb.titulo_tipo = 'RECEBER' AND cr.id = mb.titulo_id
              ) t ON true
             WHERE mb.tenant_id = v_t AND mb.data BETWEEN p_inicio AND p_fim
        )
        SELECT x.g, x.l, date_trunc('month', x.data::timestamp)::date, round(sum(x.v), 2), count(*), bool_or(x.sc)
          FROM (
            SELECT CASE WHEN m.titulo_tipo = 'RECEBER' THEN 'RECEITA'
                        WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'FINANCIAMENTO'
                        WHEN m.titulo_tipo = 'PAGAR' THEN 'DESPESA' ELSE 'OUTROS' END AS g,
                   CASE WHEN m.titulo_tipo = 'PAGAR' AND m.fin THEN 'Parcelas de financiamento'
                        WHEN m.titulo_tipo IN ('RECEBER', 'PAGAR') THEN COALESCE(NULLIF(btrim(m.cat), ''), 'Sem categoria')
                        WHEN m.origem ILIKE 'TRANSF%' THEN 'Transferências entre contas'
                        WHEN m.origem ILIKE 'ADIANT%' THEN 'Adiantamentos'
                        WHEN m.origem = 'SALDO_INICIAL' THEN 'Saldo inicial das contas'
                        ELSE 'Ajustes e liberação de crédito' END AS l,
                   m.data,
                   CASE WHEN m.titulo_tipo = 'PAGAR' THEN -m.v ELSE m.v END AS v,
                   m.titulo_tipo IN ('RECEBER', 'PAGAR') AND NOT COALESCE(m.fin, false) AND m.cat IS NULL AS sc
              FROM m
             WHERE (p_fazenda IS NULL OR m.faz = p_fazenda) AND (v_cc IS NULL OR lower(btrim(m.centro)) = v_cc)
          ) x
         GROUP BY 1, 2, 3
        HAVING round(sum(x.v), 2) <> 0;
        RETURN;
    END IF;

    RETURN QUERY
    WITH rom AS (
        SELECT r.acerto_data AS data, COALESCE(r.valor_bruto, 0) + COALESCE(r.valor_bonificacoes, 0) AS bruto,
               COALESCE(r.valor_funrural, 0) AS funrural, COALESCE(r.valor_descontos, 0) AS descontos
          FROM public.romaneios r
         WHERE r.tenant_id = v_t AND r.acerto_em IS NOT NULL AND r.acerto_data BETWEEN p_inicio AND p_fim
           AND r.status NOT ILIKE 'cancelad%' AND v_bov AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
    ), nota AS (
        -- nota com título: receita pelo valor cheio; as retenções aparecem como dedução
        SELECT COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) AS data, COALESCE(n.valor_total, 0) AS bruto,
               COALESCE(n.funrural_retido, 0) + COALESCE(n.iss_retido, 0) + COALESCE(n.irrf_retido, 0) + COALESCE(n.csll_retido, 0)
                   + COALESCE(n.pis_retido, 0) + COALESCE(n.cofins_retido, 0) + COALESCE(n.inss_retido, 0) AS retido,
               t.cat
          FROM public.notas_saida n
          JOIN LATERAL (SELECT max(k.nome) AS cat, count(*) AS n, bool_or(v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc) AS cc
                          FROM public.contas_receber c LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
                         WHERE c.nota_saida_id = n.id AND upper(COALESCE(c.status, '')) <> 'CANCELADO') t ON t.n > 0 AND t.cc
         WHERE n.tenant_id = v_t AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled'
           AND COALESCE(n.data_emissao, (n.created_at AT TIME ZONE 'America/Sao_Paulo')::date) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR n.fazenda_id = p_fazenda)
    ), receber AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat
          FROM public.contas_receber c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO'
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc)
           AND NOT EXISTS (SELECT 1 FROM public.romaneios r WHERE r.id = c.romaneio_id AND r.acerto_em IS NOT NULL AND r.acerto_data IS NOT NULL)
           AND NOT EXISTS (SELECT 1 FROM public.notas_saida n WHERE n.id = c.nota_saida_id AND n.romaneio_id IS NULL AND COALESCE(n.status, '') <> 'canceled')
    ), pagar AS (
        SELECT public.fn_titulo_competencia(c.data_emissao, c.created_at) AS data, COALESCE(c.valor_original, c.valor_total) AS v, k.nome AS cat,
               (c.compra_id IS NOT NULL OR lower(btrim(COALESCE(k.nome, ''))) = 'compra de animais') AS gado,
               -- quanto da nota foi para o estoque (vira custo no consumo)
               COALESCE((SELECT sum(i.valor_total) FILTER (WHERE i.is_storable) / NULLIF(sum(i.valor_total), 0)
                           FROM public.notas_entrada_itens i WHERE i.nota_id = c.nota_entrada_id), 0) AS est
          FROM public.contas_pagar c
          LEFT JOIN public.categorias_sistema k ON k.id = c.categoria_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.financiamento_id IS NULL
           AND public.fn_titulo_competencia(c.data_emissao, c.created_at) BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc)
    ), bicho AS (
        SELECT CASE WHEN upper(a.status) IN ('VENDIDO', 'ABATIDO') THEN COALESCE(r.acerto_data, a.baixa_data) ELSE a.baixa_data END AS data,
               upper(a.status) IN ('VENDIDO', 'ABATIDO') AS venda, COALESCE(a.valor_compra, 0) AS v
          FROM public.animais a
          LEFT JOIN public.romaneios r ON r.id = a.romaneio_id AND r.acerto_em IS NOT NULL
         WHERE a.tenant_id = v_t AND a.deleted_at IS NULL AND v_bov AND (p_fazenda IS NULL OR a.fazenda_id = p_fazenda)
           AND upper(COALESCE(a.status, '')) IN ('VENDIDO', 'ABATIDO', 'MORTO', 'DESCARTADO', 'EXTRAVIADO')
    ), mov AS (
        SELECT m.data_movimentacao AS data,
               CASE WHEN m.tipo = 'ENTRADA' THEN -1 ELSE 1 END * m.quantidade * COALESCE(m.custo_unitario, 0) AS v,
               CASE WHEN m.origem = 'VENDA' THEN 'CUSTO_PRODUTOS'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO', 'out') AND COALESCE(m.origem, '') = 'INVENTARIO' THEN 'PERDA'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') AND public.fn_saida_e_descarte(m.origem_destino, m.motivo) THEN 'PERDA'
                    WHEN m.tipo IN ('SAIDA', 'CONSUMO') AND (m.motivo ILIKE 'ajuste%' OR m.origem_destino ILIKE 'ajuste de esto%') THEN 'PERDA'
                    ELSE 'INSUMO' END AS g,
               CASE WHEN COALESCE(m.origem, '') = 'INVENTARIO' THEN 'Faltas de inventário'
                    WHEN public.fn_saida_e_descarte(m.origem_destino, m.motivo) THEN 'Perdas e vencimentos'
                    ELSE 'Ajustes manuais de estoque (saídas)' END AS lbl,
               COALESCE(k.nome, 'Sem categoria do produto') AS cat
          FROM public.movimentacoes_estoque m
          JOIN public.produtos p ON p.id = m.produto_id
          LEFT JOIN public.categorias_sistema k ON k.id = p.categoria_id
         WHERE m.tenant_id = v_t AND m.deleted_at IS NULL AND m.data_movimentacao BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR m.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(m.centro_custo)) = v_cc)
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%' AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND (
                ((m.tipo IN ('SAIDA', 'CONSUMO') OR (m.tipo = 'out' AND COALESCE(m.origem, '') = 'INVENTARIO'))
                 -- saída estornada não é consumo
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id))
             OR (m.tipo = 'ENTRADA'
                 -- devolução de trato/manejo desfeito reduz o consumo; sobra de inventário e ajuste não são perda negativa
                 AND (m.observacao LIKE 'estorno_trato_id:%' OR m.origem_destino LIKE '[ESTORNO%')
                 AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque x WHERE x.tenant_id = m.tenant_id AND x.observacao = 'estorno_de:' || m.id))
           )
    ), transito AS (
        SELECT (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date AS data,
               (i->>'perda_transito')::numeric * COALESCE((i->>'custo_unitario')::numeric, 0) AS v
          FROM public.transferencias_estoque t CROSS JOIN LATERAL jsonb_array_elements(t.itens) i
         WHERE t.tenant_id = v_t AND t.status = 'RECEBIDA' AND COALESCE((i->>'perda_transito')::numeric, 0) > 0
           AND (t.recebido_em AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR t.origem_fazenda_id = p_fazenda) AND v_cc IS NULL
    ), baixa AS (
        SELECT b.data, b.titulo_tipo, b.juros_multa, b.desconto
          FROM public.titulos_baixas b
          LEFT JOIN public.contas_pagar cp ON b.titulo_tipo = 'PAGAR' AND cp.id = b.titulo_id
          LEFT JOIN public.contas_receber cr ON b.titulo_tipo = 'RECEBER' AND cr.id = b.titulo_id
         WHERE b.tenant_id = v_t AND NOT b.estornada AND b.data BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR COALESCE(cp.fazenda_id, cr.fazenda_id) = p_fazenda)
           AND (v_cc IS NULL OR lower(btrim(COALESCE(cp.centro_custo, cr.centro_custo))) = v_cc)
    ), fin AS (
        -- juro real gravado em cada parcela (valor_juros); parcela sem o dado (contrato antigo) cai na média do contrato (estimativa)
        SELECT c.data_vencimento AS data, COALESCE(c.valor_juros, COALESCE(c.valor_original, c.valor_total) * GREATEST(f.total_a_pagar - f.valor, 0) / NULLIF(f.total_a_pagar, 0)) AS v, (c.valor_juros IS NULL) AS est
          FROM public.contas_pagar c JOIN public.financiamentos f ON f.id = c.financiamento_id
         WHERE c.tenant_id = v_t AND upper(COALESCE(c.status, '')) <> 'CANCELADO' AND c.data_vencimento BETWEEN p_inicio AND p_fim
           AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda) AND (v_cc IS NULL OR lower(btrim(c.centro_custo)) = v_cc)
    ), tudo AS (
        SELECT 'RECEITA' AS g, 'Venda de Animais' AS l, data, bruto AS v, false AS sc FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Funrural sobre a venda de animais', data, funrural, false FROM rom
        UNION ALL SELECT 'DEDUCAO', 'Descontos do frigorífico', data, descontos, false FROM rom
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, bruto, cat IS NULL FROM nota
        UNION ALL SELECT 'DEDUCAO', 'Retenções nas notas de saída', data, retido, false FROM nota
        UNION ALL SELECT 'RECEITA', COALESCE(cat, 'Sem categoria'), data, v, cat IS NULL FROM receber
        UNION ALL SELECT 'CUSTO_ANIMAIS', 'Compra dos animais vendidos', data, v, false FROM bicho WHERE venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT 'PERDA', 'Animais mortos, descartados ou extraviados (valor de compra)', data, v, false FROM bicho WHERE NOT venda AND data BETWEEN p_inicio AND p_fim
        UNION ALL SELECT g, CASE g WHEN 'PERDA' THEN lbl WHEN 'CUSTO_PRODUTOS' THEN 'Produtos vendidos (custo médio)' ELSE cat END, data, v, false FROM mov
        UNION ALL SELECT 'PERDA', 'Perdas em trânsito entre fazendas', data, v, false FROM transito
        UNION ALL SELECT 'DESPESA', COALESCE(cat, 'Sem categoria'), data, v * (1 - est), cat IS NULL AND est < 1 FROM pagar WHERE NOT gado
        UNION ALL SELECT 'INFO', 'Compras de animais no período', data, v, false FROM pagar WHERE gado
        UNION ALL SELECT 'INFO', 'Compras de insumos que foram para o estoque', data, v * est, false FROM pagar WHERE NOT gado AND est > 0
        UNION ALL SELECT 'FIN_DESPESA', 'Juros e multas pagos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', 'Descontos concedidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Juros e multas recebidos', data, juros_multa, false FROM baixa WHERE titulo_tipo = 'RECEBER'
        UNION ALL SELECT 'FIN_RECEITA', 'Descontos obtidos', data, desconto, false FROM baixa WHERE titulo_tipo = 'PAGAR'
        UNION ALL SELECT 'FIN_DESPESA', CASE WHEN est THEN 'Juros de financiamentos (estimado)' ELSE 'Juros de financiamentos' END, data, v, false FROM fin
    )
    SELECT t.g, t.l, date_trunc('month', t.data::timestamp)::date, round(sum(t.v), 2), count(*), bool_or(t.sc)
      FROM tudo t
     WHERE COALESCE(t.v, 0) <> 0
     GROUP BY 1, 2, 3
    HAVING round(sum(t.v), 2) <> 0;
END $function$;

-- ───────────────────────── 8. Fluxo de caixa: rótulo da liberação ─────────────────────────
CREATE OR REPLACE FUNCTION public.financeiro_fluxo_caixa(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_realizado jsonb;
    v_pagar     jsonb;
    v_receber   jsonb;
BEGIN /*pct05-fazenda*/ p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Período inválido: a data final não pode ser anterior à inicial.' USING ERRCODE = '22023';
    END IF;

    -- Realizado: movimentos do extrato (mesmo critério de conta usado no saldo consolidado).
    SELECT COALESCE(jsonb_agg(
               COALESCE(tit.j, '{}'::jsonb) || jsonb_build_object(
                   'id', m.id,
                   'movimento_id', m.id,
                   'titulo_id', CASE WHEN m.titulo_tipo IN ('PAGAR', 'RECEBER') THEN m.titulo_id END,
                   'date', m.data,
                   'ordem', m.data,
                   'atrasado', false,
                   'amount', m.valor,
                   'type', CASE WHEN m.tipo = 'CREDITO' THEN 'inflow' ELSE 'outflow' END,
                   'category', COALESCE(tit.categoria,
                                 CASE m.origem WHEN 'ADIANTAMENTO' THEN 'Adiantamento'
                                               WHEN 'AJUSTE' THEN 'Ajuste de saldo'
                                               WHEN 'FINANCIAMENTO' THEN 'Liberação de crédito'
                                               WHEN 'ESTORNO' THEN 'Estorno'
                                               ELSE 'Sem categoria' END),
                   'description', COALESCE(NULLIF(m.descricao, ''), '---'),
                   'status', 'paid',
                   'origem', m.origem,
                   'entity', CASE m.titulo_tipo WHEN 'PAGAR' THEN 'contas_pagar' WHEN 'RECEBER' THEN 'contas_receber' END
               ) ORDER BY m.data, m.created_at), '[]'::jsonb)
      INTO v_realizado
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias cb ON cb.id = m.conta_bancaria_id
      LEFT JOIN LATERAL (
            SELECT to_jsonb(c) AS j, cs.nome AS categoria
              FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'PAGAR' AND c.id = m.titulo_id
            UNION ALL
            SELECT to_jsonb(c), cs.nome
              FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
             WHERE m.titulo_tipo = 'RECEBER' AND c.id = m.titulo_id
      ) tit ON true
     WHERE m.tenant_id = v_tenant
       AND m.data BETWEEN p_inicio AND LEAST(p_fim, v_hoje)
       AND m.origem NOT IN ('TRANSFERENCIA', 'SALDO_INICIAL')
       AND (p_fazenda IS NULL
            OR cb.fazenda_id = p_fazenda
            OR COALESCE(cb.is_global, false)
            OR (cb.unidade_id IS NOT NULL AND cb.unidade_id = (SELECT f.unidade_id FROM public.fazendas f WHERE f.id = p_fazenda))
            OR (cb.fazenda_id IS NULL AND cb.unidade_id IS NULL));

    -- Previsto: títulos em aberto, vencidos ou a vencer até p_fim. Vencido entra na data de hoje, marcado "atrasado".
    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'outflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_pagar'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_pagar
      FROM public.contas_pagar c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    SELECT COALESCE(jsonb_agg(
               to_jsonb(c) || jsonb_build_object(
                   'id', c.id, 'titulo_id', c.id, 'date', c.data_vencimento,
                   'ordem', GREATEST(c.data_vencimento, v_hoje), 'atrasado', c.data_vencimento < v_hoje,
                   'amount', c.valor_total, 'type', 'inflow',
                   'category', COALESCE(cs.nome, 'Sem categoria'), 'description', COALESCE(NULLIF(c.descricao, ''), '---'),
                   'status', 'pending', 'entity', 'contas_receber'
               ) ORDER BY c.data_vencimento, c.created_at), '[]'::jsonb)
      INTO v_receber
      FROM public.contas_receber c LEFT JOIN public.categorias_sistema cs ON cs.id = c.categoria_id
     WHERE c.tenant_id = v_tenant AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND upper(COALESCE(c.status, '')) = 'PENDENTE' AND c.data_vencimento IS NOT NULL AND c.data_vencimento <= p_fim;

    RETURN v_realizado || v_pagar || v_receber;
END $function$;

NOTIFY pgrst, 'reload schema';
