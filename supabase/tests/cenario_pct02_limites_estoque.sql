-- Cenário PCT-02 · EST-26 limites de Estoque por plano. Não deixa nada no banco.
-- Ensaio ANTES de aplicar:
--   (echo "BEGIN;"; cat supabase/migrations/20261225100000_pct02_limites_estoque_do_plano.sql; \
--    cat supabase/tests/cenario_pct02_limites_estoque.sql; echo "ROLLBACK;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicada, rodar só este arquivo. O DO termina em RAISE EXCEPTION com o relatório (rollback).
DO $cenario$
DECLARE
  v_t uuid := '0fd1d1de-76e4-4121-9879-6adb44a51fb5';  -- tenant "123"
  v_f uuid; v_res text := ''; v_txt text; v_n int; v_d int; v_p int; v_ok boolean; v_j jsonb;
BEGIN
  SELECT id INTO v_f FROM fazendas WHERE tenant_id = v_t LIMIT 1;
  -- tabela aprovada
  SELECT string_agg(name || '=' || depositos_limit || '/' || produtos_limit, ' ' ORDER BY name) INTO v_txt
    FROM saas_plans WHERE name IN ('Plano Cria','Plano Recria','Plano Engorda','Plano Arroba');
  v_res := v_res || E'\nTabela de limites (Arroba 100/30000, Cria 3/300, Engorda 30/5000, Recria 10/1500): '
        || CASE WHEN v_txt = 'Plano Arroba=100/30000 Plano Cria=3/300 Plano Engorda=30/5000 Plano Recria=10/1500' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;
  SELECT depositos_limit || '/' || produtos_limit INTO v_txt FROM saas_plans WHERE name ILIKE '%trial%' AND name NOT ILIKE '%porteira%' LIMIT 1;
  v_res := v_res || E'\nTrial de 14 dias segue o Cria (3/300): ' || CASE WHEN v_txt = '3/300' THEN 'OK' ELSE 'FALHA ' || coalesce(v_txt, 'NULL') END;

  -- limite ajustado para caber no teste: usados + 2
  UPDATE tenants SET plano = 'Plano Cria' WHERE id = v_t;
  SELECT count(*) INTO v_d FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL;
  SELECT count(*) INTO v_p FROM produtos WHERE tenant_id = v_t AND deleted_at IS NULL AND coalesce(is_active, true) AND coalesce(tipo, 'produto') <> 'servico';
  UPDATE saas_plans SET depositos_limit = v_d + 2, produtos_limit = v_p + 2 WHERE name = 'Plano Cria';

  -- depósitos: 2 entram, o 3º é barrado
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ02 dep 1', 'ativo');
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ02 dep 2', 'ativo');
  v_ok := false;
  BEGIN
    INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ02 dep 3', 'ativo');
  EXCEPTION WHEN OTHERS THEN
    v_ok := SQLERRM LIKE 'Seu plano Plano Cria permite até % depósito(s)%';
    v_txt := SQLERRM;
  END;
  v_res := v_res || E'\nO depósito acima do limite é barrado com mensagem clara: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- depósito apagado libera vaga
  UPDATE depositos SET deleted_at = now() WHERE tenant_id = v_t AND nome = 'ZZ02 dep 1';
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ02 dep 4', 'ativo');
  v_res := v_res || E'\nDepósito excluído libera vaga: OK';

  -- produtos: 2 entram, serviço não conta, o 3º produto é barrado
  INSERT INTO produtos (tenant_id, nome, tipo) VALUES (v_t, 'ZZ02 prod 1', 'produto');
  INSERT INTO produtos (tenant_id, nome, tipo) VALUES (v_t, 'ZZ02 prod 2', 'produto');
  INSERT INTO produtos (tenant_id, nome, tipo) VALUES (v_t, 'ZZ02 serv 1', 'servico');
  v_res := v_res || E'\nServiço não ocupa o limite de produtos: OK';
  v_ok := false;
  BEGIN
    INSERT INTO produtos (tenant_id, nome, tipo) VALUES (v_t, 'ZZ02 prod 3', 'produto');
  EXCEPTION WHEN OTHERS THEN
    v_ok := SQLERRM LIKE 'Seu plano Plano Cria permite até % produto(s) ativo(s)%';
  END;
  v_res := v_res || E'\nO produto acima do limite é barrado com mensagem clara: ' || CASE WHEN v_ok THEN 'OK' ELSE 'FALHA' END;

  -- inativar produto libera vaga e o que existe continua funcionando (UPDATE não é barrado)
  UPDATE produtos SET is_active = false WHERE tenant_id = v_t AND nome = 'ZZ02 prod 1';
  UPDATE produtos SET nome = 'ZZ02 prod 2 editado' WHERE tenant_id = v_t AND nome = 'ZZ02 prod 2';
  INSERT INTO produtos (tenant_id, nome, tipo) VALUES (v_t, 'ZZ02 prod 5', 'produto');
  v_res := v_res || E'\nInativar libera vaga e editar o que existe segue permitido: OK';

  -- limite 0 = ilimitado; plano Porteira Aberta nunca barra
  UPDATE saas_plans SET depositos_limit = 0, produtos_limit = 0 WHERE name = 'Plano Cria';
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ02 dep 6', 'ativo');
  INSERT INTO produtos (tenant_id, nome, tipo) VALUES (v_t, 'ZZ02 prod 6', 'produto');
  v_res := v_res || E'\nLimite 0 é ilimitado: OK';
  UPDATE saas_plans SET depositos_limit = 1, produtos_limit = 1 WHERE name = 'Plano Cria';
  UPDATE tenants SET plano = 'Plano Porteira Aberta (Admin Only)' WHERE id = v_t;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ02 dep 7', 'ativo');
  v_res := v_res || E'\nPlano interno Porteira Aberta não tem limite: OK';

  -- uso x limite com aviso a 90% (no ensaio o papel do banco enxerga o tenant)
  UPDATE tenants SET plano = 'Plano Cria' WHERE id = v_t;
  SELECT count(*) INTO v_d FROM depositos WHERE tenant_id = v_t AND deleted_at IS NULL;
  SELECT count(*) INTO v_p FROM produtos WHERE tenant_id = v_t AND deleted_at IS NULL AND coalesce(is_active, true) AND coalesce(tipo, 'produto') <> 'servico';
  UPDATE saas_plans SET depositos_limit = v_d + 1, produtos_limit = greatest(v_p * 2, 1) WHERE name = 'Plano Cria';
  v_j := fn_saas_uso_estoque(v_t);
  v_res := v_res || E'\nfn_saas_uso_estoque devolve usados e limite de depósitos (' || v_d || ' de ' || (v_d + 1) || '): '
        || CASE WHEN (v_j -> 'depositos' ->> 'usados')::int = v_d AND (v_j -> 'depositos' ->> 'limite')::int = v_d + 1 THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  v_res := v_res || E'\nAviso de depósitos liga a 90% ou mais: '
        || CASE WHEN (v_j -> 'depositos' ->> 'aviso')::boolean = (v_d * 10 >= (v_d + 1) * 9) THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  v_res := v_res || E'\nAviso de produtos fica desligado a 50%: '
        || CASE WHEN (v_j -> 'produtos' ->> 'aviso')::boolean = false THEN 'OK' ELSE 'FALHA ' || v_j::text END;
  UPDATE saas_plans SET depositos_limit = 10 * greatest(v_d, 1) WHERE name = 'Plano Cria';
  v_j := fn_saas_uso_estoque(v_t);
  v_res := v_res || E'\nSem uso próximo do limite o aviso fica desligado: '
        || CASE WHEN (v_j -> 'depositos' ->> 'aviso')::boolean = false THEN 'OK' ELSE 'FALHA ' || v_j::text END;

  RAISE EXCEPTION E'RELATÓRIO PCT-02 limites de estoque:%\nFALHAS: %', v_res,
    (length(v_res) - length(replace(v_res, 'FALHA', ''))) / 5;
END
$cenario$;
