-- PCT-31 (REB-35) — importação de rebanho grava a pesagem inicial com tipo ENTRADA.
-- Depois da migration 20270324200000. Termina em RAISE EXCEPTION (desfaz tudo sozinho, sem BEGIN). Prefixo ZZ31IE.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  j jsonb; tp text; n int;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', U::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SET LOCAL ROLE authenticated;
  j := rpc_importar_animais(T, F, jsonb_build_array(jsonb_build_object('linha', 2, 'brinco', 'ZZ31IE-1', 'sexo', 'M', 'raca', 'Nelore', 'peso_atual', 250)));
  RESET ROLE;
  SELECT p.tipo, count(*) OVER () INTO tp, n FROM pesagens p JOIN animais a ON a.id = p.animal_id
   WHERE a.brinco = 'ZZ31IE-1' AND p.deleted_at IS NULL LIMIT 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (tp = 'ENTRADA' AND n = 1, 'REB-35 importação grava a pesagem inicial como ENTRADA', coalesce(tp,'sem pesagem') || ' / ' || j::text);
END $t$;

DO $t$
BEGIN
  RAISE EXCEPTION 'RESULTADO (rollback automático): %',
    (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe, ''), E'\n' ORDER BY n) FROM _r);
END $t$;
