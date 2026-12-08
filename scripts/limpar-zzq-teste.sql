-- Limpa a compra de teste da "entrada rápida" (fornecedor ZZQ, tenant de teste 95f3…).
DO $c$
DECLARE
  t constant uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  f constant uuid := '0a0a0a0a-0000-4000-8000-0000000a0a01';
  r record; ids uuid[];
BEGIN
  FOR r IN SELECT id FROM lotes_compra WHERE tenant_id=t AND fornecedor_id=f LOOP
    SELECT array_agg(id) INTO ids FROM animais WHERE tenant_id=t AND lote_compra_id=r.id;
    IF ids IS NOT NULL THEN
      DELETE FROM pesagens WHERE animal_id = ANY(ids);
      DELETE FROM pasto_movimentacoes WHERE animal_id = ANY(ids);
      DELETE FROM historico_movimentacao_animal WHERE animal_id = ANY(ids);
      DELETE FROM animais WHERE id = ANY(ids);
    END IF;
    DELETE FROM contas_pagar WHERE tenant_id=t AND compra_id=r.id;
    DELETE FROM lotes_compra WHERE id=r.id;
  END LOOP;
  DELETE FROM parceiros WHERE id=f AND tenant_id=t;
END $c$;
select (select count(*) from parceiros where id='0a0a0a0a-0000-4000-8000-0000000a0a01') parceiro,
       (select count(*) from lotes_compra where fornecedor_id='0a0a0a0a-0000-4000-8000-0000000a0a01') lotes,
       (select count(*) from contas_pagar where fornecedor_id='0a0a0a0a-0000-4000-8000-0000000a0a01') contas;
