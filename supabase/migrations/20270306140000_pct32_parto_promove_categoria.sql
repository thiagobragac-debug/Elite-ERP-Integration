-- PCT-32 (REP-08): parto conta partos e promove a categoria (Novilha -> Vaca no 1o parto; excluir o parto desfaz).
-- Colunas novas em animais: numero_partos, data_ultimo_parto, categoria_antes_parto. fase_atual segue como está. Partiu da definição viva de 15/12/2026.
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS numero_partos int NOT NULL DEFAULT 0, ADD COLUMN IF NOT EXISTS data_ultimo_parto date, ADD COLUMN IF NOT EXISTS categoria_antes_parto varchar;

CREATE OR REPLACE FUNCTION public.recalcular_fase_reprodutiva(p_animal_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_u    RECORD;
    v_fase text;
    v_partos int;
    v_ult date;
BEGIN
    SELECT id, tipo_evento, resultado, data_evento INTO v_u
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id
       AND tenant_id = p_tenant_id
       AND deleted_at IS NULL
       AND COALESCE(status, 'completed') = 'completed'
       AND (
            (tipo_evento = 'Palpação' AND resultado IN ('Prenha', 'Vazia'))
            OR tipo_evento = 'Parto'
       )
     ORDER BY data_evento DESC, created_at DESC
     LIMIT 1;

    v_fase := CASE
        WHEN v_u.tipo_evento = 'Palpação' THEN v_u.resultado
        WHEN v_u.tipo_evento = 'Parto' AND v_u.resultado IN ('Aborto', 'Natimorto') THEN 'Vazia'
        WHEN v_u.tipo_evento = 'Parto' THEN 'Lactação'
    END;

    -- Desmama encerra a lactação, mas não mexe em quem já está prenha de novo (o toque é o último
    -- conclusivo e decide sozinho). No gemelar, só depois da última cria desmamada.
    IF v_fase = 'Lactação'
       AND EXISTS (SELECT 1 FROM eventos_reprodutivos d
                    WHERE d.animal_id = p_animal_id AND d.tenant_id = p_tenant_id AND d.deleted_at IS NULL
                      AND d.tipo_evento = 'Desmama' AND d.data_evento >= v_u.data_evento)
       AND NOT EXISTS (SELECT 1 FROM animais c
                        WHERE c.parto_evento_id = v_u.id AND c.tenant_id = p_tenant_id AND c.deleted_at IS NULL
                          AND c.data_desmama IS NULL AND upper(COALESCE(c.status, '')) IN ('ATIVO', 'QUARENTENA')) THEN
        v_fase := 'Vazia';
    END IF;

    -- PCT-32 (REP-08): conta os partos de cria nascida e promove Novilha -> Vaca no primeiro parto; sem partos, desfaz
    -- só a promoção que o sistema fez (categoria_antes_parto guarda a categoria original).
    SELECT count(*), max(data_evento) INTO v_partos, v_ult
      FROM eventos_reprodutivos
     WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
       AND COALESCE(status, 'completed') = 'completed'
       AND tipo_evento = 'Parto' AND COALESCE(resultado, '') NOT IN ('Aborto', 'Natimorto');
    UPDATE animais SET numero_partos = v_partos, data_ultimo_parto = v_ult,
           categoria = CASE WHEN v_partos >= 1 AND lower(categoria) = 'novilha' THEN 'Vaca'
                            WHEN v_partos = 0 AND categoria_antes_parto IS NOT NULL THEN categoria_antes_parto
                            ELSE categoria END,
           categoria_antes_parto = CASE WHEN v_partos >= 1 AND lower(categoria) = 'novilha' THEN categoria
                                        WHEN v_partos = 0 THEN NULL
                                        ELSE categoria_antes_parto END
     WHERE id = p_animal_id AND tenant_id = p_tenant_id;

    IF v_fase IS NOT NULL THEN
        UPDATE animais SET fase_atual = v_fase
         WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    ELSE
        UPDATE animais SET fase_atual = DEFAULT
         WHERE id = p_animal_id AND tenant_id = p_tenant_id
           AND fase_atual IN ('Prenha', 'Vazia', 'Lactação');
    END IF;
END;
$function$;

-- Backfill: recalcula quem já tem parto registrado.
DO $bf$
DECLARE r record;
BEGIN
  FOR r IN SELECT DISTINCT animal_id, tenant_id FROM eventos_reprodutivos WHERE tipo_evento = 'Parto' AND deleted_at IS NULL AND animal_id IS NOT NULL LOOP
    PERFORM public.recalcular_fase_reprodutiva(r.animal_id, r.tenant_id);
  END LOOP;
END $bf$;
