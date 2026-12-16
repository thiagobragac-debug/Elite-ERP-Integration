-- PCT-17b · FIN-06 fase 2: um lançamento do extrato (ex.: um PIX que paga 3 boletos) concilia com vários títulos.
-- Partiu da definição VIVA de financeiro_desfazer_linha (15/12/2026). Recriada aqui: financeiro_desfazer_linha.
-- Novas: tabela extrato_linha_titulos e financeiro_conciliar_linha_varios. Idempotente.

CREATE TABLE IF NOT EXISTS public.extrato_linha_titulos (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id),
    linha_id    uuid NOT NULL REFERENCES public.extrato_linhas(id) ON DELETE CASCADE,
    titulo_tipo text NOT NULL CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id   uuid NOT NULL,
    movimento_id uuid REFERENCES public.movimentos_bancarios(id),
    valor       numeric(14,2) NOT NULL,
    UNIQUE (linha_id, titulo_id)
);
ALTER TABLE public.extrato_linha_titulos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS extrato_linha_titulos_select ON public.extrato_linha_titulos;
CREATE POLICY extrato_linha_titulos_select ON public.extrato_linha_titulos FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
REVOKE ALL ON public.extrato_linha_titulos FROM anon;
GRANT SELECT ON public.extrato_linha_titulos TO authenticated;

CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_varios(p_linha_id uuid, p_titulos uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_tipo   text;
    v_ids    uuid[];
    v_id     uuid;
    v_valor  numeric;
    v_status text;
    v_soma   numeric := 0;
    v_mov    uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conciliar.' USING ERRCODE = '42501';
    END IF;
    SELECT array_agg(DISTINCT x) INTO v_ids FROM unnest(COALESCE(p_titulos, '{}'::uuid[])) x WHERE x IS NOT NULL;
    IF v_ids IS NULL OR cardinality(v_ids) < 2 THEN
        RAISE EXCEPTION 'Escolha ao menos dois títulos (para um só, use a conciliação normal).' USING ERRCODE = '22023';
    END IF;
    IF cardinality(v_ids) > 50 THEN
        RAISE EXCEPTION 'Concilie no máximo 50 títulos por lançamento.' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO l FROM public.extrato_linhas WHERE id = p_linha_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lançamento do extrato não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF l.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Este lançamento do extrato já está %.', lower(l.status) USING ERRCODE = '22023';
    END IF;
    v_tipo := CASE WHEN l.valor < 0 THEN 'PAGAR' ELSE 'RECEBER' END;

    FOREACH v_id IN ARRAY v_ids LOOP
        IF v_tipo = 'PAGAR' THEN
            SELECT valor_total, status INTO v_valor, v_status FROM public.contas_pagar WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        ELSE
            SELECT valor_total, status INTO v_valor, v_status FROM public.contas_receber WHERE id = v_id AND tenant_id = v_tenant FOR UPDATE;
        END IF;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Título não encontrado (saída do banco concilia com conta a pagar; entrada, com conta a receber).' USING ERRCODE = '23503';
        END IF;
        IF upper(COALESCE(v_status, '')) <> 'PENDENTE' THEN
            RAISE EXCEPTION 'Um dos títulos já está % e não pode ser conciliado.', lower(COALESCE(v_status, '—')) USING ERRCODE = '22023';
        END IF;
        v_soma := v_soma + v_valor;
    END LOOP;
    IF round(v_soma, 2) <> round(abs(l.valor), 2) THEN
        RAISE EXCEPTION 'SOMA: os títulos somam R$ % e o extrato tem R$ %. Escolha títulos que somem exatamente o valor do lançamento.',
            to_char(v_soma, 'FM999G999G990D00'), to_char(abs(l.valor), 'FM999G999G990D00') USING ERRCODE = '22023';
    END IF;

    PERFORM public.financeiro_baixar_titulos(v_tipo, v_ids, l.conta_bancaria_id, l.data, 0, 0);
    FOREACH v_id IN ARRAY v_ids LOOP
        SELECT m.id INTO v_mov FROM public.movimentos_bancarios m
         WHERE m.tenant_id = v_tenant AND m.titulo_id = v_id AND m.origem IN ('PAGAR', 'RECEBER')
           AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id)
         ORDER BY m.created_at DESC LIMIT 1;
        INSERT INTO public.extrato_linha_titulos (tenant_id, linha_id, titulo_tipo, titulo_id, movimento_id, valor)
        VALUES (v_tenant, p_linha_id, v_tipo, v_id, v_mov,
                (SELECT CASE WHEN v_tipo = 'PAGAR' THEN (SELECT valor_original FROM public.contas_pagar WHERE id = v_id)
                             ELSE (SELECT valor_original FROM public.contas_receber WHERE id = v_id) END));
    END LOOP;
    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', titulo_tipo = v_tipo, titulo_id = NULL, movimento_id = NULL, resolvido_em = now(),
           observacao = 'Conciliado com ' || cardinality(v_ids) || ' títulos'
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'tipo', v_tipo, 'titulos', cardinality(v_ids));
END $function$;

CREATE OR REPLACE FUNCTION public.financeiro_desfazer_linha(p_linha_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_t      record;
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
    ELSIF l.status = 'CONCILIADA' THEN
        -- PCT-17b: lançamento conciliado com vários títulos: estorna a baixa de cada um
        FOR v_t IN SELECT titulo_tipo, titulo_id FROM public.extrato_linha_titulos WHERE linha_id = p_linha_id AND tenant_id = v_tenant LOOP
            PERFORM public.financeiro_estornar_baixa(v_t.titulo_tipo, v_t.titulo_id, 'Conciliação desfeita');
        END LOOP;
        DELETE FROM public.extrato_linha_titulos WHERE linha_id = p_linha_id AND tenant_id = v_tenant;
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'PENDENTE', titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false, movimento_id = NULL,
           observacao = NULL, resolvido_em = NULL
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('desfeita', true);
END $function$;

REVOKE ALL ON FUNCTION public.financeiro_conciliar_linha_varios(uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_conciliar_linha_varios(uuid, uuid[]) TO authenticated, service_role;
