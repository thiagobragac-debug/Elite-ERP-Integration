-- Lote 2 da análise de 23/12/2026 (FIN-02): o livro caixa parava em 20.000 movimentos sem avisar, e dois
-- movimentos lançados no mesmo instante (as duas pontas de uma transferência) não tinham ordem definida: como a tela
-- lê por páginas, uma linha podia repetir e outra faltar. Mudam só a ordenação (m.id no fim) e o LIMIT, que sai.
DO $guarda$
BEGIN
  IF md5(pg_get_functiondef('public.financeiro_livro_caixa(date, date, uuid)'::regprocedure)) <> 'f22144cfeeb8fc7345e5c3fca0fb42e6' THEN
    RAISE EXCEPTION 'public.financeiro_livro_caixa mudou desde a leitura; releia a definição viva e refaça a migration';
  END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.financeiro_livro_caixa(p_inicio date, p_fim date, p_conta uuid DEFAULT NULL::uuid)
 RETURNS TABLE(data date, conta text, tipo text, valor numeric, descricao text, origem text, categoria text, natureza_lcdpr text, parceiro text, documento text, centro_custo text, lote text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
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
      JOIN public.contas_bancarias b ON b.id = m.conta_bancaria_id /*pct05-fazenda*/ AND (b.fazenda_id IS NULL OR auth_helpers.pode_fazenda(b.fazenda_id))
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
     ORDER BY m.data, m.created_at, m.id;
END $function$;
