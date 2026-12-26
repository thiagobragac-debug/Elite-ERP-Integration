-- Rodar dentro de BEGIN … ROLLBACK. Conta ZZ FAZENDA ANALISE 1223: transferência com peso de chegada no dia da pesagem.
do $$
declare
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f1 uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  f2 uuid; a1 uuid; a2 uuid; r uuid; n int; p1 numeric; p2 numeric; falhas text := '';
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  select id into f2 from fazendas where tenant_id = t and id <> f1 limit 1;
  if f2 is null then insert into fazendas (tenant_id, nome) values (t, 'ZZ CHEGADA F2') returning id into f2; end if;
  insert into animais (tenant_id, fazenda_id, brinco, sexo, status, peso_inicial, data_entrada) values (t, f1, 'ZZCH-1', 'M', 'EM_TRANSITO', 300, hoje - 60) returning id into a1;
  insert into animais (tenant_id, fazenda_id, brinco, sexo, status, peso_inicial, data_entrada) values (t, f1, 'ZZCH-2', 'M', 'EM_TRANSITO', 300, hoje - 60) returning id into a2;
  insert into pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) values (t, f1, a1, 310, hoje);
  insert into romaneios (tenant_id, fazenda_id, codigo, comprador, destino, gta_numero, data, status, tipo_destino, fazenda_destino_id, animais_qtd, valor_estimado)
    values (t, f1, 'ZZCH-R', 'x', 'x', 'ZZ', hoje, 'Em Trânsito', 'TRANSFERENCIA', f2, 2, 0) returning id into r;
  insert into romaneios_animais (tenant_id, romaneio_id, animal_id, peso_embarque) values (t, r, a1, 310), (t, r, a2, 300);
  update animais set romaneio_id = r where id in (a1, a2);
  perform set_config('request.jwt.claims', '{"sub":"bce32e35-aa2b-4700-b265-95ec06afab4c","role":"authenticated","aal":"aal2"}', true);
  perform public.conclude_romaneio(r, 'TRANSFERENCIA', t, jsonb_build_object('data_chegada', hoje, 'peso_chegada_kg', 598));
  select count(*) into n from animais where id in (a1, a2) and fazenda_id = f2 and status = 'ATIVO';
  if n <> 2 then falhas := falhas || ' animais não chegaram (' || n || ')'; end if;
  select peso into p1 from pesagens where animal_id = a1 and data_pesagem = hoje and deleted_at is null;
  select peso into p2 from pesagens where animal_id = a2 and data_pesagem = hoje and deleted_at is null;
  if p1 is distinct from 310 then falhas := falhas || ' pesagem da balança trocada: ' || coalesce(p1::text, 'nula'); end if;
  if p2 is distinct from 294.1 then falhas := falhas || ' rateio do outro animal: ' || coalesce(p2::text, 'nulo'); end if;
  select peso_chegada_kg into p1 from romaneios where id = r;
  if p1 is distinct from 598 then falhas := falhas || ' peso total não ficou no romaneio'; end if;
  raise exception 'CHEGADA NO MESMO DIA: 4 conferências, falhas:[%]', falhas;
end $$;
