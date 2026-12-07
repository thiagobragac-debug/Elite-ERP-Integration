-- =============================================================================
-- Pesagens: data validada no servidor (revisão 2026-12-08)
--
-- Problema: a tela bloqueava pesagem com data futura, mas o banco aceitava (a API/importação
-- gravava "pesagem de 2027") e também aceitava pesagem ANTERIOR à entrada do animal na
-- fazenda (ex.: 01/01/2020 para um animal comprado em 2026), distorcendo GMD e histórico.
--
-- Regra (trigger BEFORE INSERT OR UPDATE em pesagens):
--  * data_pesagem não pode ser futura (data de hoje no fuso de São Paulo);
--  * data_pesagem não pode ser anterior à ENTRADA do animal:
--        entrada = lotes_compra.data_compra (via animais.lote_compra_id),
--                  senão animais.created_at (data local);
--    e, se o animal já tem pesagem mais antiga que essa entrada (histórico legado/importado),
--    vale a pesagem mais antiga — assim o histórico existente nunca vira "inválido";
--  * em UPDATE só valida quando a data (ou o animal) muda: editar observação/peso de um
--    registro legado continua possível;
--  * linhas excluídas logicamente (deleted_at) não são validadas.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- Reversão: DROP TRIGGER trg_pesagens_valida_data ON public.pesagens;
-- =============================================================================

CREATE OR REPLACE FUNCTION public.fn_valida_data_pesagem()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_hoje     DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_entrada  DATE;
    v_primeira DATE;
BEGIN
    IF NEW.data_pesagem IS NULL OR NEW.deleted_at IS NOT NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'UPDATE'
       AND NEW.data_pesagem IS NOT DISTINCT FROM OLD.data_pesagem
       AND NEW.animal_id IS NOT DISTINCT FROM OLD.animal_id THEN
        RETURN NEW;
    END IF;

    IF NEW.data_pesagem > v_hoje THEN
        RAISE EXCEPTION 'Data da pesagem (%) está no futuro. Informe hoje ou uma data passada.',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY');
    END IF;

    SELECT COALESCE(lc.data_compra, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date)
      INTO v_entrada
      FROM animais a
      LEFT JOIN lotes_compra lc ON lc.id = a.lote_compra_id
     WHERE a.id = NEW.animal_id;

    SELECT MIN(p.data_pesagem)
      INTO v_primeira
      FROM pesagens p
     WHERE p.animal_id = NEW.animal_id
       AND p.deleted_at IS NULL
       AND p.id IS DISTINCT FROM NEW.id;

    IF v_primeira IS NOT NULL AND (v_entrada IS NULL OR v_primeira < v_entrada) THEN
        v_entrada := v_primeira;
    END IF;

    IF v_entrada IS NOT NULL AND NEW.data_pesagem < v_entrada THEN
        RAISE EXCEPTION 'Data da pesagem (%) é anterior à entrada do animal na fazenda (%).',
            to_char(NEW.data_pesagem, 'DD/MM/YYYY'), to_char(v_entrada, 'DD/MM/YYYY');
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_pesagens_valida_data ON public.pesagens;
CREATE TRIGGER trg_pesagens_valida_data
    BEFORE INSERT OR UPDATE ON public.pesagens
    FOR EACH ROW
    EXECUTE FUNCTION public.fn_valida_data_pesagem();

COMMENT ON FUNCTION public.fn_valida_data_pesagem() IS
    'Pesagem: data não pode ser futura nem anterior à entrada do animal (compra ou cadastro).';
