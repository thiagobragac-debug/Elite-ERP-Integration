-- Limpeza FÍSICA dos dados de teste "ZZE" da validação ao vivo de 2026-12-07 (parto natimorto e
-- etapa de IA com touro/partida/inseminador). Tenant Elite Agro.
--   * matrizes ZZE-M1 e ZZE-M2
--   * protocolo "ZZE Protocolo IA" (etapas e animais do protocolo) e os eventos reprodutivos delas
-- COMO USAR: roda em transação e termina em ROLLBACK (simulação). Confira os NOTICE e, se as
-- contagens estiverem certas, troque o ROLLBACK final por COMMIT.
--   npx supabase db query --linked -f scripts/limpar-zze-teste.sql

BEGIN;

DO $$
DECLARE
    v_tenant CONSTANT uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
    v_prot   CONSTANT uuid := '1c30af89-bc01-4ec8-9823-c991329a5b96';
    v_ids    uuid[];
    v_n      int;
BEGIN
    SELECT array_agg(id) INTO v_ids FROM public.animais
     WHERE tenant_id = v_tenant AND brinco IN ('ZZE-M1', 'ZZE-M2');
    IF v_ids IS NULL OR array_length(v_ids, 1) <> 2 THEN
        RAISE EXCEPTION 'Esperava 2 matrizes ZZE, achei %. Abortando.', coalesce(array_length(v_ids, 1), 0);
    END IF;

    DELETE FROM public.eventos_reprodutivos WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'eventos removidos: % (esperado 2)', v_n;

    DELETE FROM public.protocolo_animais WHERE protocolo_id = v_prot;
    DELETE FROM public.protocolo_etapas WHERE protocolo_id = v_prot;
    DELETE FROM public.protocolos_reprodutivos WHERE id = v_prot AND tenant_id = v_tenant AND nome = 'ZZE Protocolo IA';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'protocolos removidos: % (esperado 1)', v_n;

    DELETE FROM public.pesagens WHERE tenant_id = v_tenant AND animal_id = ANY (v_ids);
    DELETE FROM public.animais WHERE tenant_id = v_tenant AND id = ANY (v_ids);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RAISE NOTICE 'animais removidos: % (esperado 2)', v_n;
END $$;

-- Simulação por padrão. Troque por COMMIT depois de conferir os NOTICE acima.
ROLLBACK;
