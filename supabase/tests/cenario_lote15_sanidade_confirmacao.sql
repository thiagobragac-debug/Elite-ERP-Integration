-- Lote 15 (G19 e depósito da confirmação): confirmar manejo agendado. NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + 20270505110000 (se não aplicada) + este arquivo. O RAISE do fim desfaz tudo.
-- Com a função antiga: o primeiro caso é recusado por falta de saldo e as chamadas com o reforço não existem.
-- Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  fa uuid; vazio uuid; cheio uuid; vac uuid; lo uuid; a1 uuid; a2 uuid;
  m1 uuid; m2 uuid; m3 uuid; m4 uuid; r uuid; msg text; rel text; falhas int;
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  INSERT INTO fazendas (tenant_id, nome) VALUES (t, 'ZZ15S A') RETURNING id INTO fa;
  -- o depósito mais antigo não tem a vacina
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, created_at) VALUES (t, fa, 'ZZ15S VAZIO', 'active', now() - interval '10 days') RETURNING id INTO vazio;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status, created_at) VALUES (t, fa, 'ZZ15S CHEIO', 'active', now() - interval '1 day') RETURNING id INTO cheio;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable) VALUES (t, 'ZZ15S VACINA', 'dose', 'dose', true) RETURNING id INTO vac;
  PERFORM registrar_movimentacoes_estoque(jsonb_build_array(jsonb_build_object('produto_id', vac, 'tipo', 'ENTRADA', 'quantidade', 50, 'deposito_id', cheio, 'custo_unitario', 3, 'data_movimentacao', hoje - 5, 'fazenda_id', fa, 'tenant_id', t)));
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (t, fa, 'ZZ15S LOTE') RETURNING id INTO lo;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, lo, 'ZZ15S1', 'F', 'Nelore', hoje - 900, hoje - 90, 'Compra', 300, 300, 'ATIVO') RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, lote_id, brinco, sexo, raca, data_nascimento, data_entrada, origem, peso_inicial, peso_atual, status)
    VALUES (t, fa, lo, 'ZZ15S2', 'F', 'Nelore', hoje - 900, hoje - 90, 'Compra', 300, 300, 'ATIVO') RETURNING id INTO a2;

  PERFORM register_health_event(json_build_array(
    json_build_object('tipo', 'vacina', 'titulo', 'ZZ15S sem dep', 'produto_id', vac, 'produto', 'ZZ15S VACINA', 'dose', '1 dose', 'animal_id', a1, 'data_manejo', hoje - 1, 'status', 'PENDENTE'),
    json_build_object('tipo', 'vacina', 'titulo', 'ZZ15S com dep', 'produto_id', vac, 'produto', 'ZZ15S VACINA', 'dose', '1 dose', 'animal_id', a1, 'data_manejo', hoje - 1, 'status', 'PENDENTE', 'deposito_id', vazio),
    json_build_object('tipo', 'vacina', 'titulo', 'ZZ15S reforço', 'produto_id', vac, 'produto', 'ZZ15S VACINA', 'dose', '1 dose', 'lote_id', lo, 'data_manejo', hoje - 1, 'status', 'PENDENTE', 'carencia_abate_dias', 21),
    json_build_object('tipo', 'vacina', 'titulo', 'ZZ15S seleção', 'produto_id', vac, 'produto', 'ZZ15S VACINA', 'dose', '1 dose', 'animal_ids', json_build_array(a1, a2), 'data_manejo', hoje - 1, 'status', 'PENDENTE')), t, fa);
  SELECT id INTO m1 FROM sanidade WHERE tenant_id = t AND titulo = 'ZZ15S sem dep';
  SELECT id INTO m2 FROM sanidade WHERE tenant_id = t AND titulo = 'ZZ15S com dep';
  SELECT id INTO m3 FROM sanidade WHERE tenant_id = t AND titulo = 'ZZ15S reforço';
  SELECT id INTO m4 FROM sanidade WHERE tenant_id = t AND titulo = 'ZZ15S seleção';

  -- ── depósito ──
  BEGIN PERFORM rpc_confirm_health_event(p_id => m1, p_tenant_id => t, p_fazenda_id => fa); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('sem depósito escolhido confirma (chamada de antes, sem o reforço)', msg, 'ok');
  INSERT INTO zz(n, obt, esp) SELECT 'e baixa do depósito que tem saldo', coalesce(max(d.nome), 'nenhum'), 'ZZ15S CHEIO'
    FROM movimentacoes_estoque m JOIN depositos d ON d.id = m.deposito_id WHERE m.tenant_id = t AND m.tipo = 'SAIDA' AND m.origem_destino LIKE '%[REF:' || m1 || ']%';
  BEGIN PERFORM rpc_confirm_health_event(p_id => m2, p_tenant_id => t, p_fazenda_id => fa); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := 'recusou'; END;
  INSERT INTO zz(n, obt, esp) VALUES ('depósito escolhido continua valendo, mesmo sem saldo', msg, 'recusou');
  INSERT INTO zz(n, obt, esp) SELECT 'sem dias de reforço não nasce reforço', count(*)::text, '0' FROM sanidade WHERE tenant_id = t AND manejo_origem_id = m1;

  -- ── reforço ──
  BEGIN PERFORM rpc_confirm_health_event(p_id => m3, p_tenant_id => t, p_fazenda_id => fa, p_reforco_dias => 0); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 18); END;
  INSERT INTO zz(n, obt, esp) VALUES ('prazo zero é recusado', msg, 'O prazo do reforço');
  BEGIN PERFORM rpc_confirm_health_event(p_id => m3, p_tenant_id => t, p_fazenda_id => fa, p_reforco_dias => 30); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('confirma com reforço em 30 dias', msg, 'ok');
  INSERT INTO zz(n, obt, esp) SELECT 'reforço pendente, ligado, mesmo lote, produto e dose', count(*) || '/' || max(status) || '/' || max(titulo) || '/' || (max(data_manejo) - hoje) || '/' || bool_and(lote_id = lo AND produto_id = vac AND dose = '1 dose' AND carencia_abate_dias = 21)::text,
    '1/PENDENTE/Reforço: ZZ15S reforço/29/true' FROM sanidade WHERE tenant_id = t AND manejo_origem_id = m3;
  INSERT INTO zz(n, obt, esp) SELECT 'o reforço não baixa estoque nem gera custo agora', count(*)::text, '0'
    FROM sanidade s JOIN sanidade_animais sa ON sa.sanidade_id = s.id WHERE s.manejo_origem_id = m3;
  BEGIN PERFORM rpc_confirm_health_event(p_id => m3, p_tenant_id => t, p_fazenda_id => fa, p_reforco_dias => 30); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 38); END;
  INSERT INTO zz(n, obt, esp) VALUES ('reenvio é recusado', msg, 'Registro sanitário não encontrado ou n');
  INSERT INTO zz(n, obt, esp) SELECT 'e não cria reforço em dobro', count(*)::text, '1' FROM sanidade WHERE tenant_id = t AND manejo_origem_id = m3 AND deleted_at IS NULL;

  -- a data da dose muda: o reforço acompanha (gatilho que lê a observação)
  UPDATE sanidade SET data_manejo = hoje - 2 WHERE id = m3;
  INSERT INTO zz(n, obt, esp) SELECT 'mudar a data da dose move o reforço', (max(data_manejo) - hoje)::text, '28' FROM sanidade WHERE manejo_origem_id = m3;
  -- excluir a dose cancela o reforço
  PERFORM rpc_delete_health_event(m3, t);
  INSERT INTO zz(n, obt, esp) SELECT 'excluir a dose cancela o reforço pendente', count(*)::text, '0' FROM sanidade WHERE manejo_origem_id = m3 AND deleted_at IS NULL AND status = 'PENDENTE';

  -- seleção de animais: o reforço leva os mesmos animais e pode ser confirmado
  BEGIN PERFORM rpc_confirm_health_event(p_id => m4, p_tenant_id => t, p_fazenda_id => fa, p_reforco_dias => 1); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  SELECT id INTO r FROM sanidade WHERE tenant_id = t AND manejo_origem_id = m4;
  INSERT INTO zz(n, obt, esp) VALUES ('seleção: o reforço guarda os dois animais',
    msg || '/' || coalesce((SELECT alvo_tipo || '/' || alvo_qtd || '/' || cardinality(alvo_animais) FROM sanidade WHERE id = r), 'sem reforço'), 'ok/SELECAO/2/2');
  BEGIN PERFORM rpc_confirm_health_event(p_id => r, p_tenant_id => t, p_fazenda_id => fa); msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) SELECT 'e o reforço confirma nos dois', msg || '/' || count(*), 'ok/2' FROM sanidade_animais WHERE sanidade_id = r;

  INSERT INTO zz(n, obt, esp) SELECT 'uma função só, sem acesso sem login', count(*) || '/' || bool_or(has_function_privilege('anon', p.oid, 'execute'))::text || '/' || bool_and(has_function_privilege('authenticated', p.oid, 'execute'))::text, '1/false/true'
    FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace WHERE ns.nspname = 'public' AND p.proname = 'rpc_confirm_health_event';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM esp), string_agg(CASE WHEN obt IS DISTINCT FROM esp THEN 'FALHA ' ELSE 'ok    ' END || zz.n || ' => ' || coalesce(obt, 'NULL') || CASE WHEN obt IS DISTINCT FROM esp THEN ' (esperado ' || coalesce(esp, 'NULL') || ')' ELSE '' END, E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'LOTE 15 G19: % conferências, % falha(s)\n%', (SELECT count(*) FROM zz), falhas, rel;
END $caso$;
