-- CPA-04: rpc_registrar_compra_animais confere no servidor que as parcelas (mais a retenção de Funrural/SENAR) fecham com o
--         valor devido (líquido do vendedor + frete FOB + comissão) e que o custo por animal soma o mesmo valor (±R$ 0,05).
-- CPA-05: auditoria (tr_audit_elite) em lotes_compra e gatilho que, em UPDATE direto pela API (papel authenticated/anon),
--         só deixa o status ir de PENDENTE para EM_TRANSITO e trava os campos financeiros quando já há animal ou conta ligados.
--         As RPCs são SECURITY DEFINER (current_user = dono) e seguem livres. Trocas por regexp (\s+ aceita LF e CRLF).
DO $m$
DECLARE
  v_def text;
  p0 text := '\mDECLARE\M';
  p1 text := 'IF jsonb_array_length\(p_contas\) > 0 THEN\s+IF EXISTS \(SELECT 1 FROM jsonb_to_recordset\(p_contas\)';
BEGIN
  v_def := pg_get_functiondef('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)'::regprocedure);
  IF md5(v_def) <> '1ebc02fb5856a2ccc7b16b47645bbfe5' THEN
    RAISE EXCEPTION 'rpc_registrar_compra_animais mudou desde o ensaio do CPA-04: refazer a partir da definição viva';
  END IF;
  IF (SELECT count(*) FROM regexp_matches(v_def, p0, 'g')) <> 1 OR (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')) <> 1 THEN
    RAISE EXCEPTION 'trechos a trocar não são únicos em rpc_registrar_compra_animais (p0=%, p1=%)',
      (SELECT count(*) FROM regexp_matches(v_def, p0, 'g')), (SELECT count(*) FROM regexp_matches(v_def, p1, 'g'));
  END IF;
  v_def := regexp_replace(v_def, p0, 'DECLARE v_devido numeric; v_soma numeric; v_soma_an numeric; v_n_vc int;');
  v_def := regexp_replace(v_def, p1,
    '-- CPA-04: o servidor confere o que o navegador calculou (parcelas e custo por animal).
    IF jsonb_array_length(p_contas) > 0 AND lower(coalesce(p_lote->>''forma_pagamento'', '''')) <> ''troca'' THEN
        v_devido := greatest(coalesce(nullif(p_lote->>''valor_total'', '''')::numeric, 0)
                             - coalesce(nullif(p_lote->>''valor_desconto'', '''')::numeric, 0), 0)
                    + CASE WHEN upper(coalesce(p_lote->>''frete_por_conta'', '''')) = ''FOB''
                           THEN coalesce(nullif(p_lote->>''valor_frete'', '''')::numeric, 0) ELSE 0 END
                    + coalesce(nullif(p_lote->>''comissao_corretor'', '''')::numeric, 0);
        SELECT coalesce(sum(c.valor_total), 0) + coalesce(v_ret_total, 0) INTO v_soma
          FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric);
        IF abs(v_soma - v_devido) > 0.05 THEN
            RAISE EXCEPTION ''As parcelas (R$ %) não fecham com o valor da compra (R$ %).'', round(v_soma, 2), round(v_devido, 2)
                USING ERRCODE = ''P0001'';
        END IF;
        SELECT coalesce(sum(a.valor_compra), 0), count(*) FILTER (WHERE a.valor_compra IS NOT NULL) INTO v_soma_an, v_n_vc
          FROM jsonb_to_recordset(p_animais) AS a(valor_compra numeric);
        IF v_n_vc = v_qtd AND abs(v_soma_an - v_devido) > 0.05 * v_qtd THEN
            RAISE EXCEPTION ''O custo por animal (soma R$ %) não fecha com o custo da compra (R$ %).'', round(v_soma_an, 2), round(v_devido, 2)
                USING ERRCODE = ''P0001'';
        END IF;
    END IF;
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas)');
  EXECUTE v_def;
END
$m$;

REVOKE ALL ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) TO authenticated;

-- CPA-05
DROP TRIGGER IF EXISTS tr_audit_elite ON public.lotes_compra;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.lotes_compra
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE FUNCTION public.fn_lotes_compra_protege() RETURNS trigger
LANGUAGE plpgsql AS $t$
DECLARE v_vinculos boolean;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;
  IF NEW.status IS DISTINCT FROM OLD.status AND NOT (OLD.status = 'PENDENTE' AND NEW.status = 'EM_TRANSITO') THEN
    RAISE EXCEPTION 'O status da compra só muda pelas ações da tela (registrar embarque, chegada ou cancelamento).' USING ERRCODE = '42501';
  END IF;
  IF NEW.valor_total IS DISTINCT FROM OLD.valor_total OR NEW.valor_desconto IS DISTINCT FROM OLD.valor_desconto
     OR NEW.quantidade_cabecas IS DISTINCT FROM OLD.quantidade_cabecas OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
     OR NEW.nota_fiscal IS DISTINCT FROM OLD.nota_fiscal OR NEW.valor_frete IS DISTINCT FROM OLD.valor_frete
     OR NEW.frete_por_conta IS DISTINCT FROM OLD.frete_por_conta OR NEW.comissao_corretor IS DISTINCT FROM OLD.comissao_corretor THEN
    SELECT EXISTS (SELECT 1 FROM public.animais a WHERE a.lote_compra_id = OLD.id AND a.deleted_at IS NULL)
        OR EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.compra_id = OLD.id) INTO v_vinculos;
    IF v_vinculos THEN
      RAISE EXCEPTION 'Esta compra já tem animais ou contas a pagar: valor, quantidade, fornecedor, NF, frete e comissão não podem mudar.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END
$t$;

DROP TRIGGER IF EXISTS trg_lotes_compra_protege ON public.lotes_compra;
CREATE TRIGGER trg_lotes_compra_protege BEFORE UPDATE ON public.lotes_compra
  FOR EACH ROW EXECUTE FUNCTION public.fn_lotes_compra_protege();
