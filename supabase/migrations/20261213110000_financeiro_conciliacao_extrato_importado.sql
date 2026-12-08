-- Conciliação bancária de verdade: o extrato (OFX/CSV) é importado para o banco, cada linha é
-- conciliada com um título em aberto (a baixa entra no razão da conta) ou lançada direto (tarifas,
-- rendimentos), ignorada ou desfeita. Antes a tela inventava um "TED RECEBIDA R$ 120.500" e não
-- gravava nada. Depende de 20261213100000 (baixa/estorno/movimentos_bancarios).

CREATE TABLE IF NOT EXISTS public.extrato_linhas (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id         uuid NOT NULL REFERENCES public.tenants(id),
    conta_bancaria_id uuid NOT NULL REFERENCES public.contas_bancarias(id) ON DELETE RESTRICT,
    data              date NOT NULL,
    descricao         text NOT NULL,
    valor             numeric(14,2) NOT NULL CHECK (valor <> 0),   -- com sinal: negativo = saída
    chave             text NOT NULL,                                -- identifica a linha (evita importar duas vezes)
    arquivo           text,
    status            text NOT NULL DEFAULT 'PENDENTE' CHECK (status IN ('PENDENTE', 'CONCILIADA', 'IGNORADA')),
    titulo_tipo       text CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id         uuid,
    titulo_criado     boolean NOT NULL DEFAULT false,               -- o título nasceu desta linha (tarifa etc.)
    movimento_id      uuid REFERENCES public.movimentos_bancarios(id),
    observacao        text,
    importado_por     uuid DEFAULT auth.uid(),
    created_at        timestamptz NOT NULL DEFAULT now(),
    resolvido_em      timestamptz,
    UNIQUE (conta_bancaria_id, chave)
);
CREATE INDEX IF NOT EXISTS idx_extrato_linhas_conta_status ON public.extrato_linhas(tenant_id, conta_bancaria_id, status, data DESC);

ALTER TABLE public.extrato_linhas ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS extrato_linhas_select ON public.extrato_linhas;
CREATE POLICY extrato_linhas_select ON public.extrato_linhas FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read'))
);
REVOKE ALL ON public.extrato_linhas FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.extrato_linhas FROM authenticated;

-- ------------------------------------------------------------------ importar
CREATE OR REPLACE FUNCTION public.financeiro_importar_extrato(p_conta_id uuid, p_arquivo text, p_linhas jsonb)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_total  int;
    v_ins    int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode importar extrato.' USING ERRCODE = '42501';
    END IF;
    PERFORM 1 FROM public.contas_bancarias WHERE id = p_conta_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Escolha a conta bancária do extrato.' USING ERRCODE = '22023';
    END IF;
    IF p_linhas IS NULL OR jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) = 0 THEN
        RAISE EXCEPTION 'O arquivo não tem lançamentos.' USING ERRCODE = '22023';
    END IF;
    v_total := jsonb_array_length(p_linhas);
    IF v_total > 3000 THEN
        RAISE EXCEPTION 'Importe no máximo 3000 lançamentos por arquivo (este tem %).', v_total USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.extrato_linhas (tenant_id, conta_bancaria_id, data, descricao, valor, chave, arquivo)
    SELECT v_tenant, p_conta_id, l.data, left(btrim(COALESCE(NULLIF(l.descricao, ''), 'Sem descrição')), 300),
           round(l.valor, 2), btrim(l.chave), left(p_arquivo, 200)
      FROM jsonb_to_recordset(p_linhas) AS l(data date, descricao text, valor numeric, chave text)
     WHERE l.data IS NOT NULL AND l.data BETWEEN DATE '2000-01-01' AND v_hoje + 1
       AND l.valor IS NOT NULL AND round(l.valor, 2) <> 0
       AND COALESCE(btrim(l.chave), '') <> ''
    ON CONFLICT (conta_bancaria_id, chave) DO NOTHING;
    GET DIAGNOSTICS v_ins = ROW_COUNT;

    RETURN jsonb_build_object('lidas', v_total, 'inseridas', v_ins, 'ja_importadas_ou_invalidas', v_total - v_ins);
END $$;

-- ------------------------------------------------------------------ conciliar com um título em aberto
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean DEFAULT false)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    l        public.extrato_linhas%ROWTYPE;
    v_tipo   text;
    v_valor  numeric;
    v_status text;
    v_dif    numeric;
    v_mov    uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;

    v_tipo := CASE WHEN l.valor < 0 THEN 'PAGAR' ELSE 'RECEBER' END;
    IF v_tipo = 'PAGAR' THEN
        SELECT valor_total, status INTO v_valor, v_status FROM public.contas_pagar WHERE id = p_titulo_id AND tenant_id = v_tenant FOR UPDATE;
    ELSE
        SELECT valor_total, status INTO v_valor, v_status FROM public.contas_receber WHERE id = p_titulo_id AND tenant_id = v_tenant FOR UPDATE;
    END IF;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Título não encontrado (saída do banco concilia com conta a pagar; entrada, com conta a receber).' USING ERRCODE = '23503';
    END IF;
    IF upper(COALESCE(v_status, '')) <> 'PENDENTE' THEN
        RAISE EXCEPTION 'O título já está % e não pode ser conciliado.', lower(COALESCE(v_status, '—')) USING ERRCODE = '22023';
    END IF;

    v_dif := round(abs(l.valor) - v_valor, 2);   -- >0 o banco movimentou a mais (juros/multa); <0 a menos (desconto)
    IF v_dif <> 0 AND NOT COALESCE(p_aceitar_diferenca, false) THEN
        RAISE EXCEPTION 'DIFERENCA: o extrato tem R$ % e o título R$ %. Confirme para registrar a diferença como %.',
            to_char(abs(l.valor), 'FM999G999G990D00'), to_char(v_valor, 'FM999G999G990D00'),
            CASE WHEN v_dif > 0 THEN 'juros/multa' ELSE 'desconto' END USING ERRCODE = '22023';
    END IF;

    PERFORM public.financeiro_baixar_titulos(v_tipo, ARRAY[p_titulo_id], l.conta_bancaria_id, l.data,
                                             greatest(v_dif, 0), greatest(-v_dif, 0));
    SELECT m.id INTO v_mov FROM public.movimentos_bancarios m
     WHERE m.tenant_id = v_tenant AND m.titulo_id = p_titulo_id AND m.origem IN ('PAGAR', 'RECEBER')
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id)
     ORDER BY m.created_at DESC LIMIT 1;

    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', titulo_tipo = v_tipo, titulo_id = p_titulo_id, movimento_id = v_mov, resolvido_em = now()
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'tipo', v_tipo, 'diferenca', v_dif);
END $$;

-- ------------------------------------------------------------------ lançar direto (tarifa, rendimento, juros...)
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_nova(p_linha_id uuid, p_descricao text, p_categoria_id uuid, p_fazenda_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    l        public.extrato_linhas%ROWTYPE;
    v_id     uuid;
    v_desc   text := btrim(COALESCE(p_descricao, ''));
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_desc = '' THEN
        RAISE EXCEPTION 'Informe a descrição do lançamento.' USING ERRCODE = '22023';
    END IF;
    PERFORM 1 FROM public.fazendas WHERE id = p_fazenda_id AND tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Selecione a fazenda do lançamento.' USING ERRCODE = '22023';
    END IF;
    IF p_categoria_id IS NOT NULL THEN
        PERFORM 1 FROM public.categorias_sistema WHERE id = p_categoria_id AND tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Categoria inválida.' USING ERRCODE = '22023';
        END IF;
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;

    IF l.valor < 0 THEN
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, metodo_pagamento)
        VALUES (v_tenant, p_fazenda_id, left(v_desc, 200), abs(l.valor), l.data, 'PENDENTE', p_categoria_id, 'Débito em conta')
        RETURNING id INTO v_id;
    ELSE
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, metodo_recebimento)
        VALUES (v_tenant, p_fazenda_id, left(v_desc, 200), l.valor, l.data, 'PENDENTE', p_categoria_id, 'Crédito em conta')
        RETURNING id INTO v_id;
    END IF;

    PERFORM public.financeiro_conciliar_linha(p_linha_id, v_id, false);
    UPDATE public.extrato_linhas SET titulo_criado = true WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'titulo_id', v_id);
END $$;

-- ------------------------------------------------------------------ ignorar / desfazer
CREATE OR REPLACE FUNCTION public.financeiro_ignorar_linha(p_linha_id uuid, p_motivo text)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(COALESCE(p_motivo, ''))) < 3 THEN
        RAISE EXCEPTION 'Informe o motivo (ex.: transferência entre contas minhas).' USING ERRCODE = '22023';
    END IF;
    UPDATE public.extrato_linhas SET status = 'IGNORADA', observacao = left(btrim(p_motivo), 200), resolvido_em = now()
     WHERE id = p_linha_id AND tenant_id = v_tenant AND status = 'PENDENTE';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou já tratado.' USING ERRCODE = '22023';
    END IF;
END $$;

CREATE OR REPLACE FUNCTION public.financeiro_desfazer_linha(p_linha_id uuid)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    l        public.extrato_linhas%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR l.status = 'PENDENTE' THEN
        RAISE EXCEPTION 'Lançamento não encontrado ou ainda pendente.' USING ERRCODE = '22023';
    END IF;

    IF l.status = 'CONCILIADA' AND l.titulo_id IS NOT NULL THEN
        PERFORM public.financeiro_estornar_baixa(l.titulo_tipo, l.titulo_id, 'Conciliação desfeita');
        IF l.titulo_criado THEN
            -- o título só existia por causa desta linha: não deixa lançamento órfão em aberto
            IF l.titulo_tipo = 'PAGAR' THEN
                DELETE FROM public.contas_pagar WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            ELSE
                DELETE FROM public.contas_receber WHERE id = l.titulo_id AND tenant_id = v_tenant AND status = 'PENDENTE';
            END IF;
        END IF;
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'PENDENTE', titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false, movimento_id = NULL,
           observacao = NULL, resolvido_em = NULL
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('desfeita', true);
END $$;

-- ------------------------------------------------------------------ permissões de execução
REVOKE ALL ON FUNCTION public.financeiro_importar_extrato(uuid, text, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_conciliar_linha(uuid, uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_conciliar_linha_nova(uuid, text, uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_ignorar_linha(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.financeiro_desfazer_linha(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_importar_extrato(uuid, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_conciliar_linha(uuid, uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_conciliar_linha_nova(uuid, text, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_ignorar_linha(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.financeiro_desfazer_linha(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
