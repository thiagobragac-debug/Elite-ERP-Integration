-- EST-13: as tolerâncias de recebimento da conferência de nota (quantidade e preço, em %) passam a poder ser
-- ajustadas pela tela de parâmetros do estoque (antes só por SQL). Chaves: compras_tolerancia_qtd_pct (padrão 5)
-- e compras_tolerancia_preco_pct (padrão 0), de 0 a 100.
CREATE OR REPLACE FUNCTION public.atualizar_parametros_estoque(p_settings jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_novo jsonb := '{}'::jsonb;
    v_chave text;
    v_val jsonb;
    v_min numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar os parâmetros do estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_settings IS NULL OR jsonb_typeof(p_settings) <> 'object' THEN
        RAISE EXCEPTION 'Parâmetros inválidos.';
    END IF;
    FOR v_chave, v_val IN SELECT * FROM jsonb_each(p_settings) LOOP
        IF v_chave IN ('allow_negative_stock', 'permitir_consumo_vencido', 'transferencia_com_recebimento') THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('dias_alerta_vencimento', 'estoque_dias_retroativos') THEN
            v_min := 1;
            IF v_chave = 'estoque_dias_retroativos' THEN v_min := 0; END IF;
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < v_min
               OR (v_val #>> '{}')::numeric > 365
               OR (v_val #>> '{}')::numeric <> trunc((v_val #>> '{}')::numeric) THEN
                RAISE EXCEPTION 'O parâmetro "%" deve ser um número inteiro de % a 365.', v_chave, v_min;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('inventario_aprovacao_acima_de', 'perda_aprovacao_acima_de') THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 THEN
                RAISE EXCEPTION 'O limite de aprovação "%" deve ser um valor em reais, zero ou maior.', v_chave;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('compras_tolerancia_qtd_pct', 'compras_tolerancia_preco_pct') THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 OR (v_val #>> '{}')::numeric > 100 THEN
                RAISE EXCEPTION 'A tolerância "%" deve ser uma porcentagem de 0 a 100.', v_chave;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSE
            RAISE EXCEPTION 'Parâmetro desconhecido: %', v_chave;
        END IF;
    END LOOP;
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || v_novo WHERE id = v_tenant;
    RETURN v_novo;
END;
$function$;
