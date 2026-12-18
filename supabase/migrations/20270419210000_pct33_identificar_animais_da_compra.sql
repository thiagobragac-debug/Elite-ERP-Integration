-- CPA-10: identificação em massa dos animais de uma compra (lote fechado nasce com brinco provisório COMPRA-xxxx-NNN).
-- A RPC troca o brinco provisório pelo definitivo (e RFID/sexo/peso, opcionais), grava a pesagem de identificação
-- e devolve quantos já foram identificados. Função nova: sem definição viva a conferir.
CREATE OR REPLACE FUNCTION public.rpc_identificar_animais_compra(p_tenant_id uuid, p_lote_compra_id uuid, p_itens jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_item   record;
    v_an     record;
    v_brinco text;
    v_rfid   text;
    v_sexo   text;
    v_n      int := 0;
    v_pes    int := 0;
    v_total  int;
    v_prov   int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_modulo('bovinocultura_animais', 'write')
                                       OR public.fn_pode_modulo('bovinocultura_compras', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para identificar animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Informe os animais a identificar.' USING ERRCODE = 'P0001';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.lotes_compra c WHERE c.id = p_lote_compra_id AND c.tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Compra não encontrada.' USING ERRCODE = 'P0001';
    END IF;
    IF (SELECT count(*) FROM jsonb_to_recordset(p_itens) AS x(brinco text) WHERE nullif(btrim(x.brinco), '') IS NOT NULL)
       <> (SELECT count(DISTINCT upper(btrim(x.brinco))) FROM jsonb_to_recordset(p_itens) AS x(brinco text) WHERE nullif(btrim(x.brinco), '') IS NOT NULL) THEN
        RAISE EXCEPTION 'Há brincos repetidos na lista.' USING ERRCODE = 'P0001';
    END IF;

    FOR v_item IN SELECT * FROM jsonb_to_recordset(p_itens)
                  AS x(animal_id uuid, brinco text, brinco_eletronico text, sexo text, peso numeric) LOOP
        v_brinco := nullif(btrim(v_item.brinco), '');
        IF v_brinco IS NULL THEN
            CONTINUE;
        END IF;
        IF upper(v_brinco) LIKE 'COMPRA-%' THEN
            RAISE EXCEPTION 'O brinco % ainda é provisório: informe o brinco definitivo.', v_brinco USING ERRCODE = 'P0001';
        END IF;
        SELECT a.id, a.fazenda_id, a.brinco, a.brinco_provisorio INTO v_an
          FROM public.animais a
         WHERE a.id = v_item.animal_id AND a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_compra_id
           AND a.deleted_at IS NULL
         FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'O animal % não pertence a esta compra.', coalesce(v_item.animal_id::text, '?') USING ERRCODE = 'P0001';
        END IF;
        IF NOT (upper(v_an.brinco) LIKE 'COMPRA-%' OR coalesce(v_an.brinco_provisorio, false)) THEN
            RAISE EXCEPTION 'O animal % já está identificado.', v_an.brinco USING ERRCODE = 'P0001';
        END IF;
        v_rfid := nullif(regexp_replace(coalesce(v_item.brinco_eletronico, ''), '\D', '', 'g'), '');
        v_sexo := upper(nullif(btrim(v_item.sexo), ''));
        IF v_sexo IS NOT NULL AND v_sexo NOT IN ('M', 'F') THEN
            RAISE EXCEPTION 'Sexo inválido para o brinco % (use M ou F).', v_brinco USING ERRCODE = 'P0001';
        END IF;
        BEGIN
            UPDATE public.animais a
               SET brinco = v_brinco,
                   brinco_provisorio = false,
                   brinco_eletronico = coalesce(v_rfid, a.brinco_eletronico),
                   sexo = coalesce(v_sexo, a.sexo),
                   peso_atual = CASE WHEN coalesce(v_item.peso, 0) > 0 THEN v_item.peso ELSE a.peso_atual END
             WHERE a.id = v_an.id;
        EXCEPTION WHEN unique_violation THEN
            RAISE EXCEPTION 'O brinco % (ou o chip informado) já existe no rebanho.', v_brinco USING ERRCODE = 'P0001';
        END;
        v_n := v_n + 1;
        IF coalesce(v_item.peso, 0) > 0 THEN
            -- só uma pesagem por animal e dia: se a de entrada é de hoje, a do tronco a substitui
            UPDATE public.pesagens p SET peso = v_item.peso
             WHERE p.tenant_id = p_tenant_id AND p.animal_id = v_an.id AND p.data_pesagem = v_hoje AND p.deleted_at IS NULL;
            IF NOT FOUND THEN
                INSERT INTO public.pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
                VALUES (p_tenant_id, v_an.fazenda_id, v_an.id, v_item.peso, v_hoje, 'Pesagem de identificação — compra');
            END IF;
            v_pes := v_pes + 1;
        END IF;
    END LOOP;

    SELECT count(*), count(*) FILTER (WHERE upper(a.brinco) LIKE 'COMPRA-%' OR coalesce(a.brinco_provisorio, false))
      INTO v_total, v_prov
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_compra_id = p_lote_compra_id AND a.deleted_at IS NULL;

    RETURN jsonb_build_object('identificados', v_n, 'pesagens', v_pes, 'total', v_total, 'provisorios', v_prov);
END;
$function$;

REVOKE ALL ON FUNCTION public.rpc_identificar_animais_compra(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_identificar_animais_compra(uuid, uuid, jsonb) TO authenticated;
