-- PCT-36d (MER-12) — get_dashboard_custeio devolve cabeca_dias (migration 20270317130000). Termina em erro = rollback.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC; GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v jsonb; v2 jsonb;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  v := public.mercado_ponto_equilibrio(T, NULL, NULL, 52, 0);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v ? 'cabeca_dias', 'C1 o ponto de equilibrio traz a chave cabeca_dias', left(v->>'cabeca_dias', 20));
  INSERT INTO _r(ok,teste,detalhe) VALUES (v ? 'custo_cabeca_dia' AND v ? 'animais_na_base', 'C2 chaves antigas continuam', 'ok');
  INSERT INTO _r(ok,teste,detalhe) VALUES (
    (v->>'cabeca_dias') IS NULL OR (v->>'custo_cabeca_dia') IS NULL OR (v->>'cabeca_dias')::numeric >= 0,
    'C3 cabeca_dias nao negativo; sem custo/dia, sem dias', COALESCE(v->>'cabeca_dias','nulo'));
END $t$;
DO $t$ DECLARE v text; BEGIN SELECT string_agg((CASE WHEN ok THEN 'OK ' ELSE 'FALHA ' END)||teste||' ['||COALESCE(detalhe,'')||']', E'\n' ORDER BY n) INTO v FROM _r; RAISE EXCEPTION E'ENSAIO PCT-36d cabeca_dias (revertido)\n%', v; END $t$;
