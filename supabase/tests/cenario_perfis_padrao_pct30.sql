-- PCT-30 (SAAS-15): perfis padrão. Roda dentro de BEGIN ... ROLLBACK junto com a migration
-- 20270415100000_pct30_perfis_padrao.sql. NÃO traz BEGIN/ROLLBACK: quem roda coloca.
DO $$
DECLARE
  v_t uuid := gen_random_uuid();
  v_n integer;
  v_cont jsonb;
  v_antes integer;
BEGIN
  -- 1) cliente novo (gatilho): nasce com os 7 perfis padrão (o clone do tenant modelo pode trazer outros)
  INSERT INTO public.tenants (id, nome) VALUES (v_t, 'ZZ30 Perfis Padrao');
  SELECT count(*) INTO v_n FROM public.perfis_usuario WHERE tenant_id = v_t
     AND nome IN ('Proprietário','Gerente da Fazenda','Capataz / Vaqueiro','Veterinário','Comprador','Financeiro','Contador');
  IF v_n <> 7 THEN RAISE EXCEPTION 'passo 1: esperava 7 perfis padrão, veio %', v_n; END IF;

  -- 2) idempotente: chamar de novo não cria mais nada
  SELECT count(*) INTO v_antes FROM public.perfis_usuario WHERE tenant_id = v_t;
  IF public.fn_criar_perfis_padrao(v_t, true) <> 0 OR public.fn_criar_perfis_padrao(v_t) <> 0 THEN RAISE EXCEPTION 'passo 2: criou de novo'; END IF;
  SELECT count(*) INTO v_n FROM public.perfis_usuario WHERE tenant_id = v_t;
  IF v_n <> v_antes THEN RAISE EXCEPTION 'passo 2: de % para % perfis', v_antes, v_n; END IF;

  -- 3) conteúdo: Contador só lê; Proprietário não exclui administração; requisição com create
  SELECT permissoes INTO v_cont FROM public.perfis_usuario WHERE tenant_id = v_t AND nome = 'Contador';
  IF v_cont->'financeiro' <> '["read"]'::jsonb OR v_cont ? 'bovinocultura' THEN RAISE EXCEPTION 'passo 3: Contador %', v_cont; END IF;
  SELECT permissoes INTO v_cont FROM public.perfis_usuario WHERE tenant_id = v_t AND nome = 'Proprietário';
  IF v_cont->'admin_users' <> '["read","write"]'::jsonb OR NOT (v_cont->'logistica_requisicao' ? 'create') THEN RAISE EXCEPTION 'passo 3: Proprietário %', v_cont; END IF;

  -- 4) quem já tem perfil não é tocado
  DELETE FROM public.perfis_usuario WHERE tenant_id = v_t AND nome <> 'Contador';
  IF public.fn_criar_perfis_padrao(v_t) <> 0 THEN RAISE EXCEPTION 'passo 4: mexeu em tenant com perfil'; END IF;

  -- 5) o modelo (is_template) nunca recebe perfis
  SELECT count(*) INTO v_antes FROM public.perfis_usuario p JOIN public.tenants t ON t.id = p.tenant_id WHERE t.is_template;
  PERFORM public.fn_criar_perfis_padrao(t.id) FROM public.tenants t WHERE t.is_template;
  SELECT count(*) INTO v_n FROM public.perfis_usuario p JOIN public.tenants t ON t.id = p.tenant_id WHERE t.is_template;
  IF v_n <> v_antes THEN RAISE EXCEPTION 'passo 5: modelo ganhou perfis'; END IF;

  -- 6) a ordem do ajuste dos clientes antigos: nenhum cliente (fora o modelo) fica sem perfil
  SELECT count(*) INTO v_n FROM public.tenants t WHERE NOT COALESCE(t.is_template,false)
     AND NOT EXISTS (SELECT 1 FROM public.perfis_usuario p WHERE p.tenant_id = t.id);
  IF v_n <> 0 THEN RAISE EXCEPTION 'passo 6: % clientes sem perfil', v_n; END IF;

  RAISE NOTICE 'cenario perfis padrao PCT-30: 6 passos OK';
END $$;
