-- =============================================================================
-- Adiantamentos de clientes e fornecedores - 2026-12-14
-- * Cliente adianta (dinheiro ou barter recebido em especie) -> credito do cliente.
-- * Fornecedor: adiantamento pago -> credito junto ao fornecedor.
-- * A nota fiscal continua CHEIA; o adiantamento e COMPENSADO contra o titulo (sem
--   movimento bancario). Compensacao parcial reduz o valor em aberto do titulo; total
--   baixa o titulo (valor_baixado = 0: nao e dinheiro no caixa).
-- * Adiantamento em dinheiro grava no extrato (movimentos_bancarios, origem ADIANTAMENTO).
-- * Barter recebido (receber_barter) gera adiantamento de cliente automaticamente.
-- * Limite de credito do cliente passa a descontar adiantamentos disponiveis.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>  (NUNCA db push)
-- =============================================================================

-- ---------------------------------------------------------------- extrato aceita a origem
DO $mig$
DECLARE c record;
BEGIN
    FOR c IN SELECT conname FROM pg_constraint
              WHERE conrelid = 'public.movimentos_bancarios'::regclass AND contype = 'c'
                AND (pg_get_constraintdef(oid) ILIKE '%origem%' OR pg_get_constraintdef(oid) ILIKE '%titulo_tipo%') LOOP
        EXECUTE format('ALTER TABLE public.movimentos_bancarios DROP CONSTRAINT %I', c.conname);
    END LOOP;
END
$mig$;
ALTER TABLE public.movimentos_bancarios ADD CONSTRAINT movimentos_bancarios_origem_check
    CHECK (origem IN ('PAGAR', 'RECEBER', 'AJUSTE', 'SALDO_INICIAL', 'ESTORNO', 'ADIANTAMENTO'));
ALTER TABLE public.movimentos_bancarios ADD CONSTRAINT movimentos_bancarios_titulo_tipo_check
    CHECK (titulo_tipo IN ('PAGAR', 'RECEBER', 'ADIANTAMENTO'));

-- ---------------------------------------------------------------- tabelas
CREATE TABLE IF NOT EXISTS public.adiantamentos (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id        uuid REFERENCES public.fazendas(id),
    parceiro_id       uuid NOT NULL REFERENCES public.parceiros(id),
    tipo              text NOT NULL CHECK (tipo IN ('CLIENTE', 'FORNECEDOR')),
    origem            text NOT NULL DEFAULT 'DINHEIRO' CHECK (origem IN ('DINHEIRO', 'BARTER', 'OUTRO')),
    valor             numeric(14,2) NOT NULL CHECK (valor > 0),
    valor_utilizado   numeric(14,2) NOT NULL DEFAULT 0 CHECK (valor_utilizado >= 0),
    data              date NOT NULL DEFAULT CURRENT_DATE,
    conta_bancaria_id uuid REFERENCES public.contas_bancarias(id),
    movimento_id      uuid REFERENCES public.movimentos_bancarios(id),
    contrato_id       uuid REFERENCES public.contratos(id),
    barter_id         uuid REFERENCES public.contratos_barter(id),
    descricao         text,
    status            text NOT NULL DEFAULT 'ABERTO' CHECK (status IN ('ABERTO', 'QUITADO', 'CANCELADO')),
    cancelado_motivo  text,
    created_by        uuid DEFAULT auth.uid(),
    created_at        timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT chk_adiant_saldo CHECK (valor_utilizado <= valor)
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_adiantamento_barter ON public.adiantamentos (barter_id) WHERE barter_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_adiantamentos_parceiro ON public.adiantamentos (tenant_id, tipo, parceiro_id, status);

CREATE TABLE IF NOT EXISTS public.adiantamentos_compensacoes (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id        uuid NOT NULL REFERENCES public.tenants(id),
    adiantamento_id  uuid NOT NULL REFERENCES public.adiantamentos(id),
    titulo_tipo      text NOT NULL CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id        uuid NOT NULL,
    valor            numeric(14,2) NOT NULL CHECK (valor > 0),
    quitou_titulo    boolean NOT NULL DEFAULT false,
    data             date NOT NULL DEFAULT CURRENT_DATE,
    estornada        boolean NOT NULL DEFAULT false,
    estornada_motivo text,
    created_by       uuid DEFAULT auth.uid(),
    created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_adiant_comp_titulo ON public.adiantamentos_compensacoes (titulo_tipo, titulo_id) WHERE NOT estornada;
CREATE INDEX IF NOT EXISTS idx_adiant_comp_adiant ON public.adiantamentos_compensacoes (adiantamento_id);

ALTER TABLE public.adiantamentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.adiantamentos_compensacoes ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record; t text;
BEGIN
    FOREACH t IN ARRAY ARRAY['adiantamentos', 'adiantamentos_compensacoes'] LOOP
        FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
            EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
        END LOOP;
        EXECUTE format($p$CREATE POLICY %I ON public.%I FOR SELECT TO authenticated
            USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','read')))$p$,
            t || '_select', t);
    END LOOP;
END
$mig$;
-- escrita so pelas funcoes SECURITY DEFINER
REVOKE ALL ON public.adiantamentos, public.adiantamentos_compensacoes FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.adiantamentos, public.adiantamentos_compensacoes FROM authenticated;

DROP TRIGGER IF EXISTS tr_audit_elite ON public.adiantamentos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.adiantamentos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.adiantamentos_compensacoes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.adiantamentos_compensacoes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- Titulo quitado por adiantamento so volta a pendente estornando a compensacao.
CREATE OR REPLACE FUNCTION public.fn_titulo_quitado_por_adiantamento() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE v_tipo text := CASE TG_TABLE_NAME WHEN 'contas_pagar' THEN 'PAGAR' ELSE 'RECEBER' END;
BEGIN
    IF TG_OP = 'UPDATE' AND upper(COALESCE(NEW.status, '')) = 'PENDENTE' AND upper(COALESCE(OLD.status, '')) IN ('PAGO', 'RECEBIDO')
       AND COALESCE(current_setting('app.adiant_estorno', true), '') <> '1'
       AND EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes c
                    WHERE c.titulo_tipo = v_tipo AND c.titulo_id = OLD.id AND c.quitou_titulo AND NOT c.estornada) THEN
        RAISE EXCEPTION 'TITULO_QUITADO_POR_ADIANTAMENTO: este título foi quitado por compensação de adiantamento. Estorne a compensação.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_titulo_quitado_adiant ON public.contas_pagar;
CREATE TRIGGER trg_titulo_quitado_adiant BEFORE UPDATE ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_quitado_por_adiantamento();
DROP TRIGGER IF EXISTS trg_titulo_quitado_adiant ON public.contas_receber;
CREATE TRIGGER trg_titulo_quitado_adiant BEFORE UPDATE ON public.contas_receber
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_quitado_por_adiantamento();

-- ---------------------------------------------------------------- registrar (dinheiro)
CREATE OR REPLACE FUNCTION public.registrar_adiantamento(
    p_parceiro uuid, p_tipo text, p_valor numeric, p_data date, p_conta uuid,
    p_descricao text DEFAULT NULL, p_contrato uuid DEFAULT NULL, p_fazenda uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_id     uuid := gen_random_uuid();
    v_mov    uuid := gen_random_uuid();
    v_nome   text;
BEGIN
    IF v_tipo NOT IN ('CLIENTE', 'FORNECEDOR') THEN RAISE EXCEPTION 'Tipo de adiantamento inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode registrar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor do adiantamento deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data do adiantamento não pode ser futura.' USING ERRCODE = '22023'; END IF;
    SELECT nome INTO v_nome FROM public.parceiros WHERE id = p_parceiro AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Cliente/fornecedor não encontrado.' USING ERRCODE = '23503'; END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) do adiantamento.' USING ERRCODE = '22023'; END IF;
    IF p_contrato IS NOT NULL THEN
        PERFORM 1 FROM public.contratos WHERE id = p_contrato AND tenant_id = v_tenant;
        IF NOT FOUND THEN RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '23503'; END IF;
    END IF;

    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (id, tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_mov, v_tenant, p_conta, v_data, CASE WHEN v_tipo = 'CLIENTE' THEN 'CREDITO' ELSE 'DEBITO' END, v_valor,
            left(CASE WHEN v_tipo = 'CLIENTE' THEN 'Adiantamento recebido: ' ELSE 'Adiantamento pago: ' END || COALESCE(v_nome, 'parceiro'), 200),
            'ADIANTAMENTO', 'ADIANTAMENTO', v_id);
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'CLIENTE' THEN v_valor ELSE -v_valor END, 2)
     WHERE id = p_conta;
    PERFORM set_config('app.fin_saldo', '', true);

    INSERT INTO public.adiantamentos (id, tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, conta_bancaria_id, movimento_id, contrato_id, descricao)
    VALUES (v_id, v_tenant, p_fazenda, p_parceiro, v_tipo, 'DINHEIRO', v_valor, v_data, p_conta, v_mov, p_contrato, NULLIF(btrim(p_descricao), ''));
    RETURN jsonb_build_object('id', v_id, 'valor', v_valor);
END $$;

-- ---------------------------------------------------------------- cancelar
CREATE OR REPLACE FUNCTION public.cancelar_adiantamento(p_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    a        public.adiantamentos%ROWTYPE;
    m        public.movimentos_bancarios%ROWTYPE;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status = 'CANCELADO' THEN RAISE EXCEPTION 'Adiantamento já cancelado.' USING ERRCODE = '22023'; END IF;
    IF a.valor_utilizado > 0 THEN
        RAISE EXCEPTION 'Este adiantamento já foi compensado (R$ %). Estorne as compensações antes de cancelar.', public.fmt_brl(a.valor_utilizado) USING ERRCODE = '22023';
    END IF;
    IF a.origem = 'BARTER' THEN
        RAISE EXCEPTION 'Adiantamento de barter nasce do recebimento da contrapartida e não pode ser cancelado aqui.' USING ERRCODE = '22023';
    END IF;

    IF a.movimento_id IS NOT NULL THEN
        SELECT * INTO m FROM public.movimentos_bancarios WHERE id = a.movimento_id;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        PERFORM set_config('app.fin_saldo', '1', true);
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de adiantamento — ' || v_motivo, 300), 'ESTORNO', 'ADIANTAMENTO', a.id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        PERFORM set_config('app.fin_saldo', '', true);
    END IF;
    UPDATE public.adiantamentos SET status = 'CANCELADO', cancelado_motivo = v_motivo WHERE id = a.id;
    RETURN jsonb_build_object('cancelado', true);
END $$;

-- ---------------------------------------------------------------- compensar
CREATE OR REPLACE FUNCTION public.compensar_adiantamento(
    p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tt     text := upper(COALESCE(p_titulo_tipo, ''));
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    a        public.adiantamentos%ROWTYPE;
    t        record;
    v_resta  numeric;
    v_quita  boolean;
    v_parc   uuid;
BEGIN
    IF v_tt NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode compensar adiantamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'O valor a compensar deve ser maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje THEN RAISE EXCEPTION 'A data da compensação não pode ser futura.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO a FROM public.adiantamentos WHERE id = p_adiantamento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Adiantamento não encontrado.' USING ERRCODE = '23503'; END IF;
    IF a.status <> 'ABERTO' THEN RAISE EXCEPTION 'Este adiantamento não tem saldo (situação: %).', lower(a.status) USING ERRCODE = '22023'; END IF;
    IF (a.tipo = 'CLIENTE') <> (v_tt = 'RECEBER') THEN
        RAISE EXCEPTION 'Adiantamento de % só compensa título a %.', lower(a.tipo), CASE WHEN a.tipo = 'CLIENTE' THEN 'receber' ELSE 'pagar' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(a.valor - a.valor_utilizado, 2) THEN
        RAISE EXCEPTION 'O valor excede o saldo do adiantamento (saldo R$ %).', public.fmt_brl(a.valor - a.valor_utilizado) USING ERRCODE = '22023';
    END IF;

    IF v_tt = 'RECEBER' THEN
        SELECT id, descricao, valor_total, status, cliente_id AS parceiro INTO t FROM public.contas_receber WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT id, descricao, valor_total, status, fornecedor_id AS parceiro INTO t FROM public.contas_pagar WHERE id = p_titulo AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título está % e não pode receber compensação.', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;
    IF t.parceiro IS DISTINCT FROM a.parceiro_id THEN
        RAISE EXCEPTION 'O título pertence a outro %.', CASE WHEN a.tipo = 'CLIENTE' THEN 'cliente' ELSE 'fornecedor' END USING ERRCODE = '22023';
    END IF;
    IF v_valor > round(t.valor_total, 2) THEN
        RAISE EXCEPTION 'O valor excede o em aberto do título (R$ %).', public.fmt_brl(t.valor_total) USING ERRCODE = '22023';
    END IF;

    v_resta := round(t.valor_total - v_valor, 2);
    v_quita := v_resta = 0;
    PERFORM set_config('app.fin_baixa', '1', true);
    IF v_tt = 'RECEBER' THEN
        IF v_quita THEN
            UPDATE public.contas_receber SET status = 'RECEBIDO', data_recebimento = (v_data::text || ' 12:00:00-03')::timestamptz,
                   valor_baixado = 0, valor_total = v_valor WHERE id = p_titulo;
        ELSE
            UPDATE public.contas_receber SET valor_total = v_resta WHERE id = p_titulo;
        END IF;
    ELSE
        IF v_quita THEN
            UPDATE public.contas_pagar SET status = 'PAGO', data_pagamento = (v_data::text || ' 12:00:00-03')::timestamptz,
                   valor_baixado = 0, valor_total = v_valor WHERE id = p_titulo;
        ELSE
            UPDATE public.contas_pagar SET valor_total = v_resta WHERE id = p_titulo;
        END IF;
    END IF;
    PERFORM set_config('app.fin_baixa', '', true);

    INSERT INTO public.adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
    VALUES (v_tenant, a.id, v_tt, p_titulo, v_valor, v_quita, v_data) RETURNING id INTO v_parc;
    UPDATE public.adiantamentos
       SET valor_utilizado = round(valor_utilizado + v_valor, 2),
           status = CASE WHEN round(valor_utilizado + v_valor, 2) >= valor THEN 'QUITADO' ELSE 'ABERTO' END
     WHERE id = a.id;
    RETURN jsonb_build_object('compensacao', v_parc, 'titulo_quitado', v_quita, 'resta_titulo', v_resta,
                              'saldo_adiantamento', round(a.valor - a.valor_utilizado - v_valor, 2));
END $$;

-- ---------------------------------------------------------------- estornar compensacao
CREATE OR REPLACE FUNCTION public.estornar_compensacao(p_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    c        public.adiantamentos_compensacoes%ROWTYPE;
    a        public.adiantamentos%ROWTYPE;
    v_st     text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar compensações.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO c FROM public.adiantamentos_compensacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Compensação não encontrada.' USING ERRCODE = '23503'; END IF;
    IF c.estornada THEN RAISE EXCEPTION 'Compensação já estornada.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = c.adiantamento_id FOR UPDATE;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.adiant_estorno', '1', true);
    IF c.titulo_tipo = 'RECEBER' THEN
        SELECT status INTO v_st FROM public.contas_receber WHERE id = c.titulo_id FOR UPDATE;
        IF c.quitou_titulo THEN
            UPDATE public.contas_receber SET status = 'PENDENTE', data_recebimento = NULL, valor_baixado = NULL WHERE id = c.titulo_id;
        ELSE
            IF upper(COALESCE(v_st, '')) <> 'PENDENTE' THEN
                RAISE EXCEPTION 'O título já foi baixado depois da compensação. Estorne a baixa do título antes.' USING ERRCODE = '22023';
            END IF;
            UPDATE public.contas_receber SET valor_total = round(valor_total + c.valor, 2) WHERE id = c.titulo_id;
        END IF;
    ELSE
        SELECT status INTO v_st FROM public.contas_pagar WHERE id = c.titulo_id FOR UPDATE;
        IF c.quitou_titulo THEN
            UPDATE public.contas_pagar SET status = 'PENDENTE', data_pagamento = NULL, valor_baixado = NULL WHERE id = c.titulo_id;
        ELSE
            IF upper(COALESCE(v_st, '')) <> 'PENDENTE' THEN
                RAISE EXCEPTION 'O título já foi baixado depois da compensação. Estorne a baixa do título antes.' USING ERRCODE = '22023';
            END IF;
            UPDATE public.contas_pagar SET valor_total = round(valor_total + c.valor, 2) WHERE id = c.titulo_id;
        END IF;
    END IF;
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.adiant_estorno', '', true);

    UPDATE public.adiantamentos_compensacoes SET estornada = true, estornada_motivo = v_motivo WHERE id = c.id;
    UPDATE public.adiantamentos SET valor_utilizado = round(valor_utilizado - c.valor, 2), status = 'ABERTO' WHERE id = a.id AND status <> 'CANCELADO';
    RETURN jsonb_build_object('estornada', true, 'valor', c.valor);
END $$;

-- ---------------------------------------------------------------- saldo por parceiro
CREATE OR REPLACE FUNCTION public.adiantamentos_saldo(p_parceiro uuid, p_tipo text)
RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
    SELECT COALESCE(SUM(valor - valor_utilizado), 0)
      FROM public.adiantamentos
     WHERE parceiro_id = p_parceiro AND tipo = upper(p_tipo) AND status = 'ABERTO'
       AND tenant_id = auth_helpers.get_auth_tenant()
$$;

-- ---------------------------------------------------------------- credito do cliente desconta adiantamentos
CREATE OR REPLACE FUNCTION public.verificar_credito_cliente(p_cliente uuid, p_valor numeric)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $f$
DECLARE
    v_limite  numeric;
    v_aberto  numeric;
    v_vencido numeric;
    v_adiant  numeric;
BEGIN
    SELECT limite_credito INTO v_limite FROM public.parceiros WHERE id = p_cliente AND tenant_id = auth_helpers.get_auth_tenant();
    SELECT COALESCE(SUM(valor_total), 0),
           COALESCE(SUM(valor_total) FILTER (WHERE data_vencimento < CURRENT_DATE), 0)
      INTO v_aberto, v_vencido
      FROM public.contas_receber
     WHERE cliente_id = p_cliente AND status = 'PENDENTE' AND tenant_id = auth_helpers.get_auth_tenant();
    SELECT COALESCE(SUM(valor - valor_utilizado), 0) INTO v_adiant
      FROM public.adiantamentos
     WHERE parceiro_id = p_cliente AND tipo = 'CLIENTE' AND status = 'ABERTO' AND tenant_id = auth_helpers.get_auth_tenant();
    RETURN jsonb_build_object(
        'limite', v_limite,
        'em_aberto', v_aberto,
        'vencido', v_vencido,
        'adiantamentos', v_adiant,
        'novo', p_valor,
        'excede', v_limite IS NOT NULL AND GREATEST(v_aberto - v_adiant, 0) + COALESCE(p_valor, 0) > v_limite
    );
END
$f$;
GRANT EXECUTE ON FUNCTION public.verificar_credito_cliente(uuid, numeric) TO authenticated;

-- ---------------------------------------------------------------- barter recebido vira adiantamento do cliente
CREATE OR REPLACE FUNCTION public.receber_barter(p_id uuid, p_deposito uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $f$
DECLARE
    b public.contratos_barter%ROWTYPE;
    c public.contratos%ROWTYPE;
    v_valor numeric;
    v_adiant uuid;
BEGIN
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não pode registrar o recebimento da contrapartida.';
    END IF;
    SELECT * INTO b FROM public.contratos_barter WHERE id = p_id AND tenant_id = auth_helpers.get_auth_tenant() FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Contrapartida não encontrada.';
    END IF;
    IF b.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Esta contrapartida não está pendente (status %).', lower(b.status);
    END IF;
    SELECT * INTO c FROM public.contratos WHERE id = b.contrato_id;
    v_valor := round(b.quantidade * b.valor_unitario, 2);

    IF b.produto_id IS NOT NULL THEN
        IF p_deposito IS NULL THEN
            RAISE EXCEPTION 'Informe o depósito onde a contrapartida será recebida.';
        END IF;
        INSERT INTO public.movimentacoes_estoque
            (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, custo_total,
             origem_destino, observacao)
        VALUES (b.tenant_id, c.fazenda_id, b.produto_id, p_deposito, 'ENTRADA', b.quantidade, b.valor_unitario,
                v_valor,
                'Barter contrato ' || COALESCE(c.numero_contrato, left(c.id::text, 8)) || ' #' || left(b.id::text, 8),
                'Contrapartida em espécie: ' || b.descricao);
    END IF;

    UPDATE public.contratos_barter
       SET status = 'RECEBIDO', recebido_em = now(), deposito_id = p_deposito
     WHERE id = b.id;

    -- Crédito do cliente (sem movimento bancário): compensa contra os títulos a receber do contrato.
    IF c.cliente_id IS NOT NULL AND v_valor > 0 THEN
        INSERT INTO public.adiantamentos (tenant_id, fazenda_id, parceiro_id, tipo, origem, valor, data, contrato_id, barter_id, descricao)
        VALUES (b.tenant_id, c.fazenda_id, c.cliente_id, 'CLIENTE', 'BARTER', v_valor,
                (now() AT TIME ZONE 'America/Sao_Paulo')::date, c.id, b.id,
                'Barter: ' || b.descricao || ' (contrato ' || COALESCE(c.numero_contrato, left(c.id::text, 8)) || ')')
        RETURNING id INTO v_adiant;
    END IF;

    RETURN jsonb_build_object('id', b.id, 'estoque', b.produto_id IS NOT NULL, 'adiantamento', v_adiant, 'valor', v_valor);
END
$f$;
GRANT EXECUTE ON FUNCTION public.receber_barter(uuid, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.registrar_adiantamento(uuid, text, numeric, date, uuid, text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.cancelar_adiantamento(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.compensar_adiantamento(uuid, text, uuid, numeric, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.estornar_compensacao(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.adiantamentos_saldo(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_adiantamento(uuid, text, numeric, date, uuid, text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancelar_adiantamento(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.compensar_adiantamento(uuid, text, uuid, numeric, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.estornar_compensacao(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.adiantamentos_saldo(uuid, text) TO authenticated;

NOTIFY pgrst, 'reload schema';
DO $$
DECLARE
    v_user   CONSTANT UUID := '4e46f198-1c90-4356-81cd-9a13492ff61c';
    v_tenant CONSTANT UUID := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_cli uuid; v_for uuid; v_conta uuid; v_r1 uuid; v_r2 uuid; v_p1 uuid; v_ad uuid; v_adf uuid; v_comp uuid; v_comp2 uuid;
    v_out text := ''; v_j jsonb; v_x numeric; v_s text;
BEGIN
    PERFORM set_config('request.jwt.claim.sub', v_user::text, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_user, 'role', 'authenticated')::text, true);
    INSERT INTO parceiros (tenant_id, nome, limite_credito) VALUES (v_tenant, 'ZZAD cliente', 10000) RETURNING id INTO v_cli;
    INSERT INTO parceiros (tenant_id, nome) VALUES (v_tenant, 'ZZAD fornecedor') RETURNING id INTO v_for;
    INSERT INTO contas_bancarias (tenant_id, banco, conta, saldo_atual) VALUES (v_tenant, 'ZZAD', 'ZZAD conta', 1000) RETURNING id INTO v_conta;
    INSERT INTO contas_receber (tenant_id, cliente_id, descricao, valor_total, data_vencimento) VALUES (v_tenant, v_cli, 'ZZAD t1', 1000, CURRENT_DATE+5) RETURNING id INTO v_r1;
    INSERT INTO contas_receber (tenant_id, cliente_id, descricao, valor_total, data_vencimento) VALUES (v_tenant, v_cli, 'ZZAD t2', 500, CURRENT_DATE+5) RETURNING id INTO v_r2;
    INSERT INTO contas_pagar (tenant_id, fornecedor_id, descricao, valor_total, data_vencimento) VALUES (v_tenant, v_for, 'ZZAD p1', 800, CURRENT_DATE+5) RETURNING id INTO v_p1;
    PERFORM set_config('role', 'authenticated', true);

    v_j := registrar_adiantamento(v_cli, 'CLIENTE', 1200, CURRENT_DATE, v_conta, 'teste');
    v_ad := (v_j->>'id')::uuid;
    SELECT saldo_atual INTO v_x FROM contas_bancarias WHERE id = v_conta; v_out := v_out || 'saldo apos adiant cliente (esp 2200): ' || v_x || E'\n';
    v_out := v_out || 'credito: ' || verificar_credito_cliente(v_cli, 0)::text || E'\n';
    -- compensação parcial
    v_j := compensar_adiantamento(v_ad, 'RECEBER', v_r1, 700); v_comp := (v_j->>'compensacao')::uuid;
    SELECT valor_total INTO v_x FROM contas_receber WHERE id = v_r1; v_out := v_out || 'r1 apos parcial (esp 300): ' || v_x || ' ' || v_j::text || E'\n';
    -- compensação total do restante (500 saldo) em r2 -> quita r2
    v_j := compensar_adiantamento(v_ad, 'RECEBER', v_r2, 500); v_comp2 := (v_j->>'compensacao')::uuid;
    SELECT status||'/'||valor_baixado INTO v_s FROM contas_receber WHERE id = v_r2; v_out := v_out || 'r2 (esp RECEBIDO/0): ' || v_s || E'\n';
    SELECT status INTO v_s FROM adiantamentos WHERE id = v_ad; v_out := v_out || 'adiant (esp QUITADO): ' || v_s || E'\n';
    SELECT saldo_atual INTO v_x FROM contas_bancarias WHERE id = v_conta; v_out := v_out || 'saldo conta inalterado (esp 2200): ' || v_x || E'\n';
    -- barreiras
    BEGIN PERFORM compensar_adiantamento(v_ad, 'RECEBER', v_r1, 1); v_out := v_out || 'FALHA: compensou sem saldo' || E'\n'; EXCEPTION WHEN OTHERS THEN v_out := v_out || 'sem saldo barrado: ' || SQLERRM || E'\n'; END;
    BEGIN PERFORM cancelar_adiantamento(v_ad, 'teste cancelar'); v_out := v_out || 'FALHA: cancelou usado' || E'\n'; EXCEPTION WHEN OTHERS THEN v_out := v_out || 'cancelar usado barrado: ' || SQLERRM || E'\n'; END;
    BEGIN PERFORM financeiro_estornar_baixa('RECEBER', v_r2, 'teste estorno'); v_out := v_out || 'FALHA: estornou titulo quitado por adiant' || E'\n'; EXCEPTION WHEN OTHERS THEN v_out := v_out || 'estorno direto barrado: ' || SQLERRM || E'\n'; END;
    BEGIN PERFORM compensar_adiantamento(v_adf, 'PAGAR', v_p1, 1); EXCEPTION WHEN OTHERS THEN NULL; END;
    -- estornos
    PERFORM estornar_compensacao(v_comp2, 'estorno teste');
    SELECT status||'/'||valor_total INTO v_s FROM contas_receber WHERE id = v_r2; v_out := v_out || 'r2 apos estorno (esp PENDENTE/500): ' || v_s || E'\n';
    PERFORM estornar_compensacao(v_comp, 'estorno teste');
    SELECT valor_total INTO v_x FROM contas_receber WHERE id = v_r1; v_out := v_out || 'r1 apos estorno (esp 1000): ' || v_x || E'\n';
    SELECT valor_utilizado INTO v_x FROM adiantamentos WHERE id = v_ad; v_out := v_out || 'utilizado (esp 0): ' || v_x || E'\n';
    -- cancelar adiantamento -> estorno no extrato
    PERFORM cancelar_adiantamento(v_ad, 'cancelamento teste');
    SELECT saldo_atual INTO v_x FROM contas_bancarias WHERE id = v_conta; v_out := v_out || 'saldo apos cancelar (esp 1000): ' || v_x || E'\n';
    -- fornecedor
    v_j := registrar_adiantamento(v_for, 'FORNECEDOR', 300, CURRENT_DATE, v_conta, 'adiant forn'); v_adf := (v_j->>'id')::uuid;
    SELECT saldo_atual INTO v_x FROM contas_bancarias WHERE id = v_conta; v_out := v_out || 'saldo apos adiant forn (esp 700): ' || v_x || E'\n';
    BEGIN PERFORM compensar_adiantamento(v_adf, 'RECEBER', v_r1, 10); v_out := v_out || 'FALHA: tipo cruzado' || E'\n'; EXCEPTION WHEN OTHERS THEN v_out := v_out || 'tipo cruzado barrado: ' || SQLERRM || E'\n'; END;
    v_j := compensar_adiantamento(v_adf, 'PAGAR', v_p1, 300);
    SELECT valor_total INTO v_x FROM contas_pagar WHERE id = v_p1; v_out := v_out || 'p1 apos comp forn (esp 500): ' || v_x || E'\n';
    v_out := v_out || 'saldo forn (esp 0): ' || adiantamentos_saldo(v_for, 'FORNECEDOR') || E'\n';
    PERFORM set_config('role', 'postgres', true);
    SELECT count(*) INTO v_x FROM movimentos_bancarios WHERE conta_bancaria_id = v_conta; v_out := v_out || 'movimentos da conta (esp 5: saldo? ver): ' || v_x || E'\n';
    SELECT sum(CASE tipo WHEN 'CREDITO' THEN valor ELSE -valor END) INTO v_x FROM movimentos_bancarios WHERE conta_bancaria_id = v_conta;
    SELECT saldo_atual INTO v_j FROM contas_bancarias WHERE id = v_conta;
    v_out := v_out || 'razao soma=' || v_x || ' saldo=' || v_j::text || E'\n';
    RAISE EXCEPTION E'RESULTADO\n%', v_out;
END $$;
