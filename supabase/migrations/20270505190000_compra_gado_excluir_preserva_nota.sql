-- Lote 15 (G9). Excluir a compra de gado apagava qualquer nota de entrada ligada a ela, até a que já existia e só foi
-- escolhida em "NF já lançada". lotes_compra.nota_entrada_propria diz quem criou a nota (verdadeiro = esta compra; as
-- compras antigas foram marcadas em 20270419200000). fn_compra_desfazer_efeitos já apaga só a nota própria, como no
-- cancelamento: sai o segundo DELETE, sem essa conferência. A nota vinculada fica livre para outra compra.

CREATE OR REPLACE FUNCTION public.rpc_excluir_compra_animais(p_tenant_id uuid, p_lote_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_ef      jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_compras', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    PERFORM 1
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;

    -- Apaga também a nota, só se foi esta compra que a criou (nota_entrada_propria) e nada mais depende dela.
    v_ef := public.fn_compra_desfazer_efeitos(p_tenant_id, p_lote_id);

    DELETE FROM public.lotes_compra WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN v_ef;
END;
$function$;
