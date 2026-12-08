-- Unidade do produto: uma fonte só.
--
-- O cadastro de produto grava a unidade em `produtos.unidade` (kg, ton, L, ml, dose, saco, un),
-- mas a Nutrição (apply_nutrition_feed, get_saldo_insumos_deposito), a entrada de nota e os
-- relatórios de estoque leem `produtos.unidade_medida`, que ficou vazia em quase todos os itens
-- (19 de 21 no banco em 2026-12-07). Para a função de trato, unidade vazia vale "kg": um insumo
-- cadastrado em tonelada era baixado e custeado como se fosse quilo (erro de 1000x), e um insumo
-- em saco/litro passava sem aviso em vez de ser recusado.
--
-- Correção: as duas colunas passam a andar juntas (gatilho) e os registros existentes são
-- alinhados. Nenhuma função de leitura precisa mudar. Depois disto:
--   * insumo em kg/g/tonelada: conversão correta para kg no trato;
--   * insumo em saco/litro/dose/un: o trato é recusado com a mensagem que já existia
--     ("sem conversão para kg"), em vez de baixar a quantidade errada.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

CREATE OR REPLACE FUNCTION public.trg_produtos_sincroniza_unidade()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $function$
DECLARE
    v_unidade text := NULLIF(btrim(COALESCE(NEW.unidade, '')), '');
    v_medida  text := NULLIF(btrim(COALESCE(NEW.unidade_medida, '')), '');
BEGIN
    IF TG_OP = 'UPDATE'
       AND NEW.unidade IS NOT DISTINCT FROM OLD.unidade
       AND NEW.unidade_medida IS DISTINCT FROM OLD.unidade_medida
       AND v_medida IS NOT NULL THEN
        -- Só a coluna antiga foi alterada: ela manda.
        NEW.unidade := v_medida;
        NEW.unidade_medida := v_medida;
    ELSIF v_unidade IS NOT NULL THEN
        -- Caso normal: `unidade` (a do cadastro) é a fonte.
        NEW.unidade_medida := v_unidade;
    ELSIF v_medida IS NOT NULL THEN
        NEW.unidade := v_medida;
    END IF;
    RETURN NEW;
END;
$function$;

COMMENT ON FUNCTION public.trg_produtos_sincroniza_unidade() IS
    'Mantém produtos.unidade e produtos.unidade_medida iguais. `unidade` é a fonte (cadastro).';

DROP TRIGGER IF EXISTS trg_01_produtos_sincroniza_unidade ON public.produtos;
CREATE TRIGGER trg_01_produtos_sincroniza_unidade
    BEFORE INSERT OR UPDATE OF unidade, unidade_medida ON public.produtos
    FOR EACH ROW EXECUTE FUNCTION public.trg_produtos_sincroniza_unidade();

-- Alinha o que já existe. O gatilho acima faz o trabalho: basta "tocar" a coluna.
UPDATE public.produtos
   SET unidade = btrim(unidade)
 WHERE NULLIF(btrim(COALESCE(unidade, '')), '') IS NOT NULL
   AND unidade_medida IS DISTINCT FROM btrim(unidade);

UPDATE public.produtos
   SET unidade_medida = btrim(unidade_medida)
 WHERE NULLIF(btrim(COALESCE(unidade, '')), '') IS NULL
   AND NULLIF(btrim(COALESCE(unidade_medida, '')), '') IS NOT NULL;
