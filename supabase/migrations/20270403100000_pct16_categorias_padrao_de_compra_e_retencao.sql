-- PCT-16 (COM-07 item 5): categoria financeira PADRÃO das compras e dos tributos retidos, na Configuração fiscal.
--
-- REGRA DE NEGÓCIO (ponto único: fn_nota_entrada_categoria, usado por fn_nota_entrada_gerar_titulo para todo título de nota):
--   Título do fornecedor (parcelas):
--     1) a categoria escolhida na própria nota;
--     2) a categoria financeira ligada ao produto do item de MAIOR valor (Admin > Categorias de insumo > "Categoria financeira");
--     3) a categoria padrão das compras (Configuração fiscal), quando existir e ainda for válida;
--     4) automática pelo tipo do item (Nutrição Animal, Sanidade Animal, Combustível, Manutenção de Frota,
--        Serviços de Terceiros; senão Insumos Agrícolas), criada se não existir.
--   Título de retenção (Funrural/SENAR, ISS, IRRF etc.): a categoria padrão dos tributos retidos (Configuração fiscal);
--     sem ela, "Funrural e SENAR" para Funrural e "Impostos e Taxas" para as demais.
--   Notas e títulos antigos NÃO mudam. Para reclassificar, Financeiro > Resultado (DRE) > "Classificar".
--   Categoria padrão excluída, inativa ou de receita é ignorada (cai no próximo passo): a nota nunca deixa de ser lançada.
-- Definição viva de 16/12/2026 (md5 conferido abaixo: a migration para se a função tiver mudado).

ALTER TABLE public.tenant_config_fiscal
    ADD COLUMN IF NOT EXISTS compras_categoria_padrao_id uuid REFERENCES public.categorias_sistema(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS tributos_retidos_categoria_id uuid REFERENCES public.categorias_sistema(id) ON DELETE SET NULL;
COMMENT ON COLUMN public.tenant_config_fiscal.compras_categoria_padrao_id IS 'Categoria financeira (despesa) dos títulos de nota de entrada quando a nota e o produto não indicam uma (PCT-16).';
COMMENT ON COLUMN public.tenant_config_fiscal.tributos_retidos_categoria_id IS 'Categoria financeira (despesa) dos títulos de tributos retidos na nota de entrada (PCT-16).';

-- Só categoria financeira de despesa, da própria empresa.
CREATE OR REPLACE FUNCTION public.fn_config_fiscal_valida_categorias() RETURNS trigger
LANGUAGE plpgsql SET search_path TO 'public' AS $function$
DECLARE v_id uuid;
BEGIN
    FOREACH v_id IN ARRAY ARRAY[NEW.compras_categoria_padrao_id, NEW.tributos_retidos_categoria_id] LOOP
        IF v_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM public.categorias_sistema c
             WHERE c.id = v_id AND c.tenant_id = NEW.tenant_id AND c.modulo = 'financeiro'
               AND c.tipo_financeiro IS DISTINCT FROM 'RECEITA') THEN
            RAISE EXCEPTION 'CATEGORIA_INVALIDA: escolha uma categoria financeira de despesa desta empresa.' USING ERRCODE = '22023';
        END IF;
    END LOOP;
    RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS trg_config_fiscal_valida_categorias ON public.tenant_config_fiscal;
CREATE TRIGGER trg_config_fiscal_valida_categorias BEFORE INSERT OR UPDATE OF compras_categoria_padrao_id, tributos_retidos_categoria_id
    ON public.tenant_config_fiscal FOR EACH ROW EXECUTE FUNCTION public.fn_config_fiscal_valida_categorias();

-- Guarda: parte só da definição viva conhecida (ou da já atualizada).
DO $g$
DECLARE v_def text := pg_get_functiondef('public.fn_nota_entrada_categoria(uuid, uuid, text)'::regprocedure);
BEGIN
    IF v_def NOT LIKE '%compras_categoria_padrao_id%' AND md5(v_def) <> '7648c18784984639b1c7a76968b6eacf' THEN
        RAISE EXCEPTION 'fn_nota_entrada_categoria mudou desde a base desta migration (md5 %). Releia a definição viva antes de aplicar.', md5(v_def);
    END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.fn_nota_entrada_categoria(p_tenant uuid, p_nota uuid, p_retencao text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_cat uuid; v_prod uuid; v_padrao uuid; v_trib uuid;
BEGIN
    -- padrões da Configuração fiscal (só valem se a categoria ainda existir, ativa e de despesa)
    SELECT (SELECT c.id FROM public.categorias_sistema c WHERE c.id = f.compras_categoria_padrao_id AND c.tenant_id = p_tenant
               AND c.modulo = 'financeiro' AND COALESCE(c.is_active, true) AND c.tipo_financeiro IS DISTINCT FROM 'RECEITA'),
           (SELECT c.id FROM public.categorias_sistema c WHERE c.id = f.tributos_retidos_categoria_id AND c.tenant_id = p_tenant
               AND c.modulo = 'financeiro' AND COALESCE(c.is_active, true) AND c.tipo_financeiro IS DISTINCT FROM 'RECEITA')
      INTO v_padrao, v_trib
      FROM public.tenant_config_fiscal f WHERE f.tenant_id = p_tenant;

    IF p_retencao IS NOT NULL THEN
        IF v_trib IS NOT NULL THEN RETURN v_trib; END IF;
        RETURN public.fn_categoria_financeira(p_tenant, CASE WHEN p_retencao LIKE 'FUNRURAL%' THEN 'Funrural e SENAR' ELSE 'Impostos e Taxas' END);
    END IF;
    -- 1) a escolhida na nota
    SELECT n.categoria_id INTO v_cat FROM public.notas_entrada n
      JOIN public.categorias_sistema c ON c.id = n.categoria_id AND c.tenant_id = p_tenant
     WHERE n.id = p_nota AND n.tenant_id = p_tenant;
    IF v_cat IS NOT NULL THEN RETURN v_cat; END IF;
    SELECT i.produto_id INTO v_prod FROM public.notas_entrada_itens i
     WHERE i.nota_id = p_nota AND i.tenant_id = p_tenant AND i.produto_id IS NOT NULL
     ORDER BY i.valor_total DESC, i.id LIMIT 1;
    -- 2) a ligada ao produto do item de maior valor (categoria ou subcategoria do produto)
    IF v_prod IS NOT NULL THEN
        SELECT COALESCE(s.categoria_financeira_id, c.categoria_financeira_id) INTO v_cat
          FROM public.produtos pr
          LEFT JOIN public.categorias_sistema c ON c.id = pr.categoria_id
          LEFT JOIN public.categorias_sistema s ON s.id = pr.subcategoria_id
         WHERE pr.id = v_prod AND pr.tenant_id = p_tenant;
        IF v_cat IS NOT NULL AND EXISTS (SELECT 1 FROM public.categorias_sistema x WHERE x.id = v_cat AND x.tenant_id = p_tenant) THEN
            RETURN v_cat;
        END IF;
    END IF;
    -- 3) o padrão das compras
    IF v_padrao IS NOT NULL THEN RETURN v_padrao; END IF;
    -- 4) automática pelo tipo do item
    IF v_prod IS NULL THEN RETURN NULL; END IF;
    RETURN public.fn_categoria_financeira_do_produto(p_tenant, v_prod);
END $function$;

NOTIFY pgrst, 'reload schema';
