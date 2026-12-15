-- PCT-17 · FIN-06: a conciliação também casa a linha do extrato com um MOVIMENTO que já existe no sistema
-- (título pago pelo Liquidar, transferência, ajuste, adiantamento), sem criar nem baixar nada: só vincula.
-- 'CONCILIADA' já era um status válido de extrato_linhas; o vínculo é por movimento_id (titulo_id fica nulo, de
-- propósito: financeiro_desfazer_linha só estorna baixa quando a linha aponta um título, e aqui o pagamento é anterior).
-- Funções novas: financeiro_conciliar_linha_movimento. Nenhuma função existente é recriada. Idempotente.

CREATE UNIQUE INDEX IF NOT EXISTS ux_extrato_linhas_movimento
    ON public.extrato_linhas (movimento_id) WHERE movimento_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha_movimento(p_linha_id uuid, p_movimento_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    m        public.movimentos_bancarios%ROWTYPE;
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
    SELECT * INTO m FROM public.movimentos_bancarios WHERE id = p_movimento_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Movimento do sistema não encontrado.' USING ERRCODE = '23503';
    END IF;

    IF m.conta_bancaria_id <> l.conta_bancaria_id THEN
        RAISE EXCEPTION 'O movimento é de outra conta bancária.' USING ERRCODE = '22023';
    END IF;
    IF m.origem IN ('ESTORNO', 'SALDO_INICIAL') OR m.estorno_de IS NOT NULL
       OR EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id) THEN
        RAISE EXCEPTION 'Este movimento é um estorno, o saldo inicial ou já foi estornado: não serve para conciliar.' USING ERRCODE = '22023';
    END IF;
    IF (l.valor < 0 AND m.tipo <> 'DEBITO') OR (l.valor > 0 AND m.tipo <> 'CREDITO') THEN
        RAISE EXCEPTION 'O sentido não confere: o extrato tem % e o movimento é %.',
            CASE WHEN l.valor < 0 THEN 'saída' ELSE 'entrada' END, CASE WHEN m.tipo = 'DEBITO' THEN 'saída' ELSE 'entrada' END
            USING ERRCODE = '22023';
    END IF;
    IF round(m.valor, 2) <> round(abs(l.valor), 2) THEN
        RAISE EXCEPTION 'O valor não confere: o extrato tem R$ % e o movimento R$ %.',
            to_char(abs(l.valor), 'FM999G999G990D00'), to_char(m.valor, 'FM999G999G990D00') USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.extrato_linhas o WHERE o.movimento_id = m.id) THEN
        RAISE EXCEPTION 'Este movimento já está conciliado com outra linha do extrato.' USING ERRCODE = '22023';
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', movimento_id = m.id, titulo_tipo = NULL, titulo_id = NULL, titulo_criado = false,
           observacao = left('Já lançado no sistema: ' || coalesce(m.descricao, 'movimento'), 200), resolvido_em = now()
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'movimento_id', m.id);
END;
$function$;

REVOKE ALL ON FUNCTION public.financeiro_conciliar_linha_movimento(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_conciliar_linha_movimento(uuid, uuid) TO authenticated, service_role;
