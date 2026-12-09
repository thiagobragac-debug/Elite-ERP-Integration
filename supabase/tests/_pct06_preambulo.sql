-- Preâmbulo do cenário do PCT-06 (alçadas de aprovação no servidor). NÃO roda sozinho.
-- Uso (em C:\Saas, ensaiando a migration ainda não aplicada; tudo termina em erro = rollback):
--   cat supabase/migrations/20261221700000_pct06_alcadas_no_servidor.sql supabase/tests/_pct06_preambulo.sql \
--       supabase/tests/cenario_pct06_alcadas.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada a migration: só o preâmbulo + o cenário.
--
-- Usuários reais do tenant QA COMPRAS (ad7620c4-…), sem alterar nada de forma permanente (rollback no fim):
--   oper  = QA Compras Operador   (compras ler/gravar)            -> o "lançador"
--   aprov = QA Compras Aprovador  (compras ler/gravar/aprovar/excluir)
--   leit  = QA Compras Leitura    (compras ler)                   -> vira 2º aprovador quando o cenário troca o perfil
--   dono  = usuário do dono do SaaS (SAAS_ADMIN, de outro tenant) -> não alcança a fila do cliente sem sessão de suporte
-- O papel do banco passa a ser `authenticated`, então RLS e gatilhos valem de verdade.

BEGIN;

CREATE TABLE public.zz06_res (n serial, caso text, ok boolean, detalhe text);

CREATE FUNCTION public.zz06_log(p_caso text, p_ok boolean, p_det text DEFAULT NULL) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  INSERT INTO public.zz06_res (caso, ok, detalhe) VALUES (p_caso, p_ok, p_det)
$$;

-- executa SQL como dono (preparar/conferir dados no meio do cenário)
CREATE FUNCTION public.zz06_adm(p_sql text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN EXECUTE p_sql; END $$;

-- consulta numérica como dono
CREATE FUNCTION public.zz06_admn(p_sql text) RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE n numeric;
BEGIN EXECUTE p_sql INTO n; RETURN n; END $$;

-- consulta de texto como dono
CREATE FUNCTION public.zz06_admt(p_sql text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE t text;
BEGIN EXECUTE p_sql INTO t; RETURN t; END $$;

-- troca o usuário logado (claims do JWT)
CREATE FUNCTION public.zz06_como(p_quem text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE v_id uuid; v_mail text;
BEGIN
  SELECT x.id, x.mail INTO v_id, v_mail FROM (VALUES
    ('oper',  '8ab0c0fb-008b-4299-8e89-8630bee225e2'::uuid, 'orbsajvz@sharklasers.com'),
    ('aprov', '2da449b6-3691-4ff4-9a6f-74fa1c179ce7'::uuid, 'qaaprov8421@sharklasers.com'),
    ('leit',  '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466'::uuid, 'qaleit8421@sharklasers.com'),
    ('dono',  '4e46f198-1c90-4356-81cd-9a13492ff61c'::uuid, 'dono@zz06.test')
  ) AS x(quem, id, mail) WHERE x.quem = p_quem;
  PERFORM set_config('request.jwt.claims',
    json_build_object('sub', v_id, 'role', 'authenticated', 'email', v_mail)::text, true);
END $$;

-- executa SQL como o usuário atual; devolve 'OK' ou a mensagem de erro
CREATE FUNCTION public.zz06_tenta(p_sql text) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN EXECUTE p_sql; RETURN 'OK';
EXCEPTION WHEN OTHERS THEN RETURN SQLERRM; END $$;

CREATE FUNCTION public.zz06_conta(p_sql text) RETURNS numeric
LANGUAGE plpgsql AS $$
DECLARE n numeric;
BEGIN EXECUTE p_sql INTO n; RETURN n;
EXCEPTION WHEN OTHERS THEN RETURN -1; END $$;

-- p_ok = true: espera sucesso; p_ok = false: espera recusa (com trecho opcional da mensagem)
CREATE FUNCTION public.zz06_espera(p_caso text, p_sql text, p_ok boolean, p_trecho text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r text := public.zz06_tenta(p_sql); v_ok boolean;
BEGIN
  v_ok := ((r = 'OK') = p_ok) AND (p_ok OR p_trecho IS NULL OR r ILIKE '%' || p_trecho || '%');
  PERFORM public.zz06_log(p_caso, v_ok, CASE WHEN v_ok THEN NULL ELSE 'esperava ' || CASE WHEN p_ok THEN 'sucesso' ELSE 'recusa' || coalesce(' com "' || p_trecho || '"', '') END || '; veio: ' || r END);
END $$;

-- contagem esperada, consulta como o usuário atual
CREATE FUNCTION public.zz06_espera_n(p_caso text, p_sql text, p_esperado numeric) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r numeric := public.zz06_conta(p_sql);
BEGIN
  PERFORM public.zz06_log(p_caso, r = p_esperado, CASE WHEN r = p_esperado THEN NULL ELSE 'esperava ' || p_esperado || '; veio ' || coalesce(r::text, 'null') END);
END $$;

-- contagem esperada, consulta como dono
CREATE FUNCTION public.zz06_espera_adm(p_caso text, p_sql text, p_esperado numeric) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r numeric := public.zz06_admn(p_sql);
BEGIN
  PERFORM public.zz06_log(p_caso, r = p_esperado, CASE WHEN r = p_esperado THEN NULL ELSE 'esperava ' || p_esperado || '; veio ' || coalesce(r::text, 'null') END);
END $$;

-- texto esperado, consulta como dono
CREATE FUNCTION public.zz06_espera_txt(p_caso text, p_sql text, p_esperado text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE r text := public.zz06_admt(p_sql);
BEGIN
  PERFORM public.zz06_log(p_caso, r IS NOT DISTINCT FROM p_esperado, CASE WHEN r IS NOT DISTINCT FROM p_esperado THEN NULL ELSE 'esperava ' || coalesce(p_esperado, 'null') || '; veio ' || coalesce(r, 'null') END);
END $$;

CREATE FUNCTION public.zz06_fim() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_txt text; v_falhas int; v_total int;
BEGIN
  SELECT count(*), count(*) FILTER (WHERE NOT ok) INTO v_total, v_falhas FROM public.zz06_res;
  SELECT string_agg((CASE WHEN ok THEN 'OK     ' ELSE 'FALHA  ' END) || caso || coalesce('  -> ' || detalhe, ''), E'\n' ORDER BY n) INTO v_txt FROM public.zz06_res;
  RAISE EXCEPTION E'\n===== PCT-06: % verificacoes, % falha(s) =====\n%\n', v_total, v_falhas, v_txt;
END $$;

-- item da fila para o pedido de número p_num (o pendente, se houver; now() é igual dentro da transação)
CREATE FUNCTION public.zz06_qid(p_num text) RETURNS uuid
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT q.id FROM public.approval_queue q JOIN public.pedidos_compra p ON p.id::text = q.reference_id
   WHERE q.reference_table = 'pedidos_compra' AND p.numero_pedido = p_num
   ORDER BY (q.status = 'pending') DESC, q.ctid DESC LIMIT 1
$$;

-- situação do pedido de número p_num
CREATE FUNCTION public.zz06_pst(p_num text) RETURNS text
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT status FROM public.pedidos_compra WHERE numero_pedido = p_num
$$;

SET LOCAL ROLE authenticated;
SELECT public.zz06_como('oper');
