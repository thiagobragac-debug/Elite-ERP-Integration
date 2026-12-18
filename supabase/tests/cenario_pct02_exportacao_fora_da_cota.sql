-- PCT-02 · exportação de dados (bucket 'exports') não conta na cota de armazenamento.
-- Roda tudo e termina em RAISE EXCEPTION (rollback): o resultado vem no texto do erro P0001.
DO $t$
DECLARE
  v_t uuid := gen_random_uuid();
  v_ex bigint;
  v_ok text := 'OK';
BEGIN
  INSERT INTO storage.objects (bucket_id, name, metadata)
  VALUES ('estoque-anexos', v_t::text || '/nota.pdf', '{"size": 1000}'::jsonb),
         ('exports', v_t::text || '/dados-teste.zip', '{"size": 50000}'::jsonb),
         ('estoque-anexos', 'solto-' || v_t::text || '.txt', jsonb_build_object('size', 200, 'tenant_id', v_t::text));

  v_ex := public.get_tenant_storage_usage(v_t);
  -- 1000 (pasta do tenant) + 200 (solto marcado com o tenant); os 50000 do ZIP de exportação ficam de fora
  IF v_ex <> 1200 THEN
    v_ok := 'FALHOU: esperado 1200, veio ' || v_ex;
  END IF;
  IF has_function_privilege('anon', 'public.get_tenant_storage_usage(uuid)', 'execute') THEN
    v_ok := v_ok || ' | FALHOU: anon executa a função';
  END IF;
  RAISE EXCEPTION 'CENARIO_PCT02_EXPORTACAO_FORA_DA_COTA % (uso=%)', v_ok, v_ex;
END $t$;
