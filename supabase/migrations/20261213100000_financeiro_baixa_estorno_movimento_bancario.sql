-- Financeiro: baixa, estorno e extrato (razão) bancário no servidor.
--
-- Antes: a baixa era um UPDATE de status feito pelo navegador (e falhava por ler coluna inexistente),
-- o saldo da conta bancária era um número editável à mão e nada registrava de onde ele vinha.
-- Agora: toda baixa/estorno/ajuste grava um movimento imutável em `movimentos_bancarios` e move o
-- saldo na MESMA transação; saldo_atual = soma dos movimentos (créditos - débitos).

-- ------------------------------------------------------------------ colunas novas
ALTER TABLE public.contas_pagar
    ADD COLUMN IF NOT EXISTS documento         text,
    ADD COLUMN IF NOT EXISTS data_emissao      date,
    ADD COLUMN IF NOT EXISTS conta_bancaria_id uuid REFERENCES public.contas_bancarias(id) ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS valor_baixado     numeric(14,2),
    ADD COLUMN IF NOT EXISTS juros_multa       numeric(14,2) NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS desconto          numeric(14,2) NOT NULL DEFAULT 0;

ALTER TABLE public.contas_receber
    ADD COLUMN IF NOT EXISTS documento         text,
    ADD COLUMN IF NOT EXISTS data_emissao      date,
    ADD COLUMN IF NOT EXISTS centro_custo      text,
    ADD COLUMN IF NOT EXISTS conta_bancaria_id uuid REFERENCES public.contas_bancarias(id) ON DELETE RESTRICT,
    ADD COLUMN IF NOT EXISTS valor_baixado     numeric(14,2),
    ADD COLUMN IF NOT EXISTS juros_multa       numeric(14,2) NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS desconto          numeric(14,2) NOT NULL DEFAULT 0;

ALTER TABLE public.contas_bancarias
    ADD COLUMN IF NOT EXISTS limite_credito        numeric(14,2) NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS benchmark_rendimento  numeric(8,4);

CREATE INDEX IF NOT EXISTS idx_contas_pagar_conta_bancaria   ON public.contas_pagar(conta_bancaria_id)   WHERE conta_bancaria_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_contas_receber_conta_bancaria ON public.contas_receber(conta_bancaria_id) WHERE conta_bancaria_id IS NOT NULL;

-- ------------------------------------------------------------------ status e valores válidos
-- "Atrasado" não é um estado gravado: é pendente com vencimento passado (a tela calcula).
-- (Linhas de tenant que já não existe — resíduo de seed antigo, invisíveis a qualquer usuário — ficam
--  como estão: a regra de status é NOT VALID, vale para tudo que for gravado daqui em diante.)
UPDATE public.contas_pagar   SET status = 'PENDENTE' WHERE upper(status) = 'ATRASADO' AND tenant_id IN (SELECT id FROM public.tenants);
UPDATE public.contas_receber SET status = 'PENDENTE' WHERE upper(status) = 'ATRASADO' AND tenant_id IN (SELECT id FROM public.tenants);

ALTER TABLE public.contas_pagar
    ADD CONSTRAINT contas_pagar_status_chk   CHECK (status IS NULL OR status IN ('PENDENTE', 'PAGO', 'CANCELADO')) NOT VALID,
    ADD CONSTRAINT contas_pagar_valor_chk    CHECK (valor_total > 0),
    ADD CONSTRAINT contas_pagar_venc_chk     CHECK (data_vencimento BETWEEN DATE '2000-01-01' AND DATE '2100-12-31');
ALTER TABLE public.contas_receber
    ADD CONSTRAINT contas_receber_status_chk CHECK (status IS NULL OR status IN ('PENDENTE', 'RECEBIDO', 'CANCELADO')) NOT VALID,
    ADD CONSTRAINT contas_receber_valor_chk  CHECK (valor_total > 0),
    ADD CONSTRAINT contas_receber_venc_chk   CHECK (data_vencimento BETWEEN DATE '2000-01-01' AND DATE '2100-12-31');

-- ------------------------------------------------------------------ extrato (razão) bancário
CREATE TABLE IF NOT EXISTS public.movimentos_bancarios (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         uuid NOT NULL REFERENCES public.tenants(id),
    conta_bancaria_id uuid NOT NULL REFERENCES public.contas_bancarias(id) ON DELETE RESTRICT,
    data              date NOT NULL,
    tipo              text NOT NULL CHECK (tipo IN ('CREDITO', 'DEBITO')),
    valor             numeric(14,2) NOT NULL CHECK (valor > 0),
    descricao         text NOT NULL,
    origem            text NOT NULL CHECK (origem IN ('PAGAR', 'RECEBER', 'AJUSTE', 'SALDO_INICIAL', 'ESTORNO')),
    titulo_tipo       text CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id         uuid,
    estorno_de        uuid REFERENCES public.movimentos_bancarios(id),
    usuario_id        uuid DEFAULT auth.uid(),
    created_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_mov_banc_conta_data ON public.movimentos_bancarios(tenant_id, conta_bancaria_id, data DESC, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_mov_banc_titulo     ON public.movimentos_bancarios(titulo_id) WHERE titulo_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_mov_banc_um_estorno ON public.movimentos_bancarios(estorno_de) WHERE estorno_de IS NOT NULL;

ALTER TABLE public.movimentos_bancarios ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS movimentos_bancarios_select ON public.movimentos_bancarios;
CREATE POLICY movimentos_bancarios_select ON public.movimentos_bancarios FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read'))
);
-- sem política de escrita: só as funções abaixo (SECURITY DEFINER) gravam
REVOKE ALL ON public.movimentos_bancarios FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.movimentos_bancarios FROM authenticated;

-- Contas já existentes: o saldo de hoje vira o "saldo inicial" do razão (invariante saldo = soma).
INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, usuario_id)
SELECT c.tenant_id, c.id, COALESCE(c.created_at::date, CURRENT_DATE),
       CASE WHEN c.saldo_atual >= 0 THEN 'CREDITO' ELSE 'DEBITO' END,
       abs(round(c.saldo_atual, 2)), 'Saldo inicial (migração)', 'SALDO_INICIAL', NULL
  FROM public.contas_bancarias c
 WHERE c.tenant_id IS NOT NULL AND COALESCE(round(c.saldo_atual, 2), 0) <> 0;

-- ------------------------------------------------------------------ travas
CREATE OR REPLACE FUNCTION public.fn_conta_bancaria_protege_saldo() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'public' AS $$
BEGIN
    IF NEW.saldo_atual IS DISTINCT FROM OLD.saldo_atual
       AND COALESCE(current_setting('app.fin_saldo', true), '') <> '1' THEN
        RAISE EXCEPTION 'O saldo da conta só muda por baixa, estorno ou ajuste registrado no extrato.' USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_conta_bancaria_protege_saldo ON public.contas_bancarias;
CREATE TRIGGER trg_conta_bancaria_protege_saldo BEFORE UPDATE ON public.contas_bancarias
    FOR EACH ROW EXECUTE FUNCTION public.fn_conta_bancaria_protege_saldo();

-- Conta nova com saldo: o saldo inicial entra no extrato.
CREATE OR REPLACE FUNCTION public.fn_conta_bancaria_saldo_inicial() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
    IF NEW.tenant_id IS NOT NULL AND COALESCE(round(NEW.saldo_atual, 2), 0) <> 0 THEN
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
        VALUES (NEW.tenant_id, NEW.id, (now() AT TIME ZONE 'America/Sao_Paulo')::date,
                CASE WHEN NEW.saldo_atual >= 0 THEN 'CREDITO' ELSE 'DEBITO' END,
                abs(round(NEW.saldo_atual, 2)), 'Saldo inicial', 'SALDO_INICIAL');
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_conta_bancaria_saldo_inicial ON public.contas_bancarias;
CREATE TRIGGER trg_conta_bancaria_saldo_inicial AFTER INSERT ON public.contas_bancarias
    FOR EACH ROW EXECUTE FUNCTION public.fn_conta_bancaria_saldo_inicial();

-- Título baixado não se edita nem se exclui: estorna-se (e a baixa só nasce pela função de baixa).
CREATE OR REPLACE FUNCTION public.fn_titulo_baixado_protegido() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'public' AS $$
DECLARE
    v_livre boolean := COALESCE(current_setting('app.fin_baixa', true), '') = '1';
    v_pago  text := CASE TG_TABLE_NAME WHEN 'contas_pagar' THEN 'PAGO' ELSE 'RECEBIDO' END;
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF upper(COALESCE(OLD.status, '')) = v_pago AND NOT v_livre THEN
            RAISE EXCEPTION 'TITULO_BAIXADO: o título já foi baixado. Estorne a baixa antes de excluir.' USING ERRCODE = '22023';
        END IF;
        RETURN OLD;
    END IF;

    NEW.valor_total := round(NEW.valor_total, 2);

    IF TG_OP = 'INSERT' THEN
        IF upper(COALESCE(NEW.status, '')) = v_pago AND NOT v_livre THEN
            RAISE EXCEPTION 'BAIXA_SO_PELA_FUNCAO: o título nasce pendente; a baixa é registrada com conta bancária e data.' USING ERRCODE = '22023';
        END IF;
        RETURN NEW;
    END IF;

    IF NOT v_livre THEN
        IF upper(COALESCE(OLD.status, '')) = v_pago THEN
            IF NEW.valor_total IS DISTINCT FROM OLD.valor_total
               OR NEW.status IS DISTINCT FROM OLD.status
               OR NEW.data_vencimento IS DISTINCT FROM OLD.data_vencimento
               OR NEW.conta_bancaria_id IS DISTINCT FROM OLD.conta_bancaria_id THEN
                RAISE EXCEPTION 'TITULO_BAIXADO: o título já foi baixado. Estorne a baixa antes de alterar valor, vencimento ou situação.' USING ERRCODE = '22023';
            END IF;
        ELSIF upper(COALESCE(NEW.status, '')) = v_pago THEN
            RAISE EXCEPTION 'BAIXA_SO_PELA_FUNCAO: a baixa é registrada com conta bancária e data, não editando o título.' USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_titulo_baixado_protegido ON public.contas_pagar;
CREATE TRIGGER trg_titulo_baixado_protegido BEFORE INSERT OR UPDATE OR DELETE ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_baixado_protegido();
DROP TRIGGER IF EXISTS trg_titulo_baixado_protegido ON public.contas_receber;
CREATE TRIGGER trg_titulo_baixado_protegido BEFORE INSERT OR UPDATE OR DELETE ON public.contas_receber
    FOR EACH ROW EXECUTE FUNCTION public.fn_titulo_baixado_protegido();

-- ------------------------------------------------------------------ baixa
CREATE OR REPLACE FUNCTION public.financeiro_baixar_titulos(
    p_tipo text, p_ids uuid[], p_conta_id uuid, p_data date,
    p_juros numeric DEFAULT 0, p_desconto numeric DEFAULT 0
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant  uuid := auth_helpers.get_auth_tenant();
    v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data    date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_ids     uuid[];
    v_id      uuid;
    v_conta   record;
    t         record;
    v_juros   numeric := round(COALESCE(p_juros, 0), 2);
    v_desc    numeric := round(COALESCE(p_desconto, 0), 2);
    v_liq     numeric;
    v_total   numeric := 0;
    v_n       int := 0;
    v_pago_em timestamptz;
BEGIN
    IF upper(COALESCE(p_tipo, '')) NOT IN ('PAGAR', 'RECEBER') THEN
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
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data da baixa não pode ser futura (hoje é %).', to_char(v_hoje, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_data < DATE '2000-01-01' THEN
        RAISE EXCEPTION 'Data da baixa inválida.' USING ERRCODE = '22023';
    END IF;
    IF v_juros < 0 OR v_desc < 0 THEN
        RAISE EXCEPTION 'Juros/multa e desconto não podem ser negativos.' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 1 AND (v_juros <> 0 OR v_desc <> 0) THEN
        RAISE EXCEPTION 'Juros, multa e desconto só valem na baixa de um título por vez.' USING ERRCODE = '22023';
    END IF;

    SELECT * INTO v_conta FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a conta bancária (ou caixa) da baixa.' USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);
    v_pago_em := (v_data::text || ' 12:00:00-03')::timestamptz;

    FOREACH v_id IN ARRAY v_ids LOOP
        IF upper(p_tipo) = 'PAGAR' THEN
            SELECT * INTO t FROM public.contas_pagar WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        ELSE
            SELECT * INTO t FROM public.contas_receber WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        END IF;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503';
        END IF;
        IF upper(COALESCE(t.status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'O título "%" está % e não pode ser baixado.', COALESCE(t.descricao, '—'), lower(COALESCE(t.status, 'sem situação'))
                USING ERRCODE = '22023';
        END IF;

        v_liq := round(t.valor_total + v_juros - v_desc, 2);
        IF v_liq <= 0 THEN
            RAISE EXCEPTION 'O valor da baixa deve ser maior que zero.' USING ERRCODE = '22023';
        END IF;

        IF upper(p_tipo) = 'PAGAR' THEN
            UPDATE public.contas_pagar
               SET status = 'PAGO', data_pagamento = v_pago_em, conta_bancaria_id = p_conta_id,
                   valor_baixado = v_liq, juros_multa = v_juros, desconto = v_desc
             WHERE id = v_id;
            INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
            VALUES (v_tenant, p_conta_id, v_data, 'DEBITO', v_liq, left('Pagamento: ' || COALESCE(t.descricao, 'título'), 200), 'PAGAR', 'PAGAR', v_id);
            UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual - v_liq, 2) WHERE id = p_conta_id;
        ELSE
            UPDATE public.contas_receber
               SET status = 'RECEBIDO', data_recebimento = v_pago_em, conta_bancaria_id = p_conta_id,
                   valor_baixado = v_liq, juros_multa = v_juros, desconto = v_desc
             WHERE id = v_id;
            INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id)
            VALUES (v_tenant, p_conta_id, v_data, 'CREDITO', v_liq, left('Recebimento: ' || COALESCE(t.descricao, 'título'), 200), 'RECEBER', 'RECEBER', v_id);
            UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_liq, 2) WHERE id = p_conta_id;
        END IF;
        v_total := v_total + v_liq;
        v_n := v_n + 1;
    END LOOP;

    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('baixados', v_n, 'total', v_total,
        'saldo_conta', (SELECT saldo_atual FROM public.contas_bancarias WHERE id = p_conta_id));
END $$;

-- ------------------------------------------------------------------ estorno
CREATE OR REPLACE FUNCTION public.financeiro_estornar_baixa(p_tipo text, p_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    t        record;
    m        record;
    v_motivo text := btrim(COALESCE(p_motivo, ''));
    v_pago   text;
    v_achou  boolean;
    v_valor  numeric := 0;
BEGIN
    IF upper(COALESCE(p_tipo, '')) NOT IN ('PAGAR', 'RECEBER') THEN
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar baixas.' USING ERRCODE = '42501';
    END IF;
    IF length(v_motivo) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    v_pago := CASE WHEN upper(p_tipo) = 'PAGAR' THEN 'PAGO' ELSE 'RECEBIDO' END;

    IF upper(p_tipo) = 'PAGAR' THEN
        SELECT * INTO t FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF upper(COALESCE(t.status, '')) <> v_pago THEN
        RAISE EXCEPTION 'Só se estorna título já baixado (situação atual: %).', lower(COALESCE(t.status, 'sem situação')) USING ERRCODE = '22023';
    END IF;

    PERFORM set_config('app.fin_baixa', '1', true);
    PERFORM set_config('app.fin_saldo', '1', true);

    SELECT mv.* INTO m FROM public.movimentos_bancarios mv
     WHERE mv.tenant_id = v_tenant AND mv.titulo_tipo = upper(p_tipo) AND mv.titulo_id = p_id
       AND mv.origem IN ('PAGAR', 'RECEBER')
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id)
     ORDER BY mv.created_at DESC LIMIT 1;
    v_achou := FOUND;

    IF v_achou THEN
        v_valor := m.valor;
        PERFORM 1 FROM public.contas_bancarias WHERE id = m.conta_bancaria_id FOR UPDATE;
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, titulo_tipo, titulo_id, estorno_de)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END,
                m.valor, left('Estorno: ' || COALESCE(t.descricao, 'título') || ' — ' || v_motivo, 300), 'ESTORNO',
                upper(p_tipo), p_id, m.id);
        UPDATE public.contas_bancarias
           SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
    END IF;

    IF upper(p_tipo) = 'PAGAR' THEN
        UPDATE public.contas_pagar
           SET status = 'PENDENTE', data_pagamento = NULL, conta_bancaria_id = NULL, valor_baixado = NULL, juros_multa = 0, desconto = 0
         WHERE id = p_id;
    ELSE
        UPDATE public.contas_receber
           SET status = 'PENDENTE', data_recebimento = NULL, conta_bancaria_id = NULL, valor_baixado = NULL, juros_multa = 0, desconto = 0
         WHERE id = p_id;
    END IF;

    PERFORM set_config('app.fin_baixa', '', true);
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('estornado', true, 'movimento_estornado', v_achou, 'valor', v_valor);
END $$;

-- ------------------------------------------------------------------ ajuste de saldo
CREATE OR REPLACE FUNCTION public.financeiro_ajustar_saldo_conta(p_conta_id uuid, p_novo_saldo numeric, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    c        record;
    v_dif    numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ajustar saldo de conta.' USING ERRCODE = '42501';
    END IF;
    IF p_novo_saldo IS NULL THEN
        RAISE EXCEPTION 'Informe o novo saldo.' USING ERRCODE = '22023';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do ajuste (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO c FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Conta bancária não encontrada.' USING ERRCODE = '23503';
    END IF;
    v_dif := round(p_novo_saldo, 2) - round(COALESCE(c.saldo_atual, 0), 2);
    IF v_dif = 0 THEN
        RETURN jsonb_build_object('ajustado', false, 'saldo_conta', c.saldo_atual);
    END IF;
    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
    VALUES (v_tenant, p_conta_id, v_hoje, CASE WHEN v_dif > 0 THEN 'CREDITO' ELSE 'DEBITO' END, abs(v_dif),
            left('Ajuste de saldo: ' || btrim(p_motivo), 300), 'AJUSTE');
    UPDATE public.contas_bancarias SET saldo_atual = round(p_novo_saldo, 2) WHERE id = p_conta_id;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('ajustado', true, 'diferenca', v_dif, 'saldo_conta', round(p_novo_saldo, 2));
END $$;

-- ------------------------------------------------------------------ resumo dos títulos (indicadores)
CREATE OR REPLACE FUNCTION public.financeiro_resumo_titulos(p_tipo text, p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_mes    date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
    r        jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF upper(COALESCE(p_tipo, '')) = 'PAGAR' THEN
        SELECT jsonb_build_object(
            'total_qtd',        count(*) FILTER (WHERE status <> 'CANCELADO'),
            'em_aberto_valor',  COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
            'em_aberto_qtd',    count(*) FILTER (WHERE status = 'PENDENTE'),
            'vencido_valor',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje), 0),
            'vencido_qtd',      count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
            'a_vencer_30_valor',COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento BETWEEN v_hoje AND v_hoje + 30), 0),
            'baixado_mes_valor',COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'PAGO' AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes), 0),
            'baixado_mes_qtd',  count(*) FILTER (WHERE status = 'PAGO' AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes),
            'baixado_total',    COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'PAGO'), 0),
            'proximo_vencimento', min(data_vencimento) FILTER (WHERE status = 'PENDENTE' AND data_vencimento >= v_hoje),
            'ultima_baixa',     max((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date) FILTER (WHERE status = 'PAGO')
        ) INTO r FROM public.contas_pagar
        WHERE tenant_id = v_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    ELSIF upper(COALESCE(p_tipo, '')) = 'RECEBER' THEN
        SELECT jsonb_build_object(
            'total_qtd',        count(*) FILTER (WHERE status <> 'CANCELADO'),
            'em_aberto_valor',  COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE'), 0),
            'em_aberto_qtd',    count(*) FILTER (WHERE status = 'PENDENTE'),
            'vencido_valor',    COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje), 0),
            'vencido_qtd',      count(*) FILTER (WHERE status = 'PENDENTE' AND data_vencimento < v_hoje),
            'a_vencer_30_valor',COALESCE(sum(valor_total) FILTER (WHERE status = 'PENDENTE' AND data_vencimento BETWEEN v_hoje AND v_hoje + 30), 0),
            'baixado_mes_valor',COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'RECEBIDO' AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes), 0),
            'baixado_mes_qtd',  count(*) FILTER (WHERE status = 'RECEBIDO' AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes),
            'baixado_total',    COALESCE(sum(COALESCE(valor_baixado, valor_total)) FILTER (WHERE status = 'RECEBIDO'), 0),
            'proximo_vencimento', min(data_vencimento) FILTER (WHERE status = 'PENDENTE' AND data_vencimento >= v_hoje),
            'ultima_baixa',     max((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date) FILTER (WHERE status = 'RECEBIDO')
        ) INTO r FROM public.contas_receber
        WHERE tenant_id = v_tenant AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
    ELSE
        RAISE EXCEPTION 'Tipo de título inválido.' USING ERRCODE = '22023';
    END IF;
    RETURN r;
END $$;

-- ------------------------------------------------------------------ saldos e caixa coerentes com o novo razão
-- Saldo por fazenda: a conta é cadastrada por empresa (unidade) ou global, quase nunca por fazenda.
CREATE OR REPLACE FUNCTION public.get_banking_consolidated_balance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public' AS $$
  SELECT jsonb_build_object('saldo_total', COALESCE(SUM(c.saldo_atual), 0), 'contas_ativas', COUNT(*))
    FROM public.contas_bancarias c
   WHERE c.tenant_id = p_tenant_id
     AND (p_fazenda_id IS NULL
          OR c.fazenda_id = p_fazenda_id
          OR COALESCE(c.is_global, false)
          OR (c.unidade_id IS NOT NULL AND c.unidade_id = (SELECT f.unidade_id FROM public.fazendas f WHERE f.id = p_fazenda_id))
          OR (c.fazenda_id IS NULL AND c.unidade_id IS NULL));
$$;

-- Entradas/saídas do MÊS por data de baixa (antes: vencimento no mês e só status PAGO, ignorando RECEBIDO).
CREATE OR REPLACE FUNCTION public.calculate_cash_flow_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_in  numeric := 0;
    v_out numeric := 0;
    v_mes date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_in
      FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status = 'RECEBIDO'
       AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_out
      FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status = 'PAGO'
       AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes;
    RETURN jsonb_build_object('inMonth', v_in, 'outMonth', v_out);
END $$;

CREATE OR REPLACE FUNCTION public.calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL)
RETURNS numeric LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_rec numeric := 0;
    v_des numeric := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_rec FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'RECEBIDO';
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_des FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'PAGO';
    RETURN CASE WHEN v_rec = 0 THEN 0 ELSE ROUND(((v_rec - v_des) / v_rec) * 100, 2) END;
END $$;

-- ------------------------------------------------------------------ permissões de execução
REVOKE ALL ON FUNCTION public.financeiro_baixar_titulos(text, uuid[], uuid, date, numeric, numeric) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_estornar_baixa(text, uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_ajustar_saldo_conta(uuid, numeric, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_resumo_titulos(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_baixar_titulos(text, uuid[], uuid, date, numeric, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_estornar_baixa(text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_ajustar_saldo_conta(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_resumo_titulos(text, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
