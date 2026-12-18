-- CPA-08: nota de entrada da compra com tipo de documento, série, chave (DV validado), desconto no líquido e item;
-- cancelar a compra remove a nota que ela criou; "NF já lançada" vincula a nota escolhida (mesmo fornecedor).
-- Guardas md5 das funções vivas; trocas por regexp (\s+ aceita LF e CRLF) com contagem exata.
ALTER TABLE public.notas_entrada ADD COLUMN IF NOT EXISTS tipo_documento text;
ALTER TABLE public.notas_entrada DROP CONSTRAINT IF EXISTS notas_entrada_tipo_documento_chk;
ALTER TABLE public.notas_entrada ADD CONSTRAINT notas_entrada_tipo_documento_chk
  CHECK (tipo_documento IS NULL OR tipo_documento IN ('NFE', 'NOTA_PRODUTOR', 'SEM_NOTA'));
ALTER TABLE public.lotes_compra ADD COLUMN IF NOT EXISTS nota_entrada_propria boolean NOT NULL DEFAULT false;
-- as compras antigas com nota foram as que criaram a nota
UPDATE public.lotes_compra SET nota_entrada_propria = true WHERE nota_entrada_id IS NOT NULL AND nota_entrada_propria = false;

-- chave de acesso da NF-e: 44 dígitos, DV módulo 11 (pesos 2..9 da direita para a esquerda)
CREATE OR REPLACE FUNCTION public.fn_chave_nfe_valida(p_chave text) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'public', 'pg_temp'
AS $f$
DECLARE v_soma int := 0; v_peso int := 2; v_dv int; i int;
BEGIN
  IF p_chave IS NULL OR p_chave !~ '^[0-9]{44}$' THEN RETURN false; END IF;
  FOR i IN REVERSE 43..1 LOOP
    v_soma := v_soma + substr(p_chave, i, 1)::int * v_peso;
    v_peso := CASE WHEN v_peso = 9 THEN 2 ELSE v_peso + 1 END;
  END LOOP;
  v_dv := 11 - (v_soma % 11);
  IF v_dv >= 10 THEN v_dv := 0; END IF;
  RETURN v_dv = substr(p_chave, 44, 1)::int;
END
$f$;
GRANT EXECUTE ON FUNCTION public.fn_chave_nfe_valida(text) TO authenticated;

DO $m$
DECLARE
  v_def text;
  p0 text := '\mDECLARE\M';
  p1 text := 'IF EXISTS \(SELECT 1 FROM public\.notas_entrada n\s.*?RETURNING id INTO v_nota_id;';
  p2 text := 'RETURN jsonb_build_object\(\s+''lote_id'', v_lote_id,';
BEGIN
  v_def := replace(pg_get_functiondef('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)'::regprocedure), E'\r', '');
  IF md5(v_def) <> '6c35ce1d227d403b8fe0d8691938d991' THEN
    RAISE EXCEPTION 'rpc_registrar_compra_animais mudou desde o ensaio do CPA-08: refazer a partir da definição viva';
  END IF;
  IF (SELECT count(*) FROM regexp_matches(v_def, p0, 'g')) <> 1 OR (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')) <> 1
     OR (SELECT count(*) FROM regexp_matches(v_def, p2, 'g')) <> 1 THEN
    RAISE EXCEPTION 'trechos a trocar não são únicos em rpc_registrar_compra_animais (p0=%, p1=%, p2=%)',
      (SELECT count(*) FROM regexp_matches(v_def, p0, 'g')), (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')), (SELECT count(*) FROM regexp_matches(v_def, p2, 'g'));
  END IF;
  v_def := regexp_replace(v_def, p0, 'DECLARE v_nota_propria boolean := false; v_nchave text; v_ndesc numeric; v_nbruto numeric; v_ntipo text;');
  v_def := regexp_replace(v_def, p1, $r$IF nullif(p_nota->>'nota_existente_id', '') IS NOT NULL THEN
            -- "NF já lançada": vincula a nota escolhida, que precisa ser deste fornecedor
            SELECT n.id INTO v_nota_id FROM public.notas_entrada n
             WHERE n.id = (p_nota->>'nota_existente_id')::uuid AND n.tenant_id = p_tenant_id
               AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_lote->>'fornecedor_id', '')::uuid;
            IF v_nota_id IS NULL THEN
                RAISE EXCEPTION 'A nota de entrada escolhida não existe ou não é deste fornecedor.' USING ERRCODE = 'P0001';
            END IF;
        ELSE
            IF EXISTS (SELECT 1 FROM public.notas_entrada n
                        WHERE n.tenant_id = p_tenant_id
                          AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                          AND n.numero_nota = p_nota->>'numero_nota') THEN
                RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                    USING ERRCODE = 'P0001';
            END IF;
            v_ntipo := upper(nullif(btrim(p_nota->>'tipo_documento'), ''));
            IF v_ntipo IS NOT NULL AND v_ntipo NOT IN ('NFE', 'NOTA_PRODUTOR', 'SEM_NOTA') THEN
                RAISE EXCEPTION 'Tipo de documento inválido.' USING ERRCODE = 'P0001';
            END IF;
            v_nchave := nullif(regexp_replace(coalesce(p_nota->>'chave_acesso', ''), '[^0-9]', '', 'g'), '');
            IF v_nchave IS NOT NULL AND NOT public.fn_chave_nfe_valida(v_nchave) THEN
                RAISE EXCEPTION 'A chave de acesso da NF-e é inválida (44 dígitos com dígito verificador correto).' USING ERRCODE = 'P0001';
            END IF;
            v_nbruto := coalesce(nullif(p_nota->>'valor_total', '')::numeric, nullif(p_lote->>'valor_total', '')::numeric, 0);
            v_ndesc := least(greatest(coalesce(nullif(p_lote->>'valor_desconto', '')::numeric, 0), 0), v_nbruto);
            INSERT INTO public.notas_entrada
                (tenant_id, fazenda_id, fornecedor_id, numero_nota, serie, data_emissao, data_entrada,
                 valor_liquido, valor_total, desconto, observacoes, tipo_documento, chave_xml, modelo_fiscal)
            SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, nullif(btrim(r.serie), ''), r.data_emissao,
                   coalesce(r.data_entrada, r.data_emissao), v_nbruto - v_ndesc, v_nbruto, v_ndesc, r.observacoes,
                   v_ntipo, v_nchave, CASE WHEN v_ntipo = 'NFE' THEN '55' END
              FROM jsonb_to_record(p_nota) AS r(
                    fazenda_id uuid, fornecedor_id uuid, numero_nota text, serie text, data_emissao date,
                    data_entrada date, observacoes text)
            RETURNING id INTO v_nota_id;
            v_nota_propria := true;
            INSERT INTO public.notas_entrada_itens
                (tenant_id, nota_id, descricao, quantidade, unidade, embalagem_fator, quantidade_estoque,
                 preco_unitario, desconto, valor_total, custo_unitario_estoque, is_storable)
            VALUES (p_tenant_id, v_nota_id,
                    'Bovinos - ' || v_qtd || ' cab.' || coalesce(' ' || nullif(btrim(p_lote->>'categoria_predominante'), ''), ''),
                    v_qtd, 'CAB', 1, v_qtd, round(v_nbruto / v_qtd, 4), v_ndesc, v_nbruto - v_ndesc,
                    round((v_nbruto - v_ndesc) / v_qtd, 4), false);
        END IF;$r$);
  v_def := regexp_replace(v_def, p2, $r$UPDATE public.lotes_compra SET nota_entrada_propria = v_nota_propria
     WHERE id = v_lote_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,$r$);
  EXECUTE v_def;
END
$m$;
REVOKE ALL ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) TO authenticated;

-- cancelar a compra remove a nota de entrada que ela criou (e os itens, em cascata)
DO $m$
DECLARE
  v_def text;
  p1 text := 'RETURN jsonb_build_object\(\s+''contas_removidas'', v_contas,';
BEGIN
  v_def := replace(pg_get_functiondef('public.fn_compra_desfazer_efeitos(uuid,uuid)'::regprocedure), E'\r', '');
  IF md5(v_def) <> '061c5ebd2dafd254042ee645c6254015' THEN
    RAISE EXCEPTION 'fn_compra_desfazer_efeitos mudou desde o ensaio do CPA-08: refazer a partir da definição viva';
  END IF;
  IF (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')) <> 1 THEN
    RAISE EXCEPTION 'trecho a trocar não é único em fn_compra_desfazer_efeitos';
  END IF;
  v_def := regexp_replace(v_def, p1, $r$DELETE FROM public.notas_entrada n
     USING public.lotes_compra c
     WHERE c.id = p_lote_id AND c.tenant_id = p_tenant_id AND c.nota_entrada_propria
       AND n.id = c.nota_entrada_id AND n.tenant_id = p_tenant_id
       AND NOT EXISTS (SELECT 1 FROM public.lotes_compra o WHERE o.nota_entrada_id = n.id AND o.id <> c.id)
       AND NOT EXISTS (SELECT 1 FROM public.contas_pagar cp WHERE cp.nota_entrada_id = n.id);

    RETURN jsonb_build_object(
        'contas_removidas', v_contas,$r$);
  EXECUTE v_def;
END
$m$;
