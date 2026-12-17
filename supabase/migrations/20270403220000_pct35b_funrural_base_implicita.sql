-- PCT-35b / REL-05: o relatório "Funrural retido no período" mostrava como base o valor BRUTO quando o acerto não gravou
-- funrural_base (acertos anteriores à PCT-18, ou feitos sem informar a base). Mas o retido gravado já incluía as bonificações
-- (regra padrão: bruto + bonificações), então base e retido pareciam inconsistentes (ex.: RM-2026-0001: base 41.322,67, retido
-- 624,34 = 1,5% de 41.622,67). Agora: base gravada; senão, a base IMPLÍCITA (retido ÷ alíquota); senão, o bruto.
-- Mesma assinatura e mesmas colunas (CREATE OR REPLACE). Guarda md5 da definição VIVA lida em 2026-12-17.
DO $guarda$
BEGIN
    IF md5(pg_get_functiondef('public.relatorio_funrural_periodo(date,date,uuid)'::regprocedure)) <> '90dfbe6e89c8e7e27c3fe8f4cab0541e' THEN
        RAISE EXCEPTION 'relatorio_funrural_periodo mudou no banco desde a leitura (md5 esperado 90dfbe6e...): refazer a partir da definição viva.';
    END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.relatorio_funrural_periodo(p_inicio date, p_fim date, p_fazenda uuid DEFAULT NULL)
 RETURNS TABLE(r_data date, r_romaneio text, r_comprador text, r_cnpj text, r_valor_bruto numeric, r_base numeric,
               r_aliquota numeric, r_funrural numeric, r_valor_liquido numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE v_t uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT (public.fn_pode_modulo('financeiro', 'read') OR public.fn_pode_modulo('comercial', 'read')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver vendas.' USING ERRCODE = '42501';
    END IF;
    IF p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio THEN
        RAISE EXCEPTION 'Informe o período.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);
    RETURN QUERY
    SELECT r.acerto_data, r.codigo, r.comprador, r.comprador_cnpj, r.valor_bruto,
           COALESCE(r.funrural_base,
                    CASE WHEN COALESCE(r.funrural_pct, 0) > 0 AND COALESCE(r.valor_funrural, 0) > 0
                         THEN round(r.valor_funrural * 100 / r.funrural_pct, 2) END,
                    r.valor_bruto),
           r.funrural_pct, COALESCE(r.valor_funrural, 0), r.valor_liquido
      FROM public.romaneios r
     WHERE r.tenant_id = v_t AND (p_fazenda IS NULL OR r.fazenda_id = p_fazenda)
       AND r.acerto_data BETWEEN p_inicio AND p_fim AND COALESCE(r.status, '') NOT ILIKE 'cancel%'
     ORDER BY r.acerto_data, r.codigo;
END
$function$;

REVOKE ALL ON FUNCTION public.relatorio_funrural_periodo(date, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.relatorio_funrural_periodo(date, date, uuid) TO authenticated, service_role;
