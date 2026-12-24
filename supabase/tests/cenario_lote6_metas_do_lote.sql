-- Rodar SEMPRE dentro de BEGIN ... ROLLBACK, com as migrations 20270428200000 e 20270429050000 aplicadas antes.
DO $cenario$
DECLARE
  v_tenant uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  v_faz uuid;
  v_id uuid;
  v_ok int := 0;
  v_falhas text := '';
  c record;
  v_recusou boolean;
BEGIN
  SELECT id INTO v_faz FROM public.fazendas WHERE tenant_id = v_tenant LIMIT 1;
  FOR c IN SELECT * FROM (VALUES
    ('metas normais',            300::numeric, 420::numeric, 1.2::numeric, 54::numeric, false),
    ('tudo vazio',               NULL, NULL, NULL, NULL, false),
    ('zeros da tela',            0, 0, 0, 0, false),
    ('manutencao 450 = 450',     450, 450, 0, NULL, false),
    ('so entrada',               300, 0, 0, NULL, false),
    ('limites exatos',           300, 301, 2.5, 65, false),
    ('limites exatos de baixo',  300, 301, 0.05, 40, false),
    ('saida menor',              300, 250, 1, 54, true),
    ('gmd 9',                    300, 420, 9, 54, true),
    ('gmd 0,04',                 300, 420, 0.04, 54, true),
    ('gmd negativo',             300, 420, -1, 54, true),
    ('rendimento 90',            300, 420, 1, 90, true),
    ('rendimento 39',            300, 420, 1, 39, true),
    ('peso negativo',            -1, 420, 1, 54, true)
  ) t(nome, pe, pa, gmd, rend, deve_recusar) LOOP
    v_recusou := false;
    BEGIN
      INSERT INTO public.lotes (tenant_id, fazenda_id, nome, status, peso_entrada, peso_alvo, gmd_alvo, meta_rendimento_carcaca)
      VALUES (v_tenant, v_faz, 'ZZ L6 ' || c.nome, 'ATIVO', c.pe, c.pa, c.gmd, c.rend);
    EXCEPTION WHEN check_violation THEN
      v_recusou := true;
    END;
    IF v_recusou = c.deve_recusar THEN v_ok := v_ok + 1; ELSE v_falhas := v_falhas || ' | ' || c.nome; END IF;
  END LOOP;

  -- editar um lote bom para uma meta impossível também é recusado
  SELECT id INTO v_id FROM public.lotes WHERE tenant_id = v_tenant AND nome = 'ZZ L6 metas normais';
  BEGIN
    UPDATE public.lotes SET peso_alvo = 100 WHERE id = v_id;
    v_falhas := v_falhas || ' | update aceito';
  EXCEPTION WHEN check_violation THEN v_ok := v_ok + 1;
  END;
  -- e uma alteração comum continua funcionando
  UPDATE public.lotes SET descricao = 'ok' WHERE id = v_id;
  v_ok := v_ok + 1;

  -- lote antigo com meta fora da faixa continua podendo ser usado (a trava é sobre a meta digitada)
  ALTER TABLE public.lotes DISABLE TRIGGER trg_lotes_metas_possiveis;
  UPDATE public.lotes SET gmd_alvo = 9 WHERE id = v_id;
  ALTER TABLE public.lotes ENABLE TRIGGER trg_lotes_metas_possiveis;
  UPDATE public.lotes SET descricao = 'antigo' WHERE id = v_id;
  v_ok := v_ok + 1;
  -- o servidor recalcula a média de entrada acima do alvo (compra de gado mais pesado): não é barrado
  UPDATE public.lotes SET peso_entrada = 430 WHERE id = v_id;
  v_ok := v_ok + 1;

  RAISE EXCEPTION 'RELATORIO L6: % de 18 ok%', v_ok, v_falhas;
END
$cenario$;
