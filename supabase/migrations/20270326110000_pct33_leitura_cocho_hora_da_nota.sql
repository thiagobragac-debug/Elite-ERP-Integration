-- PCT-33 (Nutrição P2) — NUT-09 (leitura de cocho sem internet).
-- A nota do cocho pode ser dada sem sinal e enviada depois. Para não gravar a hora do ENVIO como se fosse a da
-- leitura, a função aceita `p_registrada_em` (hora em que a nota foi dada, no aparelho) e a nota mais recente
-- vence: uma nota dada às 06h sem sinal não apaga a das 07h lançada por outra pessoa com sinal.
--   * p_registrada_em nulo ou no futuro = agora (comportamento de hoje).
--   * Conflito (mesmo lote e dia): só sobrescreve se a nova leitura for do mesmo instante ou mais recente.
-- Assinatura nova (7 parâmetros); a antiga (6) é removida. Único chamador: a tela de Nutrição.
-- Guarda: confere a função viva (md5) antes de recriar.

DO $g$
DECLARE v_def text;
BEGIN
  IF to_regprocedure('public.registrar_leitura_cocho(uuid,uuid,date,integer,numeric,text)') IS NULL THEN
    RETURN;                                                  -- já aplicada
  END IF;
  v_def := pg_get_functiondef('public.registrar_leitura_cocho(uuid,uuid,date,integer,numeric,text)'::regprocedure);
  IF md5(v_def) <> '64292af3ceb5527fb83b032056ce5f25' THEN
    RAISE EXCEPTION 'PCT-33: registrar_leitura_cocho no banco diverge da definição em que esta migration se baseou (md5 %). Releia a função viva antes de seguir.', md5(v_def);
  END IF;
END $g$;

DROP FUNCTION IF EXISTS public.registrar_leitura_cocho(uuid, uuid, date, integer, numeric, text);

CREATE OR REPLACE FUNCTION public.registrar_leitura_cocho(
    p_tenant_id uuid,
    p_lote_id uuid,
    p_data date,
    p_nota integer,
    p_ajuste_pct numeric,
    p_observacao text DEFAULT NULL::text,
    p_registrada_em timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_fazenda uuid;
    v_id      uuid;
    v_quando  timestamptz := LEAST(COALESCE(p_registrada_em, now()), now());
BEGIN
    IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_nutricao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar leitura de cocho.' USING ERRCODE = '42501';
    END IF;
    SELECT l.fazenda_id INTO v_fazenda FROM lotes l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id AND l.deleted_at IS NULL;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Lote não encontrado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_fazenda);
    IF p_data IS NULL OR p_data > (timezone('America/Sao_Paulo', now()))::date THEN
        RAISE EXCEPTION 'A data da leitura de cocho não pode estar no futuro.';
    END IF;
    IF p_nota IS NULL OR p_nota NOT BETWEEN -1 AND 4 THEN
        RAISE EXCEPTION 'Escolha a nota do cocho (de -1 a 4).';
    END IF;
    IF COALESCE(p_ajuste_pct, 0) NOT BETWEEN -50 AND 50 THEN
        RAISE EXCEPTION 'O ajuste do próximo trato deve ficar entre -50%% e +50%%.';
    END IF;

    INSERT INTO leituras_cocho (tenant_id, fazenda_id, lote_id, data, nota, ajuste_pct, observacao, registrada_em)
    VALUES (p_tenant_id, v_fazenda, p_lote_id, p_data, p_nota, COALESCE(p_ajuste_pct, 0), NULLIF(btrim(p_observacao), ''), v_quando)
    ON CONFLICT (tenant_id, lote_id, data) DO UPDATE
       SET nota = EXCLUDED.nota, ajuste_pct = EXCLUDED.ajuste_pct, observacao = EXCLUDED.observacao,
           registrada_por = auth.uid(), registrada_em = EXCLUDED.registrada_em
     WHERE leituras_cocho.registrada_em <= EXCLUDED.registrada_em     -- a nota mais recente vence
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN                                              -- havia uma nota mais recente: ela fica
        SELECT id INTO v_id FROM leituras_cocho
         WHERE tenant_id = p_tenant_id AND lote_id = p_lote_id AND data = p_data;
    END IF;
    RETURN v_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_leitura_cocho(uuid, uuid, date, integer, numeric, text, timestamp with time zone) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_leitura_cocho(uuid, uuid, date, integer, numeric, text, timestamp with time zone) TO authenticated, service_role;
