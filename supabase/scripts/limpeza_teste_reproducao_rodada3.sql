-- Limpeza dos dados de TESTE das rodadas 3/4 (Reprodução, 2026-12-06): touro cadastrado, parto -> bezerro e protocolos.
-- Escopo estrito: tenant 95f3aceb-..., animais 'ZZR-M1', 'ZZR-T1', 'ZZR-B2', 'ZZR-P1', 'ZZR-P2'
-- e o protocolo de teste 'ZZR Teste Novilhas' (com etapas, animais, eventos e sanidade gerados por ele).
do $$
declare
  t constant uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  protos uuid[];
begin
  select coalesce(array_agg(id), '{}') into protos
    from protocolos_reprodutivos where tenant_id = t and nome = 'ZZR Teste Novilhas';

  delete from eventos_reprodutivos
   where tenant_id = t
     and (protocolo_etapa_id in (select id from protocolo_etapas where protocolo_id = any(protos))
          or animal_id in (select id from animais where tenant_id = t and brinco in ('ZZR-M1','ZZR-T1','ZZR-B2','ZZR-P1','ZZR-P2','ZZR-S1','ZZR-S2')));

  delete from sanidade
   where tenant_id = t
     and animal_id in (select id from animais where tenant_id = t and brinco in ('ZZR-M1','ZZR-T1','ZZR-B2','ZZR-P1','ZZR-P2','ZZR-S1','ZZR-S2'));

  delete from protocolo_animais where protocolo_id = any(protos);
  delete from protocolo_etapas  where protocolo_id = any(protos);
  delete from protocolos_reprodutivos where id = any(protos);

  delete from animais
   where tenant_id = t and brinco in ('ZZR-M1','ZZR-T1','ZZR-B2','ZZR-P1','ZZR-P2','ZZR-S1','ZZR-S2');
end $$;
