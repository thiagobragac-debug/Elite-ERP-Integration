-- Limpeza dos dados de TESTE do PCT-32 (15/12/2026): protocolo 'ZZ32 Protocolo teste' e animais 'ZZ32-A', 'ZZ32-B'.
-- Escopo estrito: tenant 95f3aceb-..., sem produto nem movimento de estoque envolvido.
do $$
declare
  t constant uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  protos uuid[];
  anims uuid[];
begin
  select coalesce(array_agg(id), '{}') into protos from protocolos_reprodutivos where tenant_id = t and nome = 'ZZ32 Protocolo teste';
  select coalesce(array_agg(id), '{}') into anims from animais where tenant_id = t and brinco in ('ZZ32-A','ZZ32-B');
  delete from eventos_reprodutivos where tenant_id = t
     and (protocolo_etapa_id in (select id from protocolo_etapas where protocolo_id = any(protos)) or animal_id = any(anims));
  delete from sanidade_animais where tenant_id = t and animal_id = any(anims);
  delete from sanidade where tenant_id = t and animal_id = any(anims);
  delete from protocolo_animais where protocolo_id = any(protos);
  delete from protocolo_etapas where protocolo_id = any(protos);
  delete from protocolos_reprodutivos where id = any(protos);
  delete from animais where id = any(anims);
end $$;
select (select count(*) from animais where brinco like 'ZZ32-%' and tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3') as animais,
       (select count(*) from protocolos_reprodutivos where nome like 'ZZ32%') as protocolos,
       (select count(*) from sanidade where titulo like 'ZZ32%') as sanidade;
