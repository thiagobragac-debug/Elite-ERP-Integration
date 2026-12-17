-- PCT-38 / INT-17: o gatilho de custo da sanidade nao pode apagar o custo pela data.
-- Problema: fn_calcular_custo_sanidade_animal (BEFORE INSERT OR UPDATE OF produto_id, quantidade_dose em sanidade_animais)
-- sempre regrava valor_unitario_aplicado com a media de HOJE. Os RPCs (register_health_event, rpc_confirm_health_event...)
-- contornam com um UPDATE posterior que so mexe nas colunas de valor (nao redispara), mas editar a dose de um manejo
-- retroativo depois disso revalorava tudo no custo de hoje e destruia o custo da data.
-- Agora:
--   * INSERT: so calcula se o valor unitario vier nulo ou zero (quem ja informou o custo da data, mantem);
--   * UPDATE com o mesmo produto: mantem o unitario gravado e so refaz o total (nova dose x unitario);
--   * UPDATE trocando o produto: recalcula pelo custo atual (nao ha custo historico daquele produto);
--   * deposito de terceiros continua custo zero (fica antes de tudo, inclusive no INSERT com valor informado).
-- Guarda md5 da definicao viva. Ensaiada em BEGIN/ROLLBACK (supabase/tests/cenario_pct38_gatilho_sanidade.sql).
BEGIN;

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.fn_calcular_custo_sanidade_animal()'::regprocedure)) <> '5b4e7434cc2569a6ec3606bb47411d00' THEN
    RAISE EXCEPTION 'PCT38: a definicao viva de fn_calcular_custo_sanidade_animal mudou desde a leitura; releia-a.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.fn_calcular_custo_sanidade_animal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_custo_medio numeric := 0;
  v_dep uuid;
  v_terceiros boolean := false;
BEGIN
  IF NEW.produto_id IS NOT NULL THEN
    SELECT s.deposito_id INTO v_dep FROM public.sanidade s WHERE s.id = NEW.sanidade_id;
    v_terceiros := v_dep IS NOT NULL AND public.fn_deposito_de_terceiros(v_dep);

    NEW.quantidade_dose := COALESCE(NEW.quantidade_dose, 1);
    IF NEW.quantidade_dose <= 0 THEN
      NEW.quantidade_dose := 1;
    END IF;

    IF v_terceiros THEN
      NEW.valor_unitario_aplicado := 0;
      NEW.valor_total_aplicado    := 0;
    ELSIF TG_OP = 'UPDATE' AND NEW.produto_id IS NOT DISTINCT FROM OLD.produto_id
          AND COALESCE(OLD.valor_unitario_aplicado, 0) > 0 THEN
      -- mesma droga, so mudou a dose: mantem o custo unitario ja gravado (pode ser o custo da data do manejo)
      NEW.valor_unitario_aplicado := OLD.valor_unitario_aplicado;
      NEW.valor_total_aplicado    := NEW.quantidade_dose * OLD.valor_unitario_aplicado;
    ELSIF TG_OP = 'INSERT' AND COALESCE(NEW.valor_unitario_aplicado, 0) > 0 THEN
      -- quem insere ja informou o custo (pela data): so refaz o total com a dose final
      NEW.valor_total_aplicado    := NEW.quantidade_dose * NEW.valor_unitario_aplicado;
    ELSE
      -- media ponderada so dos depositos proprios
      SELECT COALESCE(SUM(se.custo_medio * se.quantidade) / NULLIF(SUM(se.quantidade), 0), 0)
        INTO v_custo_medio
        FROM public.saldos_estoque se
       WHERE se.produto_id = NEW.produto_id
         AND se.tenant_id = NEW.tenant_id
         AND NOT public.fn_deposito_de_terceiros(se.deposito_id);

      -- sem saldo proprio (estoque negativo ou produto sem entrada ainda): custo do cadastro
      IF v_custo_medio = 0 THEN
        SELECT COALESCE(custo_medio, 0) INTO v_custo_medio FROM public.produtos WHERE id = NEW.produto_id;
      END IF;

      NEW.valor_unitario_aplicado := v_custo_medio;
      NEW.valor_total_aplicado    := NEW.quantidade_dose * v_custo_medio;
    END IF;
  END IF;

  RETURN NEW;
END;
$function$;

COMMIT;
