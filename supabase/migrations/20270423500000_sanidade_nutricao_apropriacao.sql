-- Lote 6 da análise de 22/12/2026 (B-10, B-13, C-01).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423500000_sanidade_nutricao_apropriacao.sql
-- NUNCA usar db push.

ALTER TABLE public.produtos
  ADD COLUMN IF NOT EXISTS carencias_via jsonb NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS proibido_lactacao boolean NOT NULL DEFAULT false;

-- "Não usar em vacas em lactação": lactante = fêmea com cria viva, não desmamada, de até 10 meses.
CREATE OR REPLACE FUNCTION public.trg_sanidade_bloqueia_lactante()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_brinco text;
  v_produto text;
BEGIN
  SELECT p.nome INTO v_produto FROM public.produtos p
   WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id AND p.proibido_lactacao;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;
  SELECT m.brinco INTO v_brinco
    FROM public.animais m
   WHERE m.id = NEW.animal_id AND m.tenant_id = NEW.tenant_id
     AND EXISTS (SELECT 1 FROM public.animais c
                  WHERE c.tenant_id = m.tenant_id AND c.mae_id = m.id AND c.deleted_at IS NULL
                    AND upper(c.status) IN ('ATIVO', 'QUARENTENA') AND c.data_desmama IS NULL
                    AND c.data_nascimento > coalesce(NEW.data_aplicacao::date, current_date) - 300);
  IF FOUND THEN
    RAISE EXCEPTION 'O produto "%" não pode ser usado em vaca em lactação: o animal % está com cria ao pé.', v_produto, coalesce(v_brinco, '—')
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$fn$;
DROP TRIGGER IF EXISTS zz_sanidade_lactante ON public.sanidade_animais;
CREATE TRIGGER zz_sanidade_lactante BEFORE INSERT ON public.sanidade_animais
  FOR EACH ROW EXECUTE FUNCTION public.trg_sanidade_bloqueia_lactante();

-- Troca trechos das funções em uso; aborta se algum trecho não existir exatamente uma vez.
CREATE OR REPLACE FUNCTION pg_temp.remenda(p_funcao regprocedure, p_pares text[])
RETURNS void
LANGUAGE plpgsql
AS $fn$
DECLARE
  v_def text := replace(pg_get_functiondef(p_funcao), E'\r', '');
  i int;
BEGIN
  IF v_def LIKE '%/*lote6*/%' THEN
    RETURN;
  END IF;
  FOR i IN 1 .. array_length(p_pares, 1) LOOP
    IF (length(v_def) - length(replace(v_def, p_pares[i][1], ''))) <> length(p_pares[i][1]) THEN
      RAISE EXCEPTION '% mudou: trecho % não encontrado uma única vez.', p_funcao, i;
    END IF;
    v_def := replace(v_def, p_pares[i][1], p_pares[i][2]);
  END LOOP;
  EXECUTE v_def;
END
$fn$;

SELECT pg_temp.remenda('public.apply_nutrition_feed(json,uuid,uuid,text)', ARRAY[
 [$a$origem_destino, responsavel, observacao
            ) VALUES ($a$,
  $b$origem_destino, responsavel, observacao, centro_custo, lote_pecuario_id, animal_id /*lote6*/
            ) VALUES ($b$],
 [$a$'trato_id:' || v_trato_id::TEXT
            );$a$,
  $b$'trato_id:' || v_trato_id::TEXT, 'bovinocultura', v_lote_efetivo, v_animal_id
            );$b$],
 -- cada limite tem a sua confirmação: aceitar o desvio do previsto não libera o de matéria seca
 [$a$v_desvio := NULL;
        IF v_previsto > 0$a$,
  $b$v_desvio := NULL;
        v_pv_pct := NULL;
        IF v_previsto > 0$b$],
 [$a$IF v_desvio IS NOT NULL AND COALESCE(item->>'confirmar_desvio', '') <> 'true' THEN$a$,
  $b$IF (v_previsto > 0 AND abs(v_total_kg - v_previsto) > 0.30 * v_previsto AND COALESCE(item->>'confirmar_desvio', '') <> 'true')
           OR (v_pv_pct > 3.5 AND COALESCE(item->>'confirmar_ms', '') <> 'true') THEN$b$],
 -- sal mineral é de consumo livre: não vira a dieta vigente de um lote que já tem outra
 [$a$AND (dieta_desde IS NULL OR v_data >= dieta_desde);$a$,
  $b$AND (dieta_desde IS NULL OR v_data >= dieta_desde)
               AND (COALESCE(v_dieta.tipo, '') <> 'Sal Mineral' OR dieta_id IS NULL
                    OR EXISTS (SELECT 1 FROM dietas x WHERE x.id = lotes.dieta_id AND x.tipo = 'Sal Mineral'));$b$]
]);

SELECT pg_temp.remenda('public.register_health_event(json,uuid,uuid)', ARRAY[
 [$a$v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);$a$,
  $b$/*lote6*/ -- carência da via usada, quando for maior que a geral do produto
        IF v_produto_id IS NOT NULL THEN
            SELECT GREATEST(v_prod_abate, COALESCE((carencias_via -> upper(COALESCE(item->>'via_aplicacao', '')) ->> 'abate')::int, 0))
              INTO v_prod_abate FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        END IF;
        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);$b$],
 [$a$origem_destino, responsavel, lote, data_validade
            ) VALUES ($a$,
  $b$origem_destino, responsavel, lote, data_validade, centro_custo, lote_pecuario_id, animal_id
            ) VALUES ($b$],
 [$a$CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END
            );$a$,
  $b$CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END,
                'bovinocultura', COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id)), v_animal_id
            );$b$]
]);

SELECT pg_temp.remenda('public.registrar_abastecimento(jsonb)', ARRAY[
 [$a$origem_destino, responsavel, observacao
            ) VALUES ($a$,
  $b$origem_destino, responsavel, observacao, centro_custo, maquina_id /*lote6*/
            ) VALUES ($b$],
 [$a$'abastecimento_id:' || v_id::text
            ) RETURNING$a$,
  $b$'abastecimento_id:' || v_id::text, 'frota', v_maquina
            ) RETURNING$b$]
]);

SELECT pg_temp.remenda('public.fn_os_item_baixa_estoque()', ARRAY[
 [$a$origem_destino, responsavel, observacao, created_at$a$,
  $b$origem_destino, responsavel, observacao, centro_custo, maquina_id, /*lote6*/ created_at$b$],
 [$a$'manutencao_item:' || NEW.id::text,$a$,
  $b$'manutencao_item:' || NEW.id::text,
        'frota', v_os.maquina_id,$b$]
]);
