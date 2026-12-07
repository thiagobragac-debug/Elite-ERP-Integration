-- ============================================================================
-- Protocolos de IATF para gado de CORTE (progesterona P4 + estradiol E2)
-- ----------------------------------------------------------------------------
-- O catálogo de sistema só tinha UM protocolo de corte ("IATF Corte (P4 + BE)").
-- Acrescenta as variações usadas na prática de corte/zebuíno:
--   1) IATF Corte — implante reutilizado (2º/3º uso)
--   2) IATF Novilhas de Corte (P4 + E2, sem eCG)
--   3) Ressincronização D22 (P4 + BE) — 2ª IATF nas não gestantes
-- Doses e prazos seguem as bulas dos fabricantes; o veterinário responsável deve
-- ajustar. Idempotente: não recria o que já existe (por nome, no catálogo de sistema).
-- ============================================================================

DO $$
DECLARE
    v_id uuid;
BEGIN
    -- 1) Implante reutilizado ------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM protocolo_templates WHERE is_sistema AND nome = 'IATF Corte (Implante Reutilizado)') THEN
        v_id := gen_random_uuid();
        INSERT INTO protocolo_templates (id, tenant_id, nome, descricao, tipo, is_sistema)
        VALUES (v_id, NULL, 'IATF Corte (Implante Reutilizado)',
                'IATF de corte com implante de progesterona de 2º/3º uso (menor carga de P4): benzoato de estradiol + implante no D0, retirada com PGF2α + eCG + cipionato no D8 e IATF no D10. Útil para reduzir custo em vacas cíclicas com boa condição corporal.',
                'IATF', true);
        INSERT INTO protocolo_template_etapas (template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem) VALUES
        (v_id, 'D0 — Implante reutilizado + BE', 0, 'farmaco',
         'Inserir implante já utilizado (desinfetado conforme o fabricante; no máximo 3 usos) e aplicar 2 mg de benzoato de estradiol IM. Avaliar ECC (mín. 2,75 em escala 1–5) e ciclicidade. Em anestro/ECC baixa, preferir implante novo.', true, 1),
        (v_id, 'D8 — Retirada + PGF + eCG + CE', 8, 'farmaco',
         'Retirar o implante. Aplicar PGF2α (150 µg de D-cloprostenol), eCG (300 UI; até 400 UI em anestro/primíparas) e cipionato de estradiol (0,5 mg) ou benzoato (1 mg) IM.', true, 2),
        (v_id, 'D10 — IATF', 10, 'ia',
         'Inseminação em tempo fixo 48–54 h após a retirada do implante. Registrar touro/partida de sêmen e inseminador.', true, 3),
        (v_id, 'D40 — Diagnóstico', 40, 'diagnostico',
         'Diagnóstico de gestação por ultrassonografia 30 dias após a IATF. Registrar resultado e dias de gestação.', true, 4);
    END IF;

    -- 2) Novilhas ------------------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM protocolo_templates WHERE is_sistema AND nome = 'IATF Novilhas de Corte (P4 + E2)') THEN
        v_id := gen_random_uuid();
        INSERT INTO protocolo_templates (id, tenant_id, nome, descricao, tipo, is_sistema)
        VALUES (v_id, NULL, 'IATF Novilhas de Corte (P4 + E2)',
                'IATF para novilhas de corte (a partir de ~14–15 meses, ≥60–65% do peso adulto e ECC ≥ 3,0): implante de P4 novo + benzoato de estradiol no D0, retirada + PGF2α + cipionato no D8 (eCG só se pré-púberes) e IATF no D10.',
                'IATF', true);
        INSERT INTO protocolo_template_etapas (template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem) VALUES
        (v_id, 'D0 — Seleção + implante P4 + BE', 0, 'farmaco',
         'Selecionar novilhas aptas (idade, peso mínimo ~60–65% do adulto, ECC ≥ 3,0; avaliar trato reprodutivo/escore de ovários). Inserir implante novo de progesterona e aplicar 2 mg de benzoato de estradiol IM.', true, 1),
        (v_id, 'D8 — Retirada + PGF + CE', 8, 'farmaco',
         'Retirar o implante. Aplicar PGF2α (150 µg de D-cloprostenol) e cipionato de estradiol (0,5–1,0 mg) IM. eCG (200–300 UI) apenas em novilhas pré-púberes ou de baixa condição.', true, 2),
        (v_id, 'D10 — IATF', 10, 'ia',
         'Inseminação em tempo fixo 48–52 h após a retirada do implante (novilhas costumam responder mais cedo). Registrar touro/partida e inseminador.', true, 3),
        (v_id, 'D40 — Diagnóstico', 40, 'diagnostico',
         'Diagnóstico por ultrassonografia 30 dias após a IATF.', true, 4);
    END IF;

    -- 3) Ressincronização ----------------------------------------------------
    IF NOT EXISTS (SELECT 1 FROM protocolo_templates WHERE is_sistema AND nome = 'Ressincronização D22 (P4 + BE)') THEN
        v_id := gen_random_uuid();
        INSERT INTO protocolo_templates (id, tenant_id, nome, descricao, tipo, is_sistema)
        VALUES (v_id, NULL, 'Ressincronização D22 (P4 + BE)',
                'Ressincronização para a 2ª IATF das fêmeas não gestantes, a partir da 1ª IATF: novo implante + BE no D22 (sem diagnóstico prévio), diagnóstico por ultrassom no D30 com retirada do implante + PGF2α + eCG nas vazias, e 2ª IATF no D32.',
                'IATF', true);
        INSERT INTO protocolo_template_etapas (template_id, nome_etapa, dia_relativo, tipo_acao, instrucao, obrigatorio, ordem) VALUES
        (v_id, 'D0 — 1ª IATF', 0, 'ia',
         'Dia da 1ª IATF (referência do programa). Registrar touro/partida de sêmen e inseminador.', true, 1),
        (v_id, 'D22 — Novo implante + BE', 22, 'farmaco',
         'Em todas as fêmeas inseminadas: inserir novo implante de progesterona e aplicar 2 mg de benzoato de estradiol IM. A P4 não prejudica a gestação inicial.', true, 2),
        (v_id, 'D30 — Diagnóstico + retirada nas vazias', 30, 'diagnostico',
         'Ultrassonografia (30 dias da IATF). Gestantes: retirar o implante e encerrar o protocolo. Vazias: retirar o implante e aplicar PGF2α (150 µg), eCG (300 UI) e cipionato de estradiol (0,5–1,0 mg) IM.', true, 3),
        (v_id, 'D32 — 2ª IATF', 32, 'ia',
         'Inseminação em tempo fixo 48–54 h após a retirada do implante, apenas nas fêmeas não gestantes. Registrar touro/partida e inseminador.', true, 4),
        (v_id, 'D62 — Diagnóstico final', 62, 'diagnostico',
         'Diagnóstico de gestação por ultrassonografia 30 dias após a 2ª IATF. Vazias seguem para repasse com touro ou descarte.', true, 5);
    END IF;
END $$;
