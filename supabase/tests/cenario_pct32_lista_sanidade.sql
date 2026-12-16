-- PCT-32 — lista da Sanidade oculta CANCELADO e lembretes de protocolo (SAN-20 / SAN-15 item 4). Rodar DENTRO de
-- BEGIN ... ROLLBACK (o fim levanta exceção e reverte), depois da migration 20270306110000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; a uuid; r jsonb; n int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-L','F','ATIVO',h - interval '40 months',420) RETURNING id INTO a;
  INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, titulo, tipo, status, data_manejo, origem) VALUES
    (T,F,a,'ZZ32L manual','vacina','REALIZADO',h,'MANUAL'),
    (T,F,a,'ZZ32L cancelado','vacina','CANCELADO',h,'MANUAL'),
    (T,F,a,'ZZ32L proto','medicamento','PENDENTE',h + 3,'PROTOCOLO_REPRODUTIVO');
  r := sanidade_listar_filtrado(T, F, 'ZZ32L', false, NULL, NULL, false, NULL, NULL, 0, h, 50, 0);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'total')::int = 1,'L1 padrão: só o manejo manual (sem cancelado nem lembrete de protocolo)', r->>'total');
  r := sanidade_listar_filtrado(T, F, 'ZZ32L', false, 'CANCELADO', NULL, false, NULL, NULL, 0, h, 50, 0);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'total')::int = 1,'L2 filtro CANCELADO mostra o cancelado', r->>'total');
  r := sanidade_listar_filtrado(T, F, 'ZZ32L', false, NULL, NULL, true, NULL, NULL, 0, h, 50, 0);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'total')::int = 1,'L3 aba De protocolos mostra o lembrete do protocolo', r->>'total');
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 LISTA (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
