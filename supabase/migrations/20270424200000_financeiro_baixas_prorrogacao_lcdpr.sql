-- Lote 9 da análise de 22/12/2026 (G-04, G-05 parcial, G-07).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270424200000_financeiro_baixas_prorrogacao_lcdpr.sql
-- NUNCA usar db push.

-- G-04: "baixado no mês" passa a somar o livro de baixas, para contar pagamento parcial.
DO $m$
DECLARE d text := replace(pg_get_functiondef('public.financeiro_resumo_titulos'::regproc), E'\r', '');
  t record; ini int; fim int; novo text;
BEGIN
  IF d LIKE '%titulos_baixas%' THEN RETURN; END IF;
  FOR t IN SELECT * FROM (VALUES ('PAGAR', 'contas_pagar'), ('RECEBER', 'contas_receber')) v(tipo, tabela) LOOP
    ini := position('''baixado_mes_valor''' IN d);
    fim := position('''baixado_total''' IN d);
    -- cada ramo tem um bloco; o que já foi trocado não contém mais a chave antiga
    ini := position('''baixado_mes_valor'',COALESCE(' IN d);
    IF ini = 0 THEN RAISE EXCEPTION 'bloco não encontrado (%)', t.tipo; END IF;
    fim := ini + position('''baixado_total''' IN substr(d, ini)) - 1;
    novo := format($n$'baixado_mes_valor', (SELECT COALESCE(sum(b.valor_movimento), 0) FROM public.titulos_baixas b
                JOIN public.%2$I c ON c.id = b.titulo_id
               WHERE b.tenant_id = v_tenant AND b.titulo_tipo = %1$L AND b.tipo = 'DINHEIRO' AND NOT COALESCE(b.estornada, false)
                 AND b.data >= v_mes AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
            'baixado_mes_qtd', (SELECT count(DISTINCT b.titulo_id) FROM public.titulos_baixas b
                JOIN public.%2$I c ON c.id = b.titulo_id
               WHERE b.tenant_id = v_tenant AND b.titulo_tipo = %1$L AND b.tipo = 'DINHEIRO' AND NOT COALESCE(b.estornada, false)
                 AND b.data >= v_mes AND (p_fazenda_id IS NULL OR c.fazenda_id = p_fazenda_id)),
            $n$, t.tipo, t.tabela);
    d := substr(d, 1, ini - 1) || novo || substr(d, fim);
  END LOOP;
  EXECUTE d;
END $m$;

-- G-07: prorrogar recebimento com motivo (o mesmo que já existe no contas a pagar).
CREATE OR REPLACE FUNCTION public.financeiro_prorrogar_recebimento(p_id uuid, p_vencimento date, p_motivo text, p_juros numeric DEFAULT 0)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  t public.contas_receber%ROWTYPE;
  v_juros numeric := round(COALESCE(p_juros, 0), 2);
  v_motivo text := btrim(COALESCE(p_motivo, ''));
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar títulos no Financeiro.' USING ERRCODE = '42501';
  END IF;
  IF length(v_motivo) < 10 THEN
    RAISE EXCEPTION 'Informe o motivo da prorrogação (mínimo de 10 letras).' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO t FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '22023'; END IF;
  IF COALESCE(t.status, 'PENDENTE') <> 'PENDENTE' THEN
    RAISE EXCEPTION 'Só títulos em aberto podem ser prorrogados.' USING ERRCODE = '22023';
  END IF;
  IF p_vencimento IS NULL OR p_vencimento <= t.data_vencimento OR p_vencimento > '2100-12-31' THEN
    RAISE EXCEPTION 'O novo vencimento precisa ser depois do atual.' USING ERRCODE = '22023';
  END IF;
  IF v_juros < 0 THEN RAISE EXCEPTION 'Juros não pode ser negativo.' USING ERRCODE = '22023'; END IF;
  IF v_juros > 0 AND public.fn_titulo_origem('RECEBER', p_id) IS NOT NULL THEN
    RAISE EXCEPTION 'Este título veio de outro módulo: o valor muda pela origem. Prorrogue sem juros.' USING ERRCODE = '22023';
  END IF;
  UPDATE public.contas_receber SET data_vencimento = p_vencimento, valor_total = valor_total + v_juros WHERE id = p_id;
  PERFORM public.fn_alcada_audita(v_tenant, 'contas_receber', p_id, 'UPDATE', 'Título prorrogado: ' || v_motivo,
          jsonb_build_object('data_vencimento', t.data_vencimento, 'valor_total', t.valor_total),
          jsonb_build_object('data_vencimento', p_vencimento, 'valor_total', t.valor_total + v_juros));
END
$fn$;
REVOKE EXECUTE ON FUNCTION public.financeiro_prorrogar_recebimento(uuid, date, text, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_prorrogar_recebimento(uuid, date, text, numeric) TO authenticated, service_role;

-- G-05: a sincronização do LCDPR acontece inteira ou não acontece. SECURITY INVOKER: valem o RLS e os gatilhos.
CREATE OR REPLACE FUNCTION public.lcdpr_sincronizar(p_tenant uuid, p_orfaos uuid[], p_divergentes jsonb, p_novos jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE v_item jsonb; v_cols text; v_n int;
BEGIN
  IF COALESCE(cardinality(p_orfaos), 0) > 0 THEN
    DELETE FROM public.lcdpr_lancamentos WHERE tenant_id = p_tenant AND id = ANY (p_orfaos);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n <> cardinality(p_orfaos) THEN
      RAISE EXCEPTION 'Seu perfil não pode excluir lançamentos do LCDPR: nada foi sincronizado.' USING ERRCODE = '42501';
    END IF;
  END IF;
  FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_divergentes, '[]'::jsonb)) LOOP
    SELECT string_agg(format('%I', k), ', ') INTO v_cols FROM jsonb_object_keys(v_item -> 'patch') k;
    CONTINUE WHEN v_cols IS NULL;
    EXECUTE format('UPDATE public.lcdpr_lancamentos SET (%1$s) = (SELECT %1$s FROM jsonb_populate_record(NULL::public.lcdpr_lancamentos, $1)) WHERE id = $2 AND tenant_id = $3', v_cols)
      USING v_item -> 'patch', (v_item ->> 'id')::uuid, p_tenant;
  END LOOP;
  FOR v_item IN SELECT * FROM jsonb_array_elements(COALESCE(p_novos, '[]'::jsonb)) LOOP
    SELECT string_agg(format('%I', k), ', ') INTO v_cols FROM jsonb_object_keys(v_item) k;
    EXECUTE format('INSERT INTO public.lcdpr_lancamentos (%1$s) SELECT %1$s FROM jsonb_populate_record(NULL::public.lcdpr_lancamentos, $1)', v_cols)
      USING v_item;
  END LOOP;
END
$fn$;
REVOKE EXECUTE ON FUNCTION public.lcdpr_sincronizar(uuid, uuid[], jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lcdpr_sincronizar(uuid, uuid[], jsonb, jsonb) TO authenticated, service_role;
