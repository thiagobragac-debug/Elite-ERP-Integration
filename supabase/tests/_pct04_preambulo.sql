-- Preâmbulo dos cenários do PCT-04 (permissão no servidor). NÃO roda sozinho.
-- Uso (em C:\Saas, ensaiando migrations ainda não aplicadas, tudo numa transação que termina em erro = rollback):
--   cat <migrations...> _pct04_preambulo.sql cenario_pct04_X.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- O arquivo de cenário começa com BEGIN implícito (abaixo) e termina com zz04_fim(), que levanta uma exceção
-- com o relatório; a exceção desfaz TUDO (migrations, perfis simulados, dados ZZ04).
-- Para rodar só o cenário contra migrations já aplicadas: cat _pct04_preambulo.sql cenario_pct04_X.sql
--
-- Simulação: o usuário real do dono (SAAS_ADMIN) vira, dentro da transação, um USER do tenant Elite Agro com um
-- perfil de teste cujas permissões o cenário troca com zz04_perfil('{"modulo":["read","write"]}').
-- O papel do banco passa a ser `authenticated`, então as políticas de RLS valem de verdade.

BEGIN;

CREATE TABLE public.zz04_res (n serial, caso text, ok boolean, detalhe text);

CREATE FUNCTION public.zz04_log(p_caso text, p_ok boolean, p_det text DEFAULT NULL) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  INSERT INTO public.zz04_res (caso, ok, detalhe) VALUES (p_caso, p_ok, p_det)
$$;

-- troca as permissões do perfil de teste (o usuário simulado usa esse perfil)
CREATE FUNCTION public.zz04_perfil(p jsonb) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  UPDATE public.perfis_usuario SET permissoes = p WHERE nome = 'ZZ04 perfil teste'
$$;

-- executa SQL como dono (preparar dados no meio do cenário)
CREATE FUNCTION public.zz04_adm(p_sql text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN EXECUTE p_sql; END $$;

-- executa SQL como o usuário simulado; devolve 'OK' ou a mensagem de erro
CREATE FUNCTION public.zz04_tenta(p_sql text) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN 'OK';
EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;

-- executa uma consulta que devolve um número (contagem) como o usuário simulado
CREATE FUNCTION public.zz04_conta(p_sql text) RETURNS numeric
LANGUAGE plpgsql AS $$
DECLARE n numeric;
BEGIN EXECUTE p_sql INTO n; RETURN n;
EXCEPTION WHEN OTHERS THEN RETURN -1; END $$;

-- registra um caso: espera sucesso (p_ok = true) ou recusa (p_ok = false, opcionalmente com um trecho da mensagem)
CREATE FUNCTION public.zz04_espera(p_caso text, p_sql text, p_ok boolean, p_trecho text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r text := public.zz04_tenta(p_sql); v_ok boolean;
BEGIN
  v_ok := ((r = 'OK') = p_ok) AND (p_ok OR p_trecho IS NULL OR r ILIKE '%' || p_trecho || '%');
  PERFORM public.zz04_log(p_caso, v_ok, CASE WHEN v_ok THEN NULL ELSE 'esperava ' || CASE WHEN p_ok THEN 'sucesso' ELSE 'recusa' || coalesce(' com "' || p_trecho || '"', '') END || '; veio: ' || r END);
END $$;

-- registra um caso numérico (contagem esperada)
CREATE FUNCTION public.zz04_espera_n(p_caso text, p_sql text, p_esperado numeric) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r numeric := public.zz04_conta(p_sql);
BEGIN
  PERFORM public.zz04_log(p_caso, r = p_esperado, CASE WHEN r = p_esperado THEN NULL ELSE 'esperava ' || p_esperado || '; veio ' || r END);
END $$;

-- consulta numérica feita como dono (conferir o que o usuário simulado não enxerga)
CREATE FUNCTION public.zz04_admn(p_sql text) RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE n numeric;
BEGIN EXECUTE p_sql INTO n; RETURN n; END $$;

-- como zz04_espera_n, mas a consulta roda como dono
CREATE FUNCTION public.zz04_espera_adm(p_caso text, p_sql text, p_esperado numeric) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r numeric := public.zz04_admn(p_sql);
BEGIN
  PERFORM public.zz04_log(p_caso, r = p_esperado, CASE WHEN r = p_esperado THEN NULL ELSE 'esperava ' || p_esperado || '; veio ' || coalesce(r::text, 'null') END);
END $$;

-- relatório final: levanta exceção (rollback de tudo)
CREATE FUNCTION public.zz04_fim() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_txt text; v_falhas int; v_total int;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE NOT ok) INTO v_total, v_falhas FROM public.zz04_res;
  SELECT string_agg((CASE WHEN ok THEN 'OK     ' ELSE 'FALHA  ' END) || caso || coalesce('  -> ' || detalhe, ''), E'\n' ORDER BY n) INTO v_txt FROM public.zz04_res;
  RAISE EXCEPTION E'\n===== PCT-04: % verificacoes, % falha(s) =====\n%\n', v_total, v_falhas, v_txt;
END $$;

-- p_ve: 'tudo' (o perfil vê todas as linhas que existem), 'nada' (zero linhas) ou 'algo' (vê só parte)
CREATE FUNCTION public.zz04_ve(p_caso text, p_tabela text, p_ve text, p_filtro text DEFAULT 'tenant_id = ''95f3aceb-a6ea-4654-b2c4-95e219f048d3''') RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_real numeric; v_ve numeric; v_ok boolean;
BEGIN
  v_real := public.zz04_admn(format('SELECT count(*) FROM public.%I WHERE %s', p_tabela, p_filtro));
  v_ve := public.zz04_conta(format('SELECT count(*) FROM public.%I WHERE %s', p_tabela, p_filtro));
  v_ok := v_real > 0 AND CASE p_ve WHEN 'tudo' THEN v_ve = v_real WHEN 'nada' THEN v_ve = 0 ELSE v_ve > 0 AND v_ve < v_real END;
  PERFORM public.zz04_log(p_caso, v_ok, CASE WHEN v_ok THEN NULL ELSE 'existem ' || v_real || ', o perfil vê ' || v_ve || ' (esperado: ' || p_ve || ')' END);
END $$;


DO $setup$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_p uuid;
BEGIN
  INSERT INTO public.perfis_usuario (tenant_id, nome, permissoes) VALUES (v_t, 'ZZ04 perfil teste', '[]'::jsonb) RETURNING id INTO v_p;
  UPDATE public.profiles SET role = 'USER', perfil_id = v_p, fazendas_permitidas = NULL WHERE id = v_u;
END $setup$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"4e46f198-1c90-4356-81cd-9a13492ff61c","role":"authenticated"}', true);
