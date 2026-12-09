-- PCT-xx / FIN-04 (baixa parcial) + FIN-05 (compensação como linha de baixa) — desenho HÍBRIDO.
--
-- Decisão (registrada também no plano): o relatório propunha voltar valor_total ao valor cheio. Como "valor_total =
-- saldo em aberto" é lido por ~10 funções SQL e ~25 arquivos do front, o desenho aqui preserva essa convenção:
--   * contas_pagar/contas_receber.valor_original = valor cheio do título (PCT-08; DRE e LCDPR leem);
--   * valor_pago = principal já quitado + desconto concedido + compensado (soma das baixas não estornadas);
--   * PENDENTE: valor_total = SALDO (= valor_original - valor_pago)  -> todo leitor de "em aberto" continua certo;
--   * PAGO/RECEBIDO: valor_total = valor_original (valor cheio, como sempre foi no título pago em dinheiro);
--   * titulos_baixas é o livro: cada baixa em dinheiro ou compensação é uma linha; estornar = marcar a linha.
--   * valor_baixado = dinheiro efetivamente movimentado (principal + juros); compensação não entra.
-- Tudo que muda status/valor/pago do título passa por fn_titulo_recalcula_baixas (única fonte da verdade).
-- Idempotente. Rodar DEPOIS de 20261218120000.

-- 1) Livro de baixas ---------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.titulos_baixas (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id        uuid NOT NULL,
    titulo_tipo      text NOT NULL CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id        uuid NOT NULL,
    data             date NOT NULL,
    valor_principal  numeric(14,2) NOT NULL CHECK (valor_principal >= 0),
    juros_multa      numeric(14,2) NOT NULL DEFAULT 0 CHECK (juros_multa >= 0),
    desconto         numeric(14,2) NOT NULL DEFAULT 0 CHECK (desconto >= 0),
    valor_movimento  numeric(14,2) NOT NULL DEFAULT 0 CHECK (valor_movimento >= 0),
    conta_bancaria_id uuid,
    movimento_id     uuid,
    tipo             text NOT NULL CHECK (tipo IN ('DINHEIRO', 'COMPENSACAO')),
    compensacao_id   uuid,
    estornada        boolean NOT NULL DEFAULT false,
    estorno_motivo   text,
    estornada_em     timestamptz,
    created_by       uuid DEFAULT auth.uid(),
    created_at       timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_titulos_baixas_titulo ON public.titulos_baixas (titulo_tipo, titulo_id);
CREATE INDEX IF NOT EXISTS idx_titulos_baixas_tenant ON public.titulos_baixas (tenant_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_titulos_baixas_compensacao ON public.titulos_baixas (compensacao_id) WHERE compensacao_id IS NOT NULL;

ALTER TABLE public.titulos_baixas ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS titulos_baixas_select ON public.titulos_baixas;
CREATE POLICY titulos_baixas_select ON public.titulos_baixas FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
REVOKE ALL ON public.titulos_baixas FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.titulos_baixas TO authenticated;

ALTER TABLE public.contas_pagar   ADD COLUMN IF NOT EXISTS valor_pago numeric(14,2) NOT NULL DEFAULT 0;
ALTER TABLE public.contas_receber ADD COLUMN IF NOT EXISTS valor_pago numeric(14,2) NOT NULL DEFAULT 0;

-- 2) Única fonte da verdade: recalcula o título a partir do livro ------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_titulo_recalcula_baixas(p_tipo text, p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tab   text := CASE WHEN p_tipo = 'PAGAR' THEN 'contas_pagar' ELSE 'contas_receber' END;
    v_dcol  text := CASE WHEN p_tipo = 'PAGAR' THEN 'data_pagamento' ELSE 'data_recebimento' END;
    v_orig  numeric;
    v_pago  numeric;
    v_cash  numeric;
    v_juros numeric;
    v_desc  numeric;
    v_saldo numeric;
    v_ult   date;
    v_conta uuid;
    v_quit  boolean;
    v_old   text := COALESCE(current_setting('app.fin_baixa', true), '');
BEGIN
    EXECUTE format('SELECT COALESCE(valor_original, valor_total) FROM public.%I WHERE id = $1', v_tab) INTO v_orig USING p_id;
    IF v_orig IS NULL THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;

    SELECT COALESCE(sum(b.valor_principal + b.desconto), 0),
           COALESCE(sum(b.valor_movimento) FILTER (WHERE b.tipo = 'DINHEIRO'), 0),
           COALESCE(sum(b.juros_multa), 0),
           COALESCE(sum(b.desconto), 0),
           max(b.data)
      INTO v_pago, v_cash, v_juros, v_desc, v_ult
      FROM public.titulos_baixas b
     WHERE b.titulo_tipo = p_tipo AND b.titulo_id = p_id AND NOT b.estornada;
    SELECT b.conta_bancaria_id INTO v_conta FROM public.titulos_baixas b
     WHERE b.titulo_tipo = p_tipo AND b.titulo_id = p_id AND NOT b.estornada AND b.tipo = 'DINHEIRO'
     ORDER BY b.data DESC, b.created_at DESC LIMIT 1;

    v_pago  := round(v_pago, 2);
    v_saldo := round(v_orig - v_pago, 2);
    v_quit  := v_saldo <= 0;

    PERFORM set_config('app.fin_baixa', '1', true);
    EXECUTE format(
        'UPDATE public.%I SET status = $2, valor_original = $3, valor_total = $4, valor_pago = $5, valor_baixado = $6,
                juros_multa = $7, desconto = $8, %I = $9, conta_bancaria_id = $10 WHERE id = $1', v_tab, v_dcol)
      USING p_id,
            CASE WHEN v_quit THEN CASE WHEN p_tipo = 'PAGAR' THEN 'PAGO' ELSE 'RECEBIDO' END ELSE 'PENDENTE' END,
            v_orig,
            CASE WHEN v_quit THEN v_orig ELSE v_saldo END,
            v_pago,
            CASE WHEN v_cash > 0 OR v_quit THEN v_cash END,
            v_juros, v_desc,
            CASE WHEN v_quit AND v_ult IS NOT NULL THEN (v_ult::text || ' 12:00:00-03')::timestamptz END,
            CASE WHEN v_quit THEN v_conta END;
    PERFORM set_config('app.fin_baixa', v_old, true);
END $function$;
REVOKE ALL ON FUNCTION public.fn_titulo_recalcula_baixas(text, uuid) FROM PUBLIC, anon, authenticated;

-- 3) Reparo dos dados existentes (idempotente; ignora linhas de tenant inexistente, que o log de auditoria recusa) ---------------------------------------------------------------------
DO $reparo$
BEGIN
    PERFORM set_config('app.fin_baixa', '1', true);
    -- valor_original NULL só existe em título anterior ao PCT-08; só nas situações válidas (os legados fora da
    -- restrição, ex. 'ATRASADO', recusariam qualquer UPDATE).
    UPDATE public.contas_pagar   SET valor_original = valor_total WHERE valor_original IS NULL AND status IN ('PENDENTE', 'PAGO') AND EXISTS (SELECT 1 FROM public.tenants x WHERE x.id = contas_pagar.tenant_id);
    UPDATE public.contas_receber SET valor_original = valor_total WHERE valor_original IS NULL AND status IN ('PENDENTE', 'RECEBIDO') AND EXISTS (SELECT 1 FROM public.tenants x WHERE x.id = contas_receber.tenant_id);

    -- a) compensações existentes viram linhas do livro
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, valor_movimento, tipo,
                                       compensacao_id, estornada, estorno_motivo, created_by, created_at)
    SELECT c.tenant_id, c.titulo_tipo, c.titulo_id, c.data, c.valor, 0, 'COMPENSACAO', c.id, c.estornada, c.estornada_motivo,
           c.created_by, c.created_at
      FROM public.adiantamentos_compensacoes c
     WHERE NOT EXISTS (SELECT 1 FROM public.titulos_baixas b WHERE b.compensacao_id = c.id);

    -- b) baixas em dinheiro já feitas (título pago, com movimento não estornado) viram linhas do livro
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto,
                                       valor_movimento, conta_bancaria_id, movimento_id, tipo)
    SELECT t.tenant_id, 'PAGAR', t.id, m.data, round(m.valor - COALESCE(t.juros_multa, 0), 2), COALESCE(t.juros_multa, 0),
           COALESCE(t.desconto, 0), m.valor, m.conta_bancaria_id, m.id, 'DINHEIRO'
      FROM public.contas_pagar t
      JOIN LATERAL (SELECT mv.* FROM public.movimentos_bancarios mv
                     WHERE mv.titulo_tipo = 'PAGAR' AND mv.titulo_id = t.id AND mv.origem = 'PAGAR'
                       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
                     ORDER BY mv.created_at DESC LIMIT 1) m ON true
     WHERE t.status = 'PAGO' AND m.valor >= COALESCE(t.juros_multa, 0)
       AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas b WHERE b.titulo_tipo = 'PAGAR' AND b.titulo_id = t.id);
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto,
                                       valor_movimento, conta_bancaria_id, movimento_id, tipo)
    SELECT t.tenant_id, 'RECEBER', t.id, m.data, round(m.valor - COALESCE(t.juros_multa, 0), 2), COALESCE(t.juros_multa, 0),
           COALESCE(t.desconto, 0), m.valor, m.conta_bancaria_id, m.id, 'DINHEIRO'
      FROM public.contas_receber t
      JOIN LATERAL (SELECT mv.* FROM public.movimentos_bancarios mv
                     WHERE mv.titulo_tipo = 'RECEBER' AND mv.titulo_id = t.id AND mv.origem = 'RECEBER'
                       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
                     ORDER BY mv.created_at DESC LIMIT 1) m ON true
     WHERE t.status = 'RECEBIDO' AND m.valor >= COALESCE(t.juros_multa, 0)
       AND NOT EXISTS (SELECT 1 FROM public.titulos_baixas b WHERE b.titulo_tipo = 'RECEBER' AND b.titulo_id = t.id);

    -- c) título quitado: valor_total = valor cheio e valor_pago = valor cheio (quitado por compensação tinha o valor
    --    da última compensação em valor_total; PCT-08 já guardou o cheio em valor_original).
    UPDATE public.contas_pagar   SET valor_total = valor_original, valor_pago = valor_original
     WHERE status = 'PAGO' AND valor_original IS NOT NULL AND (valor_pago <> valor_original OR valor_total <> valor_original) AND EXISTS (SELECT 1 FROM public.tenants x WHERE x.id = contas_pagar.tenant_id);
    UPDATE public.contas_receber SET valor_total = valor_original, valor_pago = valor_original
     WHERE status = 'RECEBIDO' AND valor_original IS NOT NULL AND (valor_pago <> valor_original OR valor_total <> valor_original) AND EXISTS (SELECT 1 FROM public.tenants x WHERE x.id = contas_receber.tenant_id);

    -- d) título em aberto com compensação: valor_pago = original - saldo
    UPDATE public.contas_pagar t SET valor_pago = round(t.valor_original - t.valor_total, 2)
     WHERE t.status = 'PENDENTE' AND t.valor_original IS NOT NULL AND t.valor_pago <> round(t.valor_original - t.valor_total, 2) AND EXISTS (SELECT 1 FROM public.tenants x WHERE x.id = t.tenant_id);
    UPDATE public.contas_receber t SET valor_pago = round(t.valor_original - t.valor_total, 2)
     WHERE t.status = 'PENDENTE' AND t.valor_original IS NOT NULL AND t.valor_pago <> round(t.valor_original - t.valor_total, 2) AND EXISTS (SELECT 1 FROM public.tenants x WHERE x.id = t.tenant_id);
    PERFORM set_config('app.fin_baixa', '', true);
END $reparo$;

-- 4) Gatilhos --------------------------------------------------------------------------------------------------------
-- Valor digitado acompanha o original; título com baixa não muda de valor por edição (estorne as baixas antes).
CREATE OR REPLACE FUNCTION public.fn_titulo_valor_original()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.valor_original := NEW.valor_total;
    ELSIF COALESCE(current_setting('app.fin_baixa', true), '') <> '1'
          AND NEW.valor_total IS DISTINCT FROM OLD.valor_total THEN
        IF COALESCE(OLD.valor_pago, 0) > 0 THEN
            RAISE EXCEPTION 'TITULO_COM_BAIXA: este título já tem R$ % baixado/compensado. Estorne as baixas antes de alterar o valor.',
                to_char(OLD.valor_pago, 'FM999G999G990D00') USING ERRCODE = '22023';
        END IF;
        NEW.valor_original := NEW.valor_total;
    END IF;
    RETURN NEW;
END $function$;

-- Título com compensação OU baixa em dinheiro não estornada não é apagado nem cancelado.
CREATE OR REPLACE FUNCTION public.fn_titulo_com_compensacao_protegido()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo text := CASE TG_TABLE_NAME WHEN 'contas_pagar' THEN 'PAGAR' ELSE 'RECEBER' END;
BEGIN
    IF TG_OP = 'UPDATE' AND NOT (upper(COALESCE(NEW.status, '')) = 'CANCELADO' AND upper(COALESCE(OLD.status, '')) <> 'CANCELADO') THEN
        RETURN NEW;
    END IF;
    IF EXISTS (SELECT 1 FROM public.adiantamentos_compensacoes c
                WHERE c.titulo_tipo = v_tipo AND c.titulo_id = OLD.id AND NOT c.estornada) THEN
        RAISE EXCEPTION 'TITULO_COM_ADIANTAMENTO: este título tem adiantamento compensado. Estorne a compensação em Financeiro > Adiantamentos antes de excluir ou cancelar.'
            USING ERRCODE = '22023';
    END IF;
    IF upper(COALESCE(OLD.status, '')) = 'PENDENTE' AND EXISTS (
        SELECT 1 FROM public.titulos_baixas b WHERE b.titulo_tipo = v_tipo AND b.titulo_id = OLD.id AND NOT b.estornada) THEN
        RAISE EXCEPTION 'TITULO_COM_BAIXA: este título já tem baixa parcial. Estorne as baixas antes de excluir ou cancelar.'
            USING ERRCODE = '22023';
    END IF;
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $function$;

-- 5) Baixa (parcial ou total) --------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.financeiro_baixar_parcial(p_tipo text, p_id uuid, p_conta_id uuid, p_data date,
        p_valor_principal numeric, p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_princ  numeric := round(COALESCE(p_valor_principal, 0), 2);
    v_juros  numeric := round(COALESCE(p_juros, 0), 2);
    v_desc   numeric := round(COALESCE(p_desconto, 0), 2);
    v_mov_v  numeric;
    v_conta  record;
    t        record;
    v_mov    uuid;
    v_baixa  uuid;
    v_saldo  numeric;
    v_novo   record;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura (hoje é %).', to_char(v_hoje, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_data < DATE '2000-01-01' THEN RAISE EXCEPTION 'Data da baixa inválida.' USING ERRCODE = '22023'; END IF;
    IF v_princ < 0 OR v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Valor pago, juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    v_mov_v := round(v_princ + v_juros, 2);
    IF v_mov_v <= 0 THEN RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023'; END IF;

    SELECT * INTO v_conta FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) da baixa.' USING ERRCODE = '22023'; END IF;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título "%" está % e não pode ser baixado.', COALESCE(t.descricao, '—'), lower(COALESCE(t.status, 'sem situação'))
            USING ERRCODE = '22023';
    END IF;
    v_saldo := round(t.valor_total, 2);
    IF round(v_princ + v_desc, 2) > v_saldo THEN
        RAISE EXCEPTION 'O valor (R$ % + desconto R$ %) é maior que o saldo em aberto do título (R$ %).',
            public.fmt_brl(v_princ), public.fmt_brl(v_desc), public.fmt_brl(v_saldo) USING ERRCODE = '22023';
    END IF;
    IF round(v_princ + v_desc, 2) <= 0 THEN
        RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
    VALUES (v_tenant, p_conta_id, v_data, CASE WHEN v_tipo = 'PAGAR' THEN 'DEBITO' ELSE 'CREDITO' END, v_mov_v,
            left(CASE WHEN v_tipo = 'PAGAR' THEN 'Pagamento' ELSE 'Recebimento' END
                 || CASE WHEN round(v_princ + v_desc, 2) < v_saldo THEN ' parcial' ELSE '' END
                 || ': ' || COALESCE(t.descricao, 'título'), 200), v_tipo, v_tipo, p_id)
    RETURNING id INTO v_mov;
    UPDATE public.contas_bancarias
       SET saldo_atual = round(saldo_atual + CASE WHEN v_tipo = 'PAGAR' THEN -v_mov_v ELSE v_mov_v END, 2)
     WHERE id = p_conta_id;

    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, juros_multa, desconto,
                                       valor_movimento, conta_bancaria_id, movimento_id, tipo)
    VALUES (v_tenant, v_tipo, p_id, v_data, v_princ, v_juros, v_desc, v_mov_v, p_conta_id, v_mov, 'DINHEIRO')
    RETURNING id INTO v_baixa;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total, valor_pago INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('baixa', v_baixa, 'movimento', v_mov, 'valor_movimento', v_mov_v,
        'quitado', v_novo.status <> 'PENDENTE',
        'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;

-- Baixa em lote: cada título é quitado pelo saldo inteiro (juros/desconto só quando é um título).
CREATE OR REPLACE FUNCTION public.financeiro_baixar_titulos(p_tipo text, p_ids uuid[], p_conta_id uuid, p_data date,
        p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant  uuid := auth_helpers.get_auth_tenant();
    v_tipo    text := upper(COALESCE(p_tipo, ''));
    v_ids     uuid[];
    v_id      uuid;
    v_saldo   numeric;
    v_juros   numeric := round(COALESCE(p_juros, 0), 2);
    v_desc    numeric := round(COALESCE(p_desconto, 0), 2);
    v_total   numeric := 0;
    v_n       int := 0;
    r         jsonb;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode baixar títulos.' USING ERRCODE = '42501';
    END IF;
    SELECT array_agg(DISTINCT x) INTO v_ids FROM unnest(COALESCE(p_ids, '{}'::uuid[])) x WHERE x IS NOT NULL;
    IF v_ids IS NULL OR cardinality(v_ids) = 0 THEN
        RAISE EXCEPTION 'Selecione ao menos um título.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 200 THEN
        RAISE EXCEPTION 'Baixe no máximo 200 títulos por vez.' USING ERRCODE = '22023';
    END IF;
    IF v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 1 AND (v_juros <> 0 OR v_desc <> 0) THEN
        RAISE EXCEPTION 'Juros, multa e desconto só valem na baixa de um título por vez.' USING ERRCODE = '22023';
    END IF;

    FOREACH v_id IN ARRAY v_ids LOOP
        IF v_tipo = 'PAGAR' THEN
            SELECT valor_total INTO v_saldo FROM public.contas_pagar WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        ELSE
            SELECT valor_total INTO v_saldo FROM public.contas_receber WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        END IF;
        IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
        IF v_desc > v_saldo THEN
            RAISE EXCEPTION 'O desconto é maior que o saldo do título.' USING ERRCODE = '22023';
        END IF;
        r := public.financeiro_baixar_parcial(v_tipo, v_id, p_conta_id, p_data, round(v_saldo - v_desc, 2), v_juros, v_desc);
        v_total := v_total + (r->>'valor_movimento')::numeric;
        v_n := v_n + 1;
    END LOOP;
    RETURN jsonb_build_object('baixados', v_n, 'total', v_total,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $function$;

-- 6) Estorno: uma baixa por vez (a última em dinheiro, ou a informada) ---------------------------------------------
DROP FUNCTION IF EXISTS public.financeiro_estornar_baixa(text, uuid, text);
CREATE OR REPLACE FUNCTION public.financeiro_estornar_baixa(p_tipo text, p_id uuid, p_motivo text, p_baixa uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    t        record;
    b        record;
    m        record;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    v_pago   text;
    v_achou  boolean;
    v_valor  numeric := 0;
    v_novo   record;
BEGIN
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023'; END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar baixas.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    v_pago := CASE WHEN v_tipo = 'PAGAR' THEN 'PAGO' ELSE 'RECEBIDO' END;

    IF v_tipo = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF upper(COALESCE(t.status, '')) NOT IN ('PENDENTE', v_pago) THEN
        RAISE EXCEPTION 'Só se estorna título com baixa (situação atual: %).', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;

    SELECT * INTO b FROM public.titulos_baixas
     WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id AND NOT estornada AND tipo = 'DINHEIRO'
       AND (p_baixa IS NULL OR id = p_baixa)
     ORDER BY created_at DESC, id DESC LIMIT 1;
    v_achou := FOUND;
    IF NOT v_achou AND (p_baixa IS NOT NULL OR upper(COALESCE(t.status, '')) = 'PENDENTE') THEN
        RAISE EXCEPTION 'Este título não tem baixa em dinheiro para estornar.' USING ERRCODE = '22023';
    END IF;

    IF NOT v_achou AND EXISTS (SELECT 1 FROM public.titulos_baixas z
                                WHERE z.titulo_tipo = v_tipo AND z.titulo_id = p_id AND NOT z.estornada) THEN
        RAISE EXCEPTION 'Este título foi quitado por compensação de adiantamento. Estorne a compensação em Financeiro > Adiantamentos.'
            USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);

    IF v_achou THEN
        SELECT mv.* INTO m FROM public.movimentos_bancarios mv WHERE mv.id = b.movimento_id;
    ELSE
        -- título pago anterior ao livro e sem linha: usa o último movimento não estornado, como antes
        SELECT mv.* INTO m FROM public.movimentos_bancarios mv
         WHERE mv.tenant_id = v_tenant AND mv.titulo_tipo = v_tipo AND mv.titulo_id = p_id AND mv.origem IN ('PAGAR', 'RECEBER')
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
         ORDER BY mv.created_at DESC LIMIT 1;
    END IF;
    IF m.id IS NOT NULL THEN
        v_valor := m.valor;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END,
                m.valor, left('Estorno: ' || COALESCE(t.descricao, 'título') || ' — ' || v_motivo, 300), 'ESTORNO',
                v_tipo, p_id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
    END IF;

    IF v_achou THEN
        UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE id = b.id;
    ELSE
        -- sem linha no livro: reabre o título inteiro
        IF v_tipo = 'PAGAR' THEN
            UPDATE public.contas_pagar SET valor_pago = 0 WHERE id = p_id;
        ELSE
            UPDATE public.contas_receber SET valor_pago = 0 WHERE id = p_id;
        END IF;
    END IF;
    PERFORM public.fn_titulo_recalcula_baixas(v_tipo, p_id);
    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);

    IF v_tipo = 'PAGAR' THEN
        SELECT status, valor_total INTO v_novo FROM public.contas_pagar WHERE id = p_id;
    ELSE
        SELECT status, valor_total INTO v_novo FROM public.contas_receber WHERE id = p_id;
    END IF;
    RETURN jsonb_build_object('estornado', true, 'movimento_estornado', m.id IS NOT NULL, 'valor', v_valor,
                              'saldo', CASE WHEN v_novo.status = 'PENDENTE' THEN v_novo.valor_total ELSE 0 END);
END $function$;

-- 7) Compensação vira linha do livro --------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.compensar_adiantamento(p_adiantamento uuid, p_titulo_tipo text, p_titulo uuid, p_valor numeric, p_data date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

    INSERT INTO public.adiantamentos_compensacoes (tenant_id, adiantamento_id, titulo_tipo, titulo_id, valor, quitou_titulo, data)
    VALUES (v_tenant, a.id, v_tt, p_titulo, v_valor, v_quita, v_data) RETURNING id INTO v_parc;
    INSERT INTO public.titulos_baixas (tenant_id, titulo_tipo, titulo_id, data, valor_principal, valor_movimento, tipo, compensacao_id)
    VALUES (v_tenant, v_tt, p_titulo, v_data, v_valor, 0, 'COMPENSACAO', v_parc);
    PERFORM public.fn_titulo_recalcula_baixas(v_tt, p_titulo);
    UPDATE public.adiantamentos
       SET valor_utilizado = round(valor_utilizado + v_valor, 2),
           status = CASE WHEN round(valor_utilizado + v_valor, 2) >= valor THEN 'QUITADO' ELSE 'ABERTO' END
     WHERE id = a.id;
    RETURN jsonb_build_object('compensacao', v_parc, 'titulo_quitado', v_quita, 'resta_titulo', v_resta,
                              'saldo_adiantamento', round(a.valor - a.valor_utilizado - v_valor, 2));
END $function$;

CREATE OR REPLACE FUNCTION public.estornar_compensacao(p_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    c        public.adiantamentos_compensacoes%ROWTYPE;
    a        public.adiantamentos%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar compensações.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023'; END IF;
    SELECT * INTO c FROM public.adiantamentos_compensacoes WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Compensação não encontrada.' USING ERRCODE = '23503'; END IF;
    IF c.estornada THEN RAISE EXCEPTION 'Compensação já estornada.' USING ERRCODE = '22023'; END IF;
    SELECT * INTO a FROM public.adiantamentos WHERE id = c.adiantamento_id FOR UPDATE;

    IF c.titulo_tipo = 'RECEBER' THEN
        PERFORM 1 FROM public.contas_receber WHERE id = c.titulo_id FOR UPDATE;
    ELSE
        PERFORM 1 FROM public.contas_pagar WHERE id = c.titulo_id FOR UPDATE;
    END IF;

    PERFORM set_config('app.adiant_estorno', '1', true);
    UPDATE public.adiantamentos_compensacoes SET estornada = true, estornada_motivo = v_motivo WHERE id = c.id;
    UPDATE public.titulos_baixas SET estornada = true, estorno_motivo = v_motivo, estornada_em = now() WHERE compensacao_id = c.id;
    PERFORM public.fn_titulo_recalcula_baixas(c.titulo_tipo, c.titulo_id);
    PERFORM set_config('app.adiant_estorno', '', true);

    UPDATE public.adiantamentos SET valor_utilizado = round(valor_utilizado - c.valor, 2), status = 'ABERTO' WHERE id = a.id AND status <> 'CANCELADO';
    RETURN jsonb_build_object('estornada', true, 'valor', c.valor);
END $function$;

-- 8) Custo por lote: pago = dinheiro (valor_baixado) + compensado (livro); aberto = saldo (valor_total do pendente).
CREATE OR REPLACE FUNCTION public.financeiro_custo_por_lote(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, status text, cabecas bigint, despesas numeric, receitas numeric, custo_por_cabeca numeric, resultado numeric, despesas_em_aberto numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH desp AS (
        SELECT x.l, sum(CASE WHEN x.st = 'PAGO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) pago,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_pagar c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'PAGO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_pagar c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'PAGAR' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'PAGAR'
          ) x GROUP BY x.l
    ), rec AS (
        SELECT x.l, sum(CASE WHEN x.st = 'RECEBIDO' THEN x.vb + x.comp WHEN x.st = 'PENDENTE' THEN x.vb + x.comp END) recebido,
                    sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st,
                   CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END vb,
                   c.valor_total vt, k.comp
              FROM public.contas_receber c
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status,
                   (CASE WHEN c.status = 'RECEBIDO' THEN COALESCE(c.valor_baixado, c.valor_total) ELSE COALESCE(c.valor_baixado, 0) END) * r.percentual / 100,
                   c.valor_total * r.percentual / 100, k.comp * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_receber c ON c.id = r.titulo_id
              LEFT JOIN LATERAL (SELECT COALESCE(sum(z.valor_principal), 0) comp FROM public.titulos_baixas z
                                  WHERE z.titulo_tipo = 'RECEBER' AND z.titulo_id = c.id AND z.tipo = 'COMPENSACAO' AND NOT z.estornada) k ON true
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'RECEBER'
          ) x GROUP BY x.l
    )
    SELECT l.id, l.nome, l.status,
           (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'),
           round(COALESCE(d.pago, 0) + COALESCE(d.aberto, 0), 2),
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0), 2),
           CASE WHEN (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO') > 0
                THEN round((COALESCE(d.pago, 0) + COALESCE(d.aberto, 0))
                           / (SELECT count(*) FROM public.animais a WHERE a.lote_id = l.id AND a.deleted_at IS NULL AND a.status = 'ATIVO'), 2) END,
           round(COALESCE(r.recebido, 0) + COALESCE(r.aberto, 0) - COALESCE(d.pago, 0) - COALESCE(d.aberto, 0), 2),
           round(COALESCE(d.aberto, 0), 2)
      FROM public.lotes l
      LEFT JOIN desp d ON d.l = l.id
      LEFT JOIN rec r ON r.l = l.id
     WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
       AND (d.l IS NOT NULL OR r.l IS NOT NULL)
     ORDER BY 5 DESC;
END $function$;
