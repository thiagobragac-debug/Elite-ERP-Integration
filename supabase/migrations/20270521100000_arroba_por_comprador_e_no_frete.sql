-- Duas contas de arroba que saíam erradas.
--   1. Vendas por comprador: o preço médio da @ somava também o dinheiro de vendas sem peso de carcaça (por cabeça, por
--      exemplo) e dividia só pelas arrobas das outras, o que subia o preço.
--   2. Frete: o custo por @ usava sempre 52% de rendimento no gado; passa a usar o configurado na fazenda.
-- Só troca trechos: confere a definição viva e quantas vezes cada trecho aparece.
-- Cenário: supabase/tests/cenario_arroba_por_comprador_e_no_frete.sql
do $guarda$
declare
  v_def text := pg_get_functiondef('public.relatorio_vendas_por_comprador(date,date,uuid)'::regprocedure);
  v_de text := 'round(sum(r.valor_bruto) FILTER (WHERE public.fn_vende_por_arroba(r.especie_id))';
begin
  if md5(v_def) <> 'efdeedcdebba833c34cce1df83ae21de' then
    raise exception 'relatorio_vendas_por_comprador mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if length(v_def) - length(replace(v_def, v_de, '')) <> length(v_de) then
    raise exception 'o trecho do preço médio não aparece uma única vez em relatorio_vendas_por_comprador';
  end if;
  execute replace(v_def, v_de, 'round(sum(r.valor_bruto) FILTER (WHERE r.peso_carcaca_kg > 0 AND public.fn_vende_por_arroba(r.especie_id))');

  v_def := pg_get_viewdef('public.vw_frota_fretes'::regclass, true);
  v_de := 'f.peso_kg * sp.rendimento_padrao_pct / 100.0';
  if md5(v_def) <> '40ec24c2bde89ec35074d4b2d7140180' then
    raise exception 'vw_frota_fretes mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if length(v_def) - length(replace(v_def, v_de, '')) <> 2 * length(v_de) then
    raise exception 'o rendimento não aparece duas vezes em vw_frota_fretes';
  end if;
  execute 'create or replace view public.vw_frota_fretes with (security_invoker = true) as '
    || replace(v_def, v_de, 'f.peso_kg * public.fn_rendimento_carcaca(f.tenant_id, sp.id, f.fazenda_id) / 100.0');
end
$guarda$;
