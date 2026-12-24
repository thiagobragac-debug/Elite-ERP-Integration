-- Lote 8 / FIN-17: adiantamento a fornecedor passa pela aprovação de Contas a Pagar. NÃO roda sozinho e NÃO tem
-- BEGIN/ROLLBACK: monte BEGIN; + migration 20270430900000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  forn uuid := '14e4d05e-9501-4533-b636-b9ab6d93cc47';
  cli uuid := '8e64e06f-0f08-4816-b3e2-61893e03ec18';
  cta uuid := 'c5a7d780-2ec8-417a-994b-299abe435338';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  u2 uuid := gen_random_uuid(); u3 uuid := gen_random_uuid();
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  s0 numeric; j jsonb; p uuid; q uuid; msg text; rel text; falhas int; adi0 int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  UPDATE periodos_contabeis SET status = 'ABERTO' WHERE tenant_id = t;
  DELETE FROM approval_rules WHERE tenant_id = t;
  INSERT INTO approval_rules (tenant_id, module, stages, active, min_amount, approvers) VALUES (t, 'Contas a Pagar', 1, true, 5000, '[]');
  INSERT INTO auth.users (id, email) VALUES (u2, 'zz8b@exemplo.invalid'), (u3, 'zz8c@exemplo.invalid');
  INSERT INTO profiles (id) VALUES (u2), (u3) ON CONFLICT DO NOTHING;
  UPDATE profiles x SET tenant_id = t, role = o.role, cargo_id = o.cargo_id FROM profiles o WHERE o.id = u1 AND x.id IN (u2, u3);
  SELECT saldo_atual INTO s0 FROM contas_bancarias WHERE id = cta;
  SELECT count(*) INTO adi0 FROM adiantamentos WHERE tenant_id = t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  j := public.registrar_adiantamento_idem('zz8-k0', forn, 'FORNECEDOR', 4999.99, hoje, cta, 'abaixo do limite', NULL, f);
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) SELECT 'abaixo do limite: sai na hora', (s0 - saldo_atual) || '/' || (j ? 'aguardando_aprovacao'), '4999.99/false' FROM contas_bancarias WHERE id = cta;
  j := public.registrar_adiantamento(cli, 'CLIENTE', 9000, hoje, cta, 'de cliente', NULL, f);
  INSERT INTO zz(n, obt, esp) SELECT 'de cliente: não pede aprovação', (saldo_atual - s0)::text, '4000.01' FROM contas_bancarias WHERE id = cta;
  SELECT saldo_atual INTO s0 FROM contas_bancarias WHERE id = cta;

  EXECUTE 'SET LOCAL ROLE authenticated';
  j := public.registrar_adiantamento_idem('zz8-k1', forn, 'FORNECEDOR', 5000, hoje, cta, 'sinal', NULL, f);
  p := (j->>'id')::uuid;
  j := public.registrar_adiantamento_idem('zz8-k1', forn, 'FORNECEDOR', 5000, hoje, cta, 'sinal', NULL, f);
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('no limite: vira pedido (e reenviar não duplica)', (j->>'aguardando_aprovacao') || '/' || (j->>'duplicado') || '/' || ((j->>'id')::uuid = p), 'true/true/true');
  INSERT INTO zz(n, obt, esp) SELECT 'nada saiu do banco', (saldo_atual - s0) || '/' || (SELECT count(*) - adi0 FROM adiantamentos WHERE tenant_id = t), '0.00/2' FROM contas_bancarias WHERE id = cta;
  INSERT INTO zz(n, obt, esp) SELECT 'entra na fila', type || '/' || amount || '/' || status || '/' || description, 'Contas a Pagar/5000.00/pending/Adiantamento a fornecedor: ZZ VENDEDOR DE GADO (sinal)' FROM approval_queue WHERE reference_id = p::text;
  SELECT id INTO q FROM approval_queue WHERE reference_id = p::text;
  BEGIN PERFORM public.pagar_adiantamento_aprovado(p); msg := 'PAGOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('sem aprovação não paga', msg, 'Este adiantamento ainda não foi aprovado e não pode ser pago.');
  BEGIN PERFORM public.aprovacao_decidir(q, 'approved'); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 12); END;
  INSERT INTO zz(n, obt, esp) VALUES ('quem pediu não aprova', msg, 'Quem lançou ');
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN UPDATE adiantamentos_solicitacoes SET situacao = 'APROVADO' WHERE id = p; msg := 'MUDOU'; EXCEPTION WHEN insufficient_privilege THEN msg := 'negado'; END;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('ninguém marca aprovado direto na tabela', msg, 'negado');
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM public.fn_adiantamento_lancar(t, forn, 'FORNECEDOR', 9999, hoje, cta, 'x', NULL, f); msg := 'LANCOU'; EXCEPTION WHEN insufficient_privilege THEN msg := 'negado'; END;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('função interna não é chamável', msg, 'negado');

  -- recusar, reverter e aprovar
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u2, 'role', 'authenticated', 'email', 'zz8b@exemplo.invalid')::text, true);
  INSERT INTO zz(n, obt, esp) SELECT 'aparece para o aprovador', count(*)::text, '1' FROM public.aprovacao_pendencias() WHERE queue_id = q;
  PERFORM public.aprovacao_decidir(q, 'rejected', 'valor alto');
  INSERT INTO zz(n, obt, esp) SELECT 'recusado', situacao || '/' || motivo, 'RECUSADO/valor alto' FROM adiantamentos_solicitacoes WHERE id = p;
  BEGIN PERFORM public.pagar_adiantamento_aprovado(p); msg := 'PAGOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('recusado não paga', msg, 'Este adiantamento foi recusado na aprovação e não pode ser pago.');
  PERFORM public.aprovacao_decidir(q, 'reverted', 'reavaliado');
  PERFORM public.aprovacao_decidir(q, 'approved');
  INSERT INTO zz(n, obt, esp) SELECT 'aprovado depois de reverter', situacao || '/' || coalesce(motivo, '-'), 'APROVADO/-' FROM adiantamentos_solicitacoes WHERE id = p;
  INSERT INTO zz(n, obt, esp) SELECT 'aprovar não paga', (saldo_atual - s0)::text, '0.00' FROM contas_bancarias WHERE id = cta;

  -- pagar
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  BEGIN PERFORM public.pagar_adiantamento_aprovado(p, hoje + 1); msg := 'PAGOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 24); END;
  INSERT INTO zz(n, obt, esp) VALUES ('data futura recusada', msg, 'A data do adiantamento n');
  EXECUTE 'SET LOCAL ROLE authenticated';
  j := public.pagar_adiantamento_aprovado(p, hoje - 1);
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) SELECT 'pagar tira do banco e cria o adiantamento', (saldo_atual - s0) || '/' || (SELECT a.status || '/' || a.valor || '/' || a.tipo || '/' || (hoje - a.data) FROM adiantamentos a WHERE a.id = (j->>'id')::uuid), '-5000.00/ABERTO/5000.00/FORNECEDOR/1' FROM contas_bancarias WHERE id = cta;
  BEGIN PERFORM public.pagar_adiantamento_aprovado(p); msg := 'PAGOU'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('não paga duas vezes', msg, 'Este adiantamento já foi pago.');
  BEGIN PERFORM public.cancelar_pedido_adiantamento(p, 'mudei de ideia'); msg := 'CANCELOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 30); END;
  INSERT INTO zz(n, obt, esp) VALUES ('pago não se cancela pelo pedido', msg, 'Este adiantamento já foi pago.');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u2, 'role', 'authenticated', 'email', 'zz8b@exemplo.invalid')::text, true);
  BEGIN PERFORM public.aprovacao_decidir(q, 'reverted', 'tarde demais'); msg := 'REVERTEU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 27); END;
  INSERT INTO zz(n, obt, esp) VALUES ('aprovação de pago não reverte', msg, 'O adiantamento já foi pago:');
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  PERFORM public.cancelar_adiantamento((j->>'id')::uuid, 'estorno de teste');
  INSERT INTO zz(n, obt, esp) SELECT 'cancelar o adiantamento pago devolve ao banco', (saldo_atual - s0)::text, '0.00' FROM contas_bancarias WHERE id = cta;

  -- desistir de um pedido
  j := public.registrar_adiantamento(forn, 'FORNECEDOR', 8000, hoje, cta, NULL, NULL, f);
  p := (j->>'id')::uuid;
  PERFORM public.cancelar_pedido_adiantamento(p, 'negócio desfeito');
  INSERT INTO zz(n, obt, esp) SELECT 'desistir sai da fila', s.situacao || '/' || s.motivo || '/' || a.status, 'CANCELADO/negócio desfeito/rejected' FROM adiantamentos_solicitacoes s JOIN approval_queue a ON a.reference_id = s.id::text WHERE s.id = p;
  SELECT id INTO q FROM approval_queue WHERE reference_id = p::text;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u3, 'role', 'authenticated', 'email', 'zz8c@exemplo.invalid')::text, true);
  BEGIN PERFORM public.aprovacao_decidir(q, 'reverted', 'quero de volta'); msg := 'REVERTEU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 38); END;
  INSERT INTO zz(n, obt, esp) VALUES ('cancelado não volta para a fila', msg, 'O pedido de adiantamento foi cancelado');
  -- duas etapas
  UPDATE approval_rules SET stages = 2 WHERE tenant_id = t;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  p := (public.registrar_adiantamento(forn, 'FORNECEDOR', 7000, hoje, cta, NULL, NULL, f)->>'id')::uuid;
  SELECT id INTO q FROM approval_queue WHERE reference_id = p::text;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u2, 'role', 'authenticated', 'email', 'zz8b@exemplo.invalid')::text, true);
  PERFORM public.aprovacao_decidir(q, 'approved');
  INSERT INTO zz(n, obt, esp) SELECT 'uma de duas etapas ainda aguarda', situacao, 'AGUARDANDO' FROM adiantamentos_solicitacoes WHERE id = p;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u3, 'role', 'authenticated', 'email', 'zz8c@exemplo.invalid')::text, true);
  PERFORM public.aprovacao_decidir(q, 'approved');
  INSERT INTO zz(n, obt, esp) SELECT 'segunda etapa libera', situacao, 'APROVADO' FROM adiantamentos_solicitacoes WHERE id = p;
  -- outra empresa não enxerga
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT count(*)::text INTO msg FROM adiantamentos_solicitacoes;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) VALUES ('quem é de fora não vê', msg, '0');

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp),
         string_agg(CASE WHEN obt IS NOT DISTINCT FROM esp THEN 'OK    ' ELSE 'FALHA ' END || n || CASE WHEN obt IS DISTINCT FROM esp THEN ' = ' || coalesce(obt, 'nulo') || ' (esperado ' || esp || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s) em %)\n%', falhas, (SELECT count(*) FROM zz), rel;
END $caso$;
