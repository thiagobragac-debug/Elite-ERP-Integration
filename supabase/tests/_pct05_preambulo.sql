-- Preâmbulo dos cenários do PCT-05 (fazendas permitidas). NÃO roda sozinho.
-- Uso (ensaiando migrations ainda não aplicadas; tudo numa transação que termina em erro = rollback):
--   cat <migrations...> _pct05_preambulo.sql cenario_pct05_X.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Para rodar só o cenário contra migrations já aplicadas: cat _pct05_preambulo.sql cenario_pct05_X.sql
--
-- Simulação: o usuário real do dono (SAAS_ADMIN) vira, dentro da transação, um USER do tenant Elite Agro com um
-- perfil de teste. O papel do banco passa a ser `authenticated`: o RLS vale de verdade.
-- Fixtures (como dono, sessão nula): fazenda A = Santa Clara (já existe), fazenda B = ZZ05 Fazenda B, com depósito,
-- lote, animal, conta a pagar e movimentação em cada uma, mais um produto ZZ05.
-- Helpers: zz05_adm limpa o JWT durante a execução (senão o gatilho de fazenda barra a preparação do cenário).

BEGIN;

CREATE TABLE public.zz05_res (n serial, caso text, ok boolean, detalhe text);
CREATE TABLE public.zz05_ctx (k text PRIMARY KEY, v text);

CREATE FUNCTION public.zz05_log(p_caso text, p_ok boolean, p_det text DEFAULT NULL) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  INSERT INTO public.zz05_res (caso, ok, detalhe) VALUES (p_caso, p_ok, p_det)
$$;

CREATE FUNCTION public.zz05_v(p_k text) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$ SELECT v FROM public.zz05_ctx WHERE k = p_k $$;

-- troca as permissões do perfil de teste
CREATE FUNCTION public.zz05_perfil(p jsonb) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  UPDATE public.perfis_usuario SET permissoes = p WHERE nome = 'ZZ05 perfil teste'
$$;

-- define fazendas_permitidas e o papel do usuário simulado (NULL = sem restrição)
CREATE FUNCTION public.zz05_fazendas(p uuid[], p_role text DEFAULT 'USER') RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  UPDATE public.profiles SET fazendas_permitidas = p, role = p_role WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c'
$$;

-- executa SQL como dono, sem sessão (preparar dados no meio do cenário)
CREATE FUNCTION public.zz05_adm(p_sql text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_claims text := current_setting('request.jwt.claims', true);
BEGIN
  PERFORM set_config('request.jwt.claims', '', true);
  EXECUTE p_sql;
  PERFORM set_config('request.jwt.claims', coalesce(v_claims, ''), true);
END $$;

-- executa SQL como o usuário simulado; devolve 'OK' ou a mensagem de erro
CREATE FUNCTION public.zz05_tenta(p_sql text) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN 'OK';
EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;

-- consulta numérica como o usuário simulado
CREATE FUNCTION public.zz05_conta(p_sql text) RETURNS numeric
LANGUAGE plpgsql AS $$
DECLARE n numeric;
BEGIN EXECUTE p_sql INTO n; RETURN n;
EXCEPTION WHEN OTHERS THEN RETURN -1; END $$;

-- consulta de texto como o usuário simulado
CREATE FUNCTION public.zz05_texto(p_sql text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE t text;
BEGIN EXECUTE p_sql INTO t; RETURN t;
EXCEPTION WHEN OTHERS THEN RETURN 'ERRO: ' || SQLERRM; END $$;

-- consulta numérica como dono
CREATE FUNCTION public.zz05_admn(p_sql text) RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE n numeric;
BEGIN EXECUTE p_sql INTO n; RETURN n; END $$;

CREATE FUNCTION public.zz05_espera(p_caso text, p_sql text, p_ok boolean, p_trecho text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r text := public.zz05_tenta(p_sql); v_ok boolean;
BEGIN
  v_ok := ((r = 'OK') = p_ok) AND (p_ok OR p_trecho IS NULL OR r ILIKE '%' || p_trecho || '%');
  PERFORM public.zz05_log(p_caso, v_ok, CASE WHEN v_ok THEN NULL ELSE 'esperava ' || CASE WHEN p_ok THEN 'sucesso' ELSE 'recusa' || coalesce(' com "' || p_trecho || '"', '') END || '; veio: ' || r END);
END $$;

CREATE FUNCTION public.zz05_espera_n(p_caso text, p_sql text, p_esperado numeric) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r numeric := public.zz05_conta(p_sql);
BEGIN
  PERFORM public.zz05_log(p_caso, r = p_esperado, CASE WHEN r = p_esperado THEN NULL ELSE 'esperava ' || p_esperado || '; veio ' || r END);
END $$;

-- a RPC devolve jsonb {success,error}: espera sucesso ou recusa com trecho
CREATE FUNCTION public.zz05_espera_json(p_caso text, p_sql text, p_ok boolean, p_trecho text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r text := public.zz05_texto(p_sql); v_ok boolean; v_sucesso boolean;
BEGIN
  v_sucesso := r NOT LIKE 'ERRO:%' AND r ~ '"success": ?true';
  v_ok := (v_sucesso = p_ok) AND (p_ok OR p_trecho IS NULL OR r ILIKE '%' || p_trecho || '%');
  PERFORM public.zz05_log(p_caso, v_ok, CASE WHEN v_ok THEN NULL ELSE 'esperava ' || CASE WHEN p_ok THEN 'sucesso' ELSE 'recusa' || coalesce(' com "' || p_trecho || '"', '') END || '; veio: ' || left(r, 300) END);
END $$;

CREATE FUNCTION public.zz05_fim() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_txt text; v_falhas int; v_total int;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE NOT ok) INTO v_total, v_falhas FROM public.zz05_res;
  SELECT string_agg((CASE WHEN ok THEN 'OK     ' ELSE 'FALHA  ' END) || caso || coalesce('  -> ' || detalhe, ''), E'\n' ORDER BY n) INTO v_txt FROM public.zz05_res;
  RAISE EXCEPTION E'\n===== PCT-05: % verificacoes, % falha(s) =====\n%\n', v_total, v_falhas, v_txt;
END $$;


DO $setup$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_a uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';   -- Santa Clara
  v_b uuid;
  v_p uuid; v_prod uuid; v_depa uuid; v_depb uuid; v_lotea uuid; v_lotb uuid; v_anb uuid; v_ana uuid; v_cpa uuid; v_cpb uuid;
BEGIN
  INSERT INTO public.perfis_usuario (tenant_id, nome, permissoes) VALUES (v_t, 'ZZ05 perfil teste', '[]'::jsonb) RETURNING id INTO v_p;
  UPDATE public.profiles SET role = 'USER', perfil_id = v_p, fazendas_permitidas = NULL WHERE id = v_u;

  INSERT INTO public.fazendas (tenant_id, nome) VALUES (v_t, 'ZZ05 Fazenda B') RETURNING id INTO v_b;
  INSERT INTO public.produtos (tenant_id, nome) VALUES (v_t, 'ZZ05 Produto') RETURNING id INTO v_prod;
  INSERT INTO public.depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_a, 'ZZ05 Deposito A') RETURNING id INTO v_depa;
  INSERT INTO public.depositos (tenant_id, fazenda_id, nome) VALUES (v_t, v_b, 'ZZ05 Deposito B') RETURNING id INTO v_depb;
  INSERT INTO public.lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_a, 'ZZ05 Lote A') RETURNING id INTO v_lotea;
  INSERT INTO public.lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_b, 'ZZ05 Lote B') RETURNING id INTO v_lotb;
  INSERT INTO public.animais (tenant_id, fazenda_id, brinco) VALUES (v_t, v_a, 'ZZ05-A1') RETURNING id INTO v_ana;
  INSERT INTO public.animais (tenant_id, fazenda_id, brinco) VALUES (v_t, v_b, 'ZZ05-B1') RETURNING id INTO v_anb;
  INSERT INTO public.contas_pagar (tenant_id, fazenda_id, valor_total, data_vencimento, descricao) VALUES (v_t, v_a, 10, current_date, 'ZZ05 CP A') RETURNING id INTO v_cpa;
  INSERT INTO public.contas_pagar (tenant_id, fazenda_id, valor_total, data_vencimento, descricao) VALUES (v_t, v_b, 20, current_date, 'ZZ05 CP B') RETURNING id INTO v_cpb;
  INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, origem_destino)
    VALUES (v_t, v_a, v_prod, v_depa, 'ENTRADA', 10, 2, 'ZZ05 entrada A');
  INSERT INTO public.movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, origem_destino)
    VALUES (v_t, v_b, v_prod, v_depb, 'ENTRADA', 10, 2, 'ZZ05 entrada B');

  INSERT INTO public.zz05_ctx VALUES
    ('t', v_t::text), ('a', v_a::text), ('b', v_b::text), ('prod', v_prod::text),
    ('depa', v_depa::text), ('depb', v_depb::text), ('lotea', v_lotea::text), ('lotb', v_lotb::text),
    ('ana', v_ana::text), ('anb', v_anb::text), ('cpa', v_cpa::text), ('cpb', v_cpb::text);
END $setup$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"4e46f198-1c90-4356-81cd-9a13492ff61c","role":"authenticated"}', true);
