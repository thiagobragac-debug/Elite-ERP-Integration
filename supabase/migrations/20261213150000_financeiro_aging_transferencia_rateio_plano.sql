-- Financeiro: carteira por idade, transferência entre contas, rateio entre lotes, plano de contas
-- rural padrão e livro caixa para o contador. Depende de 20261213100000 e 20261213120000.

-- ------------------------------------------------------------------ plano de contas padrão
ALTER TABLE public.categorias_sistema
    ADD COLUMN IF NOT EXISTS tipo_financeiro text CHECK (tipo_financeiro IN ('RECEITA', 'DESPESA')),
    ADD COLUMN IF NOT EXISTS natureza_lcdpr  text;

CREATE OR REPLACE FUNCTION public.financeiro_plano_contas_padrao() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_novas  int := 0;
    v_atual  int := 0;
    r        record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar o plano de contas.' USING ERRCODE = '42501';
    END IF;
    FOR r IN SELECT * FROM (VALUES
        ('Venda de Animais', 'RECEITA', '01'), ('Venda de Leite e Produtos Animais', 'RECEITA', '01'),
        ('Venda de Grãos e Produtos Vegetais', 'RECEITA', '02'), ('Arrendamento e Parceria Recebidos', 'RECEITA', '03'),
        ('Subvenções e Incentivos', 'RECEITA', '04'), ('Indenizações e Seguros Recebidos', 'RECEITA', '05'),
        ('Receita Operacional', 'RECEITA', '09'), ('Rendimentos Financeiros', 'RECEITA', '09'),
        ('Insumos Agrícolas', 'DESPESA', '11'), ('Arrendamento e Parceria Pagos', 'DESPESA', '12'),
        ('Mão de Obra', 'DESPESA', '13'), ('Benfeitorias e Instalações', 'DESPESA', '14'),
        ('Máquinas e Implementos', 'DESPESA', '15'), ('Manutenção de Frota', 'DESPESA', '15'),
        ('Compra de Animais', 'DESPESA', '16'), ('Combustível', 'DESPESA', '17'),
        ('Energia e Comunicações', 'DESPESA', '18'), ('Serviços de Terceiros', 'DESPESA', '19'),
        ('Impostos e Taxas', 'DESPESA', '20'), ('Funrural e SENAR', 'DESPESA', '20'),
        ('Seguros da Atividade Rural', 'DESPESA', '21'), ('Nutrição Animal', 'DESPESA', '22'),
        ('Sanidade Animal', 'DESPESA', '22'), ('Despesa Administrativa', 'DESPESA', '29'),
        ('Juros e Encargos Financeiros', 'DESPESA', '29'), ('Tarifas Bancárias', 'DESPESA', '29'),
        ('Financiamentos', 'DESPESA', '29')
    ) AS t(nome, tipo, nat) LOOP
        UPDATE public.categorias_sistema c
           SET tipo_financeiro = COALESCE(c.tipo_financeiro, r.tipo), natureza_lcdpr = COALESCE(c.natureza_lcdpr, r.nat)
         WHERE c.tenant_id = v_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(r.nome);
        IF FOUND THEN
            v_atual := v_atual + 1;
        ELSE
            INSERT INTO public.categorias_sistema (tenant_id, modulo, nome, cor, is_active, tipo_item, tipo_financeiro, natureza_lcdpr)
            VALUES (v_tenant, 'financeiro', r.nome, CASE r.tipo WHEN 'RECEITA' THEN '#10b981' ELSE '#64748b' END, true, 'ambos', r.tipo, r.nat);
            v_novas := v_novas + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('criadas', v_novas, 'classificadas', v_atual);
END $$;

-- ------------------------------------------------------------------ transferência entre contas próprias
ALTER TABLE public.movimentos_bancarios DROP CONSTRAINT IF EXISTS movimentos_bancarios_origem_check;
ALTER TABLE public.movimentos_bancarios ADD CONSTRAINT movimentos_bancarios_origem_check
    CHECK (origem IN ('PAGAR', 'RECEBER', 'AJUSTE', 'SALDO_INICIAL', 'ESTORNO', 'TRANSFERENCIA'));
ALTER TABLE public.movimentos_bancarios ADD COLUMN IF NOT EXISTS transferencia_id uuid;
CREATE INDEX IF NOT EXISTS idx_mov_banc_transf ON public.movimentos_bancarios(transferencia_id) WHERE transferencia_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.financeiro_transferir(p_origem uuid, p_destino uuid, p_valor numeric, p_data date, p_descricao text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_valor  numeric := round(COALESCE(p_valor, 0), 2);
    v_id     uuid := gen_random_uuid();
    o        record;
    d        record;
    v_txt    text := left(btrim(COALESCE(p_descricao, '')), 150);
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode transferir entre contas.' USING ERRCODE = '42501';
    END IF;
    IF p_origem IS NULL OR p_destino IS NULL OR p_origem = p_destino THEN
        RAISE EXCEPTION 'Escolha duas contas diferentes.' USING ERRCODE = '22023';
    END IF;
    IF v_valor <= 0 THEN RAISE EXCEPTION 'Informe um valor maior que zero.' USING ERRCODE = '22023'; END IF;
    IF v_data > v_hoje OR v_data < DATE '2000-01-01' THEN
        RAISE EXCEPTION 'A data da transferência não pode ser futura.' USING ERRCODE = '22023';
    END IF;
    -- trava as duas contas sempre na mesma ordem (sem impasse entre transferências opostas)
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (p_origem, p_destino) AND tenant_id = v_tenant ORDER BY id FOR UPDATE;
    SELECT * INTO o FROM public.contas_bancarias WHERE id = p_origem AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta de origem não encontrada.' USING ERRCODE = '23503'; END IF;
    SELECT * INTO d FROM public.contas_bancarias WHERE id = p_destino AND tenant_id = v_tenant;
    IF NOT FOUND THEN RAISE EXCEPTION 'Conta de destino não encontrada.' USING ERRCODE = '23503'; END IF;

    PERFORM set_config('app.fin_saldo', '1', true);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, transferencia_id)
    VALUES (v_tenant, p_origem, v_data, 'DEBITO', v_valor,
            left('Transferência para ' || COALESCE(d.descricao, d.banco) || COALESCE(' — ' || NULLIF(v_txt, ''), ''), 300), 'TRANSFERENCIA', v_id);
    INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, transferencia_id)
    VALUES (v_tenant, p_destino, v_data, 'CREDITO', v_valor,
            left('Transferência de ' || COALESCE(o.descricao, o.banco) || COALESCE(' — ' || NULLIF(v_txt, ''), ''), 300), 'TRANSFERENCIA', v_id);
    UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual - v_valor, 2) WHERE id = p_origem;
    UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + v_valor, 2) WHERE id = p_destino;
    PERFORM set_config('app.fin_saldo', '', true);
    RETURN jsonb_build_object('transferencia_id', v_id, 'valor', v_valor);
END $$;

CREATE OR REPLACE FUNCTION public.financeiro_estornar_transferencia(p_transferencia_id uuid, p_motivo text)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    m        record;
    n        int := 0;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode estornar transferências.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do estorno (mínimo 5 caracteres).' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id IN (
        SELECT conta_bancaria_id FROM public.movimentos_bancarios WHERE transferencia_id = p_transferencia_id AND tenant_id = v_tenant)
        ORDER BY id FOR UPDATE;
    PERFORM set_config('app.fin_saldo', '1', true);
    FOR m IN SELECT * FROM public.movimentos_bancarios mv
              WHERE mv.tenant_id = v_tenant AND mv.transferencia_id = p_transferencia_id AND mv.origem = 'TRANSFERENCIA'
                AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = mv.id) LOOP
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem, estorno_de, transferencia_id)
        VALUES (v_tenant, m.conta_bancaria_id, v_hoje, CASE WHEN m.tipo = 'DEBITO' THEN 'CREDITO' ELSE 'DEBITO' END, m.valor,
                left('Estorno de transferência — ' || btrim(p_motivo), 300), 'ESTORNO', m.id, p_transferencia_id);
        UPDATE public.contas_bancarias SET saldo_atual = round(saldo_atual + CASE WHEN m.tipo = 'DEBITO' THEN m.valor ELSE -m.valor END, 2)
         WHERE id = m.conta_bancaria_id;
        n := n + 1;
    END LOOP;
    PERFORM set_config('app.fin_saldo', '', true);
    IF n = 0 THEN
        RAISE EXCEPTION 'Transferência não encontrada ou já estornada.' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object('estornada', true, 'movimentos', n);
END $$;

-- ------------------------------------------------------------------ rateio de um título entre lotes
CREATE TABLE IF NOT EXISTS public.titulos_rateio_lotes (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id),
    titulo_tipo text NOT NULL CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id   uuid NOT NULL,
    lote_id     uuid NOT NULL REFERENCES public.lotes(id) ON DELETE CASCADE,
    percentual  numeric(7,3) NOT NULL CHECK (percentual > 0 AND percentual <= 100),
    created_at  timestamptz NOT NULL DEFAULT now(),
    UNIQUE (titulo_tipo, titulo_id, lote_id)
);
CREATE INDEX IF NOT EXISTS idx_rateio_titulo ON public.titulos_rateio_lotes(titulo_tipo, titulo_id);
CREATE INDEX IF NOT EXISTS idx_rateio_lote ON public.titulos_rateio_lotes(lote_id);
ALTER TABLE public.titulos_rateio_lotes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS titulos_rateio_select ON public.titulos_rateio_lotes;
CREATE POLICY titulos_rateio_select ON public.titulos_rateio_lotes FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
REVOKE ALL ON public.titulos_rateio_lotes FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.titulos_rateio_lotes FROM authenticated;

-- p_rateio: [{"lote_id": "...", "percentual": 60}, ...] somando 100. Lista vazia remove o rateio.
CREATE OR REPLACE FUNCTION public.financeiro_ratear_titulo(p_tipo text, p_id uuid, p_rateio jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_soma   numeric;
    v_n      int;
    v_ok     boolean;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ratear lançamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    IF v_tipo = 'PAGAR' THEN
        SELECT EXISTS (SELECT 1 FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    ELSE
        SELECT EXISTS (SELECT 1 FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    END IF;
    IF NOT v_ok THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF p_rateio IS NULL OR jsonb_typeof(p_rateio) <> 'array' THEN
        RAISE EXCEPTION 'Informe o rateio.' USING ERRCODE = '22023';
    END IF;
    v_n := jsonb_array_length(p_rateio);
    IF v_n > 30 THEN RAISE EXCEPTION 'Rateie entre no máximo 30 lotes.' USING ERRCODE = '22023'; END IF;

    DELETE FROM public.titulos_rateio_lotes WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id;
    IF v_n = 0 THEN
        RETURN jsonb_build_object('rateio', 0);
    END IF;
    SELECT COALESCE(sum((x->>'percentual')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_rateio) x;
    IF abs(v_soma - 100) > 0.001 THEN
        RAISE EXCEPTION 'Os percentuais somam % e devem somar 100.', round(v_soma, 3) USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rateio) x
                WHERE NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = (x->>'lote_id')::uuid AND l.tenant_id = v_tenant)) THEN
        RAISE EXCEPTION 'Algum lote do rateio é inválido.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.titulos_rateio_lotes (tenant_id, titulo_tipo, titulo_id, lote_id, percentual)
    SELECT v_tenant, v_tipo, p_id, (x->>'lote_id')::uuid, (x->>'percentual')::numeric FROM jsonb_array_elements(p_rateio) x;
    -- com rateio, o lote único do título deixa de valer (senão o custo contaria duas vezes)
    IF v_tipo = 'PAGAR' THEN UPDATE public.contas_pagar SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant;
    ELSE UPDATE public.contas_receber SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant; END IF;
    RETURN jsonb_build_object('rateio', v_n);
END $$;

-- Custo por lote passa a considerar o rateio.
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
    WITH desp AS (
        SELECT x.l, sum(x.vb) FILTER (WHERE x.st = 'PAGO') pago, sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st, COALESCE(c.valor_baixado, c.valor_total) vb, c.valor_total vt
              FROM public.contas_pagar c WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status, COALESCE(c.valor_baixado, c.valor_total) * r.percentual / 100, c.valor_total * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_pagar c ON c.id = r.titulo_id
             WHERE r.tenant_id = v_tenant AND r.titulo_tipo = 'PAGAR'
          ) x GROUP BY x.l
    ), rec AS (
        SELECT x.l, sum(x.vb) FILTER (WHERE x.st = 'RECEBIDO') recebido, sum(x.vt) FILTER (WHERE x.st = 'PENDENTE') aberto
          FROM (
            SELECT c.lote_id l, c.status st, COALESCE(c.valor_baixado, c.valor_total) vb, c.valor_total vt
              FROM public.contas_receber c WHERE c.tenant_id = v_tenant AND c.lote_id IS NOT NULL
            UNION ALL
            SELECT r.lote_id, c.status, COALESCE(c.valor_baixado, c.valor_total) * r.percentual / 100, c.valor_total * r.percentual / 100
              FROM public.titulos_rateio_lotes r JOIN public.contas_receber c ON c.id = r.titulo_id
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
END $$;

-- ------------------------------------------------------------------ carteira por idade
CREATE OR REPLACE FUNCTION public.financeiro_aging(p_tipo text, p_fazenda_id uuid DEFAULT NULL)
RETURNS TABLE (parceiro_id uuid, parceiro text, a_vencer numeric, d1_30 numeric, d31_60 numeric, d61_90 numeric, d90_mais numeric,
               total numeric, titulos bigint, mais_antigo date)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_tipo   text := upper(COALESCE(p_tipo, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    RETURN QUERY
    WITH t AS (
        SELECT CASE WHEN v_tipo = 'PAGAR' THEN c.fornecedor_id ELSE NULL END AS pid, c.valor_total vt, c.data_vencimento dv
          FROM public.contas_pagar c
         WHERE v_tipo = 'PAGAR' AND c.tenant_id = v_tenant AND c.status = 'PENDENTE' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
        UNION ALL
        SELECT c.cliente_id, c.valor_total, c.data_vencimento
          FROM public.contas_receber c
         WHERE v_tipo = 'RECEBER' AND c.tenant_id = v_tenant AND c.status = 'PENDENTE' AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)
    )
    SELECT t.pid, COALESCE(p.nome, 'Sem ' || CASE WHEN v_tipo = 'PAGAR' THEN 'fornecedor' ELSE 'cliente' END),
           COALESCE(sum(t.vt) FILTER (WHERE t.dv >= v_hoje), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 1 AND 30), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 31 AND 60), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv BETWEEN 61 AND 90), 0),
           COALESCE(sum(t.vt) FILTER (WHERE v_hoje - t.dv > 90), 0),
           sum(t.vt), count(*), min(t.dv)
      FROM t LEFT JOIN public.parceiros p ON p.id = t.pid
     GROUP BY t.pid, p.nome
     ORDER BY COALESCE(sum(t.vt) FILTER (WHERE t.dv < v_hoje), 0) DESC, sum(t.vt) DESC;
END $$;

-- ------------------------------------------------------------------ livro caixa (contador)
CREATE OR REPLACE FUNCTION public.financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid DEFAULT NULL)
RETURNS TABLE (data date, conta text, tipo text, valor numeric, descricao text, origem text, categoria text, natureza_lcdpr text,
               parceiro text, documento text, centro_custo text, lote text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 800 THEN
        RAISE EXCEPTION 'Informe um período válido (até 800 dias).' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
    SELECT m.data, COALESCE(b.descricao, b.banco), m.tipo, m.valor, m.descricao, m.origem,
           COALESCE(cat.nome, ''), COALESCE(cat.natureza_lcdpr, ''), COALESCE(par.nome, ''),
           COALESCE(t.documento, ''), COALESCE(t.centro_custo, ''), COALESCE(l.nome, '')
      FROM public.movimentos_bancarios m
      JOIN public.contas_bancarias b ON b.id = m.conta_bancaria_id
      LEFT JOIN LATERAL (
          SELECT cp.documento, cp.centro_custo, cp.categoria_id, cp.fornecedor_id pid, cp.lote_id
            FROM public.contas_pagar cp WHERE m.titulo_tipo = 'PAGAR' AND cp.id = m.titulo_id
          UNION ALL
          SELECT cr.documento, cr.centro_custo, cr.categoria_id, cr.cliente_id, cr.lote_id
            FROM public.contas_receber cr WHERE m.titulo_tipo = 'RECEBER' AND cr.id = m.titulo_id
      ) t ON true
      LEFT JOIN public.categorias_sistema cat ON cat.id = t.categoria_id
      LEFT JOIN public.parceiros par ON par.id = t.pid
      LEFT JOIN public.lotes l ON l.id = t.lote_id
     WHERE m.tenant_id = v_tenant AND m.data BETWEEN p_inicio AND p_fim AND (p_conta IS NULL OR m.conta_bancaria_id = p_conta)
     ORDER BY m.data, m.created_at
     LIMIT 20000;
END $$;

-- ------------------------------------------------------------------ permissões de execução
REVOKE ALL ON FUNCTION public.financeiro_plano_contas_padrao() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_transferir(uuid, uuid, numeric, date, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_estornar_transferencia(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_ratear_titulo(text, uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_aging(text, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_livro_caixa(date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_plano_contas_padrao() TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_transferir(uuid, uuid, numeric, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_estornar_transferencia(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_ratear_titulo(text, uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_aging(text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_livro_caixa(date, date, uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
