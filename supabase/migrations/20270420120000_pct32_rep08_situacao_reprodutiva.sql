-- PCT-32 (REP-08, parte final): situação reprodutiva da fêmea.
--  1) animais.situacao_reprodutiva (NAO_EXPOSTA, EM_PROTOCOLO, COBERTA, PRENHA, PARIDA, VAZIA, DESCARTE; NULL para macho),
--     mantida por recalcular_fase_reprodutiva a partir de cobertura (IATF/Monta), toque, parto e protocolo em andamento.
--  2) Primípara x Multípara não ganha coluna: sai de animais.numero_partos (1 = primípara, >= 2 = multípara), já mantido desde 20270306140000.
--  3) Gatilhos em protocolo_animais / protocolos_reprodutivos para a situação acompanhar entrada/saída/conclusão do protocolo.
--  4) Backfill de todas as fêmeas.
--  recalcular_fase_reprodutiva parte da definição viva (md5 28a3fd14d88c1c761930a60ba881193d, igual à da migration 20270306140000).
--  Guarda: aborta se a definição viva mudou. Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).

DO $guarda$
BEGIN
    IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p
         WHERE p.proname = 'recalcular_fase_reprodutiva' AND p.pronamespace = 'public'::regnamespace)
       IS DISTINCT FROM '28a3fd14d88c1c761930a60ba881193d' THEN
        RAISE EXCEPTION 'recalcular_fase_reprodutiva mudou no banco desde a leitura (md5 esperado 28a3fd14...): releia a definição viva antes de aplicar.';
    END IF;
END
$guarda$;

ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS situacao_reprodutiva text;
DO $c$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_animais_situacao_reprodutiva') THEN
        ALTER TABLE public.animais ADD CONSTRAINT chk_animais_situacao_reprodutiva
            CHECK (situacao_reprodutiva IS NULL OR situacao_reprodutiva IN ('NAO_EXPOSTA', 'EM_PROTOCOLO', 'COBERTA', 'PRENHA', 'PARIDA', 'VAZIA', 'DESCARTE'));
    END IF;
END
$c$;
COMMENT ON COLUMN public.animais.situacao_reprodutiva IS
    'Situação reprodutiva da fêmea (NULL em macho), derivada dos eventos por recalcular_fase_reprodutiva. fase_atual segue como estava.';
CREATE INDEX IF NOT EXISTS idx_animais_situacao_reprodutiva ON public.animais (tenant_id, situacao_reprodutiva) WHERE situacao_reprodutiva IS NOT NULL;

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
    v_sit  text;
    v_cob  date;
    v_prot date;
    v_sexo text;
    v_status text;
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

    -- PCT-32 (REP-08): situação reprodutiva (só fêmea). Prioridade: descartada > protocolo em andamento iniciado
    -- depois do último evento > último evento (cobertura sem toque = COBERTA; toque Prenha; parto = PARIDA; toque Vazia,
    -- aborto/natimorto ou lactação já desmamada = VAZIA) > sem nenhum evento = NAO_EXPOSTA.
    SELECT sexo, status INTO v_sexo, v_status FROM animais WHERE id = p_animal_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF upper(COALESCE(v_sexo, '')) NOT IN ('F', 'FEMEA', 'FÊMEA') THEN
        v_sit := NULL;
    ELSIF upper(COALESCE(v_status, '')) = 'DESCARTADO' THEN
        v_sit := 'DESCARTE';
    ELSE
        SELECT max(data_evento) INTO v_cob
          FROM eventos_reprodutivos
         WHERE animal_id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL
           AND COALESCE(status, 'completed') = 'completed' AND tipo_evento IN ('IATF', 'Monta');
        SELECT max(pr.data_inicio) INTO v_prot
          FROM protocolo_animais pa
          JOIN protocolos_reprodutivos pr ON pr.id = pa.protocolo_id
         WHERE pa.animal_id = p_animal_id AND pa.status = 'ativo'
           AND pr.tenant_id = p_tenant_id AND pr.status = 'ativo';

        IF v_prot IS NOT NULL
           AND v_prot > GREATEST(COALESCE(v_u.data_evento, v_prot - 1), COALESCE(v_cob, v_prot - 1)) THEN
            v_sit := 'EM_PROTOCOLO';
        ELSIF v_cob IS NOT NULL AND (v_u.id IS NULL OR v_cob > v_u.data_evento) THEN
            v_sit := 'COBERTA';
        ELSIF v_fase = 'Prenha' THEN
            v_sit := 'PRENHA';
        ELSIF v_fase = 'Lactação' THEN
            v_sit := 'PARIDA';
        ELSIF v_fase = 'Vazia' THEN
            v_sit := 'VAZIA';
        ELSE
            v_sit := 'NAO_EXPOSTA';
        END IF;
    END IF;
    UPDATE animais SET situacao_reprodutiva = v_sit
     WHERE id = p_animal_id AND tenant_id = p_tenant_id AND situacao_reprodutiva IS DISTINCT FROM v_sit;
END;
$function$;

-- Protocolo: entrada/saída da fêmea e conclusão/cancelamento do protocolo refazem a situação.
CREATE OR REPLACE FUNCTION public.fn_situacao_reprodutiva_por_protocolo_animal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid;
BEGIN
    SELECT tenant_id INTO v_tenant FROM protocolos_reprodutivos WHERE id = COALESCE(NEW.protocolo_id, OLD.protocolo_id);
    IF v_tenant IS NOT NULL THEN
        PERFORM public.recalcular_fase_reprodutiva(COALESCE(NEW.animal_id, OLD.animal_id), v_tenant);
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_situacao_reprodutiva_por_protocolo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    r record;
BEGIN
    FOR r IN SELECT animal_id FROM protocolo_animais WHERE protocolo_id = NEW.id LOOP
        PERFORM public.recalcular_fase_reprodutiva(r.animal_id, NEW.tenant_id);
    END LOOP;
    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_situacao_reprodutiva_por_protocolo_animal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_situacao_reprodutiva_por_protocolo() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_situacao_reprodutiva_protocolo_animal ON public.protocolo_animais;
CREATE TRIGGER trg_situacao_reprodutiva_protocolo_animal
    AFTER INSERT OR DELETE OR UPDATE OF status ON public.protocolo_animais
    FOR EACH ROW EXECUTE FUNCTION public.fn_situacao_reprodutiva_por_protocolo_animal();

DROP TRIGGER IF EXISTS trg_situacao_reprodutiva_protocolo ON public.protocolos_reprodutivos;
CREATE TRIGGER trg_situacao_reprodutiva_protocolo
    AFTER UPDATE OF status, data_inicio ON public.protocolos_reprodutivos
    FOR EACH ROW WHEN (OLD.status IS DISTINCT FROM NEW.status OR OLD.data_inicio IS DISTINCT FROM NEW.data_inicio)
    EXECUTE FUNCTION public.fn_situacao_reprodutiva_por_protocolo();

-- Backfill: todas as fêmeas.
DO $bf$
DECLARE r record;
BEGIN
    FOR r IN SELECT id, tenant_id FROM animais WHERE upper(COALESCE(sexo, '')) IN ('F', 'FEMEA', 'FÊMEA') LOOP
        PERFORM public.recalcular_fase_reprodutiva(r.id, r.tenant_id);
    END LOOP;
END
$bf$;
