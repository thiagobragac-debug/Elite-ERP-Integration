-- Teste de 24/12/2026, T-07. O relatório Posição de contratos somava contrato em dólar como se fosse real. Passa a
-- informar a moeda em r_moeda (coluna nova, no fim); a chamada e as outras colunas são as mesmas.
do $guarda$
begin
  if md5(pg_get_functiondef('public.relatorio_posicao_contratos(uuid)'::regprocedure)) <> '596c4883b394ba788ab961eca37829ec' then
    raise exception 'relatorio_posicao_contratos mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

-- a lista de colunas devolvidas muda: é preciso recriar
drop function public.relatorio_posicao_contratos(uuid);
CREATE OR REPLACE FUNCTION public.relatorio_posicao_contratos(p_fazenda uuid DEFAULT NULL::uuid)
 RETURNS TABLE(r_contrato text, r_contraparte text, r_produto text, r_unidade text, r_mecanismo text, r_contratado numeric, r_entregue numeric, r_a_entregar numeric, r_fixado numeric, r_a_fixar numeric, r_valor_fixado numeric, r_fim date, r_moeda text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT (public.fn_pode_modulo('comercial', 'read') OR public.fn_pode_modulo('financeiro', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver contratos.' USING ERRCODE = '42501';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT c.numero_contrato, COALESCE(p.nome, 'Sem contraparte'), c.produto_nome, c.unidade, c.mecanismo_preco,
           COALESCE(c.quantidade, 0), COALESCE(c.volume_entregue, 0), GREATEST(COALESCE(c.quantidade, 0) - COALESCE(c.volume_entregue, 0), 0),
           CASE WHEN c.mecanismo_preco = 'to_fix' THEN COALESCE(f.q, 0) END,
           CASE WHEN c.mecanismo_preco = 'to_fix' THEN GREATEST(COALESCE(c.quantidade, 0) - COALESCE(f.q, 0), 0) END,
           CASE WHEN c.mecanismo_preco = 'to_fix' THEN COALESCE(c.valor_fixado, 0) END,
           c.data_fim,
           CASE WHEN c.moeda = 'USD' THEN 'USD' ELSE 'BRL' END
      FROM public.contratos c
      LEFT JOIN public.parceiros p ON p.id = COALESCE(c.cliente_id, c.fornecedor_id)
      LEFT JOIN LATERAL (SELECT sum(x.quantidade) AS q FROM public.contratos_fixacoes x WHERE x.contrato_id = c.id) f ON true
     WHERE c.tenant_id = v_t AND (p_fazenda IS NULL OR c.fazenda_id = p_fazenda)
       AND COALESCE(c.status, 'active') = 'active'
       AND c.encerrado_em IS NULL AND COALESCE(c.aprovacao, 'APROVADO') = 'APROVADO'
     ORDER BY c.data_fim NULLS LAST, c.numero_contrato;
END
$function$;
revoke all on function public.relatorio_posicao_contratos(uuid) from public, anon;
grant execute on function public.relatorio_posicao_contratos(uuid) to authenticated, service_role;
