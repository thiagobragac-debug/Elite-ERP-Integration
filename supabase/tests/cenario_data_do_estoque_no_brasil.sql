-- Rodar dentro de BEGIN … ROLLBACK. Só reproduz o erro entre 21h e meia-noite de Brasília; fora disso passa nos dois casos.
do $$
declare
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  p uuid; d1 uuid; d2 uuid; n int; falhas text := ''; marca timestamptz := clock_timestamp();
begin
  select deposito_id, produto_id into d1, p from movimentacoes_estoque where tenant_id = t and tipo = 'ENTRADA'
     and produto_id = (select id from produtos where tenant_id = t and nome = 'ZZ R1 MILHO') limit 1;
  select id into d2 from depositos where tenant_id = t and fazenda_id = f and id <> d1 and nome ilike '%DEP%' limit 1;
  perform set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated","aal":"aal2"}', true);
  perform registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'produto_id', p, 'deposito_id', d1,
    'tipo', 'ENTRADA', 'quantidade', 7, 'custo_unitario', 1, 'origem_destino', 'ZZDATA', 'motivo', 'Estoque inicial', 'responsavel', 'Sistema'));
  select count(*) into n from movimentacoes_estoque where tenant_id = t and origem_destino = 'ZZDATA' and data_movimentacao = fn_hoje();
  if n <> 1 then falhas := falhas || ' lançamento sem data não ficou em hoje'; end if;
  perform registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'produto_id', p, 'deposito_id', d1,
    'tipo', 'ENTRADA', 'quantidade', 7, 'custo_unitario', 1, 'data_movimentacao', '2026-12-23', 'origem_destino', 'ZZDATA2', 'motivo', 'Estoque inicial', 'responsavel', 'Sistema'));
  select count(*) into n from movimentacoes_estoque where tenant_id = t and origem_destino = 'ZZDATA2' and data_movimentacao = date '2026-12-23';
  if n <> 1 then falhas := falhas || ' data informada foi trocada'; end if;
  perform get_relatorio_perdas(t);
  raise exception 'DATA DO ESTOQUE: 3 conferências, falhas:[%]', falhas;
exception when undefined_function then raise exception 'DATA DO ESTOQUE: 3 conferências, falhas:[% %]', falhas, sqlerrm;
end $$;
