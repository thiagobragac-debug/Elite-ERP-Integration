-- Lote 14 (FIN-08): na conciliação, pagamento menor que o título pode ser só uma parte. Antes a diferença virava
-- desconto e o título era dado como quitado.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.financeiro_conciliar_linha(uuid,uuid,boolean)', 'bfd8983604336b9dfe1ff1f8d238c841')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

DROP FUNCTION public.financeiro_conciliar_linha(uuid, uuid, boolean);
CREATE OR REPLACE FUNCTION public.financeiro_conciliar_linha(p_linha_id uuid, p_titulo_id uuid, p_aceitar_diferenca boolean DEFAULT false, p_parcial boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    l        public.extrato_linhas%ROWTYPE;
    v_tipo   text;
    v_valor  numeric;
    v_status text;
    v_dif    numeric;
    v_mov    uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT zzc.fazenda_id FROM public.extrato_linhas zzl JOIN public.contas_bancarias zzc ON zzc.id = zzl.conta_bancaria_id WHERE zzl.id = p_linha_id));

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
    IF COALESCE(p_parcial, false) AND v_dif >= 0 THEN
        RAISE EXCEPTION 'A baixa parcial é para quando o banco movimentou menos que o título.' USING ERRCODE = '22023';
    END IF;
    IF v_dif <> 0 AND NOT COALESCE(p_aceitar_diferenca, false) AND NOT COALESCE(p_parcial, false) THEN
        RAISE EXCEPTION 'DIFERENCA: o extrato tem R$ % e o título R$ %. Confirme para registrar a diferença como %.',
            to_char(abs(l.valor), 'FM999G999G990D00'), to_char(v_valor, 'FM999G999G990D00'),
            CASE WHEN v_dif > 0 THEN 'juros/multa' ELSE 'desconto' END USING ERRCODE = '22023';
    END IF;

    IF COALESCE(p_parcial, false) THEN
        v_mov := (public.financeiro_baixar_parcial(v_tipo, p_titulo_id, l.conta_bancaria_id, l.data, abs(l.valor), 0, 0) ->> 'movimento')::uuid;
    ELSE
    PERFORM public.financeiro_baixar_titulos(v_tipo, ARRAY[p_titulo_id], l.conta_bancaria_id, l.data,
                                             greatest(v_dif, 0), greatest(-v_dif, 0));
    SELECT m.id INTO v_mov FROM public.movimentos_bancarios m
     WHERE m.tenant_id = v_tenant AND m.titulo_id = p_titulo_id AND m.origem IN ('PAGAR', 'RECEBER')
       AND NOT EXISTS (SELECT 1 FROM public.movimentos_bancarios e WHERE e.estorno_de = m.id)
     ORDER BY m.created_at DESC LIMIT 1;
    END IF;

    UPDATE public.extrato_linhas
       SET status = 'CONCILIADA', titulo_tipo = v_tipo, titulo_id = p_titulo_id, movimento_id = v_mov, resolvido_em = now()
     WHERE id = p_linha_id;
    RETURN jsonb_build_object('conciliada', true, 'tipo', v_tipo, 'diferenca', v_dif, 'parcial', COALESCE(p_parcial, false));
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_conciliar_linha(uuid, uuid, boolean, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_conciliar_linha(uuid, uuid, boolean, boolean) TO authenticated, service_role;
