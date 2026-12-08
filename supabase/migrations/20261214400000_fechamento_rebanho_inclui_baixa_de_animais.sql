-- Fechamento mensal do rebanho: estende a trava à BAIXA de animais (morte, venda, abate, descarte).
-- A baixa é a movimentação que mais altera o saldo de cabeças de um mês já fechado; sem a trava, o
-- resumo gravado no fechamento deixava de bater com o rebanho.
--
-- Só dispara quando baixa_data muda (incluir, alterar ou desfazer a baixa): editar outros dados de um
-- animal já baixado continua livre. Rotinas sem usuário (auth.uid() nulo) não são barradas.
-- Atenção: NUNCA aplicar com `supabase db push`.

CREATE OR REPLACE FUNCTION public.fn_rebanho_periodo_baixa_animal() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_data date;
BEGIN
  IF auth.uid() IS NULL OR NEW.baixa_data IS NOT DISTINCT FROM OLD.baixa_data THEN
    RETURN NEW;
  END IF;

  FOREACH v_data IN ARRAY ARRAY[OLD.baixa_data, NEW.baixa_data] LOOP
    IF v_data IS NULL THEN CONTINUE; END IF;
    IF EXISTS (
      SELECT 1 FROM public.periodos_rebanho p
       WHERE p.tenant_id = NEW.tenant_id
         AND p.status = 'FECHADO'
         AND (p.fazenda_id IS NULL OR p.fazenda_id = NEW.fazenda_id)
         AND p.ano = extract(year FROM v_data)::int
         AND p.mes = extract(month FROM v_data)::int
    ) THEN
      RAISE EXCEPTION 'REBANHO_PERIODO_FECHADO: o mês %/% do rebanho está fechado; a baixa de animal com essa data não pode ser lançada, alterada ou desfeita. Peça a reabertura a quem tem permissão de administração.',
        lpad(extract(month FROM v_data)::int::text, 2, '0'), extract(year FROM v_data)::int
        USING ERRCODE = '42501';
    END IF;
  END LOOP;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_rebanho_periodo_baixa_animal ON public.animais;
CREATE TRIGGER trg_rebanho_periodo_baixa_animal BEFORE UPDATE OF baixa_data ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.fn_rebanho_periodo_baixa_animal();
