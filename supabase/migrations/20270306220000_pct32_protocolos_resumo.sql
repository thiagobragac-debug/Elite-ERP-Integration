-- PCT-32 (REP-19): resumo dos protocolos no servidor. A tela de protocolos baixava TODAS as matrizes de TODOS os
-- protocolos (protocolo_animais) só para contar "animais em protocolo" e calcular a taxa de concepção. Esta função devolve
-- a contagem por protocolo e a taxa (mesma regra de ProtocolManagement: inseminada = matriz de protocolo não cancelado com
-- etapa de IA realizada e que não saiu antes dela; prenha = resultado_final 'Prenha'). Função nova, só leitura.
CREATE OR REPLACE FUNCTION public.protocolos_resumo(p_fazenda_id uuid DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_por jsonb;
    v_insem int;
    v_prenhas int;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
    END IF;
    IF p_fazenda_id IS NOT NULL AND NOT auth_helpers.pode_fazenda(p_fazenda_id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;

    WITH p AS (
        SELECT pr.id, pr.status
          FROM protocolos_reprodutivos pr
         WHERE pr.tenant_id = v_tenant AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id)
           AND auth_helpers.pode_fazenda(pr.fazenda_id)
    ),
    cont AS (
        SELECT p.id,
               count(*) FILTER (WHERE COALESCE(pa.status, 'ativo') = 'ativo') AS ativos,
               count(pa.id) AS total
          FROM p LEFT JOIN protocolo_animais pa ON pa.protocolo_id = p.id
         GROUP BY p.id
    )
    SELECT COALESCE(jsonb_object_agg(cont.id::text, jsonb_build_object('ativos', cont.ativos, 'total', cont.total)), '{}'::jsonb)
      INTO v_por FROM cont;

    WITH ia AS (
        SELECT pe.protocolo_id, min(pe.ordem) AS ordem_ia
          FROM protocolo_etapas pe
          JOIN protocolos_reprodutivos pr ON pr.id = pe.protocolo_id
         WHERE pr.tenant_id = v_tenant AND pr.status <> 'cancelado'
           AND (p_fazenda_id IS NULL OR pr.fazenda_id = p_fazenda_id) AND auth_helpers.pode_fazenda(pr.fazenda_id)
           AND pe.tipo_acao = 'ia' AND pe.status = 'realizada'
         GROUP BY pe.protocolo_id
    ),
    ins AS (
        SELECT pa.id, pa.resultado_final
          FROM ia
          JOIN protocolo_animais pa ON pa.protocolo_id = ia.protocolo_id
          LEFT JOIN protocolo_etapas es ON es.id = pa.etapa_saida_id
         WHERE pa.status IS DISTINCT FROM 'excluido' OR (es.ordem IS NOT NULL AND es.ordem > ia.ordem_ia)
    )
    SELECT count(*), count(*) FILTER (WHERE resultado_final = 'Prenha') INTO v_insem, v_prenhas FROM ins;

    RETURN jsonb_build_object('por_protocolo', v_por, 'inseminadas', v_insem, 'prenhas', v_prenhas);
END;
$function$;

REVOKE ALL ON FUNCTION public.protocolos_resumo(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.protocolos_resumo(uuid) TO authenticated;
